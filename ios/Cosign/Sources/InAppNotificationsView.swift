import SwiftUI
import UIKit
import Supabase

private func currentNotificationOwnerID() -> UUID? {
    guard let client = try? CosignBackend.client else { return nil }
    return client.auth.currentSession?.user.id
}

enum InAppNotificationViewRequestContext {
    static func accepts(
        requestGeneration: Int,
        currentGeneration: Int,
        requestOwnerID: UUID,
        currentOwnerID: UUID?,
        listOwnerID: UUID?
    ) -> Bool {
        requestGeneration == currentGeneration &&
            requestOwnerID == currentOwnerID &&
            requestOwnerID == listOwnerID
    }
}

enum InAppNotificationRefreshPolicy {
    // RPC refreshes are the fallback if the private Broadcast channel cannot
    // stay connected while this screen is active.
    static let activeRefreshIntervalNanoseconds: UInt64 = 15_000_000_000
    // Coalesce bursts so a conversation with several new events triggers one
    // badge/list refetch instead of a row of identical RPCs.
    static let realtimeDebounceNanoseconds: UInt64 = 300_000_000
    // Give Supabase's built-in socket reconnect a short chance to rejoin a
    // channel before replacing one that remains unsubscribed.
    static let realtimeReconnectGraceNanoseconds: UInt64 = 5_000_000_000

    static func shouldRefresh(isSceneActive: Bool, isCancelled: Bool) -> Bool {
        isSceneActive && !isCancelled
    }

    static func shouldRecoverUnsubscribedRealtimeChannel(
        hasSubscribed: Bool,
        isStillUnsubscribed: Bool,
        isSceneActive: Bool,
        isCancelled: Bool
    ) -> Bool {
        hasSubscribed && isStillUnsubscribed &&
            shouldRefresh(isSceneActive: isSceneActive, isCancelled: isCancelled)
    }

    static func canApplyRealtimeInvalidation(
        isSceneActive: Bool,
        isCancelled: Bool,
        isLoading: Bool,
        isRefreshing: Bool,
        isLoadingMore: Bool,
        isOpeningNotification: Bool,
        isRetryingRead: Bool
    ) -> Bool {
        shouldRefresh(isSceneActive: isSceneActive, isCancelled: isCancelled) &&
            !isLoading && !isRefreshing && !isLoadingMore &&
            !isOpeningNotification && !isRetryingRead
    }
}

enum InAppNotificationRealtimeContract {
    static let event = "notifications_changed"
    static let dealContractEvent = "deal_contract_changed"
    static let circleVisibilityEvent = "creator_circle_visibility_changed"

    static func topic(for ownerID: UUID) -> String {
        "user:\(ownerID.uuidString.lowercased()):notifications"
    }
}

enum InAppNotificationVisibleReadPolicy {
    static func notificationIDs(in rows: [InAppNotificationRow]) -> [UUID] {
        var seen = Set<UUID>()
        return rows.compactMap { row in
            guard row.read_at == nil, seen.insert(row.id).inserted else { return nil }
            return row.id
        }
    }
}

enum InAppNotificationBatchReadPolicy {
    static func canStart(
        isMarkingVisibleRead: Bool,
        isOpeningNotification: Bool,
        isRetryingRead: Bool,
        isLocatingPushNotification: Bool
    ) -> Bool {
        !isMarkingVisibleRead && !isOpeningNotification && !isRetryingRead &&
            !isLocatingPushNotification
    }
}

struct InAppNotificationBellLink: View {
    let role: CosignNotificationRole
    let onOpen: (() -> Void)?

    init(role: CosignNotificationRole, onOpen: (() -> Void)? = nil) {
        self.role = role
        self.onOpen = onOpen
    }

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase
    @State private var unreadCount: Int?
    @State private var countGeneration = 0
    @State private var countOwnerID: UUID?
    @State private var realtimeConnectionGeneration = 0
    @State private var realtimeRefreshTask: Task<Void, Never>?

    private var realtimeTaskKey: String {
        "\(scenePhase == .active ? "active" : "inactive")-\(realtimeConnectionGeneration)"
    }

    private var dark: Bool { colorScheme == .dark }
    private var badgeFill: Color { dark ? CosignTheme.darkAppearanceAccent : CosignTheme.purple }
    private var badgeForeground: Color { dark ? CosignTheme.darkCanvas : .white }

    @ViewBuilder private var control: some View {
        if let onOpen {
            Button(action: onOpen) { bellLabel }
        } else {
            NavigationLink {
                InAppNotificationsView(role: role)
            } label: {
                bellLabel
            }
        }
    }

    private var bellLabel: some View {
        ZStack(alignment: .topTrailing) {
            Image(systemName: unreadCount.map { $0 > 0 } == true ? "bell.fill" : "bell")
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(dark ? CosignTheme.darkInk : CosignTheme.ink)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            if let unreadCount, unreadCount > 0 {
                Text(unreadCount > 99 ? "99+" : "\(unreadCount)")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(badgeForeground)
                    .padding(.horizontal, 4)
                    .frame(minWidth: 17, minHeight: 17)
                    .background(badgeFill, in: Capsule())
                    .offset(x: -3, y: 3)
            }
        }
        .cosignWorkspaceHeaderControl()
    }

    var body: some View {
        if !CosignBackend.isProduction || CosignBackend.inAppNotificationsEnabled {
            bell
        }
    }

    private var bell: some View {
        control
        .buttonStyle(.plain)
        .accessibilityLabel(unreadCount.map {
            "\(role == .creator ? "Creator" : "Brand") notifications, \($0) unread"
        } ?? "\(role == .creator ? "Creator" : "Brand") notifications")
        .accessibilityHint("Opens your notifications.")
        .accessibilityIdentifier(role == .creator
            ? "creator-notifications-link" : "brand-notifications-link")
        .task(id: realtimeTaskKey) { await refreshCountWhileActive() }
        .task { await watchAuthChanges() }
        .onDisappear {
            realtimeRefreshTask?.cancel()
            realtimeRefreshTask = nil
        }
    }

    @MainActor private func refreshCount() async {
        countGeneration += 1
        let request = countGeneration
        guard let ownerID = currentNotificationOwnerID() else {
            guard request == countGeneration else { return }
            // If authentication cannot be confirmed, don't retain another
            // session's badge or subscribe the next refresh under that owner.
            countOwnerID = nil
            unreadCount = nil
            NativeApplicationBadgeCoordinator.clear()
            return
        }
        guard request == countGeneration else { return }
        if countOwnerID != ownerID {
            unreadCount = nil
            NativeApplicationBadgeCoordinator.clear()
        }
        countOwnerID = ownerID

        do {
            let count = try await InAppNotificationsService.unreadCount(
                role: role, expectedOwnerID: ownerID)
            let currentOwnerID = currentNotificationOwnerID()
            if InAppNotificationViewRequestContext.accepts(
                requestGeneration: request, currentGeneration: countGeneration,
                requestOwnerID: ownerID, currentOwnerID: currentOwnerID,
                listOwnerID: countOwnerID
            ) {
                unreadCount = count
                NativeApplicationBadgeCoordinator.refresh(expectedOwnerID: ownerID)
            } else if request == countGeneration && currentOwnerID != ownerID {
                countOwnerID = nil
                unreadCount = nil
                NativeApplicationBadgeCoordinator.clear()
            }
        } catch {
            guard request == countGeneration else { return }
            let currentOwnerID = currentNotificationOwnerID()
            if currentOwnerID != ownerID || countOwnerID != ownerID {
                countOwnerID = nil
                unreadCount = nil
                NativeApplicationBadgeCoordinator.clear()
            }
            // A temporary count RPC failure leaves the last confirmed badge
            // intact for this same signed-in owner. The active refresh loop
            // will retry without briefly hiding a known unread count.
        }
    }

    @MainActor private func refreshCountWhileActive() async {
        guard InAppNotificationRefreshPolicy.shouldRefresh(
            isSceneActive: scenePhase == .active, isCancelled: Task.isCancelled
        ) else { return }
        await refreshCount()

        while InAppNotificationRefreshPolicy.shouldRefresh(
            isSceneActive: scenePhase == .active, isCancelled: Task.isCancelled
        ) {
            guard let ownerID = countOwnerID else {
                guard await waitForRealtimeRetry() else { return }
                await refreshCount()
                continue
            }

            do {
                let client = try CosignBackend.client
                let currentOwnerID = client.auth.currentSession?.user.id
                guard currentOwnerID == ownerID else {
                    await refreshCount()
                    continue
                }

                let channel = client.channel(
                    InAppNotificationRealtimeContract.topic(for: ownerID)
                ) { config in
                    config.isPrivate = true
                }
                let updates = channel.broadcastStream(
                    event: InAppNotificationRealtimeContract.event
                )
                let reconnects = channel.statusChange
                let reconnectTask = Task { @MainActor in
                    var hasSubscribed = false
                    for await status in reconnects {
                        guard InAppNotificationRefreshPolicy.shouldRefresh(
                            isSceneActive: scenePhase == .active,
                            isCancelled: Task.isCancelled
                        ) else { break }
                        if case .subscribed = status {
                            if hasSubscribed {
                                let authenticatedOwnerID = client.auth.currentSession?.user.id
                                guard authenticatedOwnerID == ownerID else {
                                    await refreshCount()
                                    break
                                }
                                scheduleRealtimeCountRefresh()
                            } else {
                                hasSubscribed = true
                            }
                            continue
                        }

                        guard case .unsubscribed = status, hasSubscribed else { continue }
                        do {
                            try await Task.sleep(
                                nanoseconds: InAppNotificationRefreshPolicy
                                    .realtimeReconnectGraceNanoseconds
                            )
                        } catch {
                            return
                        }
                        let stillUnsubscribed: Bool
                        if case .unsubscribed = channel.status {
                            stillUnsubscribed = true
                        } else {
                            stillUnsubscribed = false
                        }
                        guard InAppNotificationRefreshPolicy.shouldRecoverUnsubscribedRealtimeChannel(
                            hasSubscribed: hasSubscribed,
                            isStillUnsubscribed: stillUnsubscribed,
                            isSceneActive: scenePhase == .active,
                            isCancelled: Task.isCancelled
                        ) else { continue }

                        await refreshCount()
                        await client.removeChannel(channel)
                        realtimeConnectionGeneration += 1
                        return
                    }
                }

                do {
                    try await channel.subscribeWithError()
                    guard InAppNotificationRefreshPolicy.shouldRefresh(
                        isSceneActive: scenePhase == .active,
                        isCancelled: Task.isCancelled
                    ) else {
                        reconnectTask.cancel()
                        await client.removeChannel(channel)
                        return
                    }
                    // Recheck after joining so a notification sent during the
                    // initial count read cannot leave the badge stale.
                    await refreshCount()

                    let periodicRefreshTask = Task { @MainActor in
                        await refreshCountPeriodically()
                    }
                    await withTaskCancellationHandler {
                        for await _ in updates {
                            guard InAppNotificationRefreshPolicy.shouldRefresh(
                                isSceneActive: scenePhase == .active,
                                isCancelled: Task.isCancelled
                            ) else { break }

                            let authenticatedOwnerID = client.auth.currentSession?.user.id
                            guard authenticatedOwnerID == ownerID else {
                                await refreshCount()
                                break
                            }
                            scheduleRealtimeCountRefresh()
                        }
                    } onCancel: {
                        periodicRefreshTask.cancel()
                    }
                    periodicRefreshTask.cancel()
                } catch {
                    // Keep the badge useful when Realtime cannot connect.
                }
                reconnectTask.cancel()
                await client.removeChannel(channel)
            } catch {
                // Authentication or channel setup may recover on retry.
            }

            guard await waitForRealtimeRetry() else { return }
            await refreshCount()
        }
    }

    @MainActor private func watchAuthChanges() async {
        guard let client = try? CosignBackend.client else { return }
        for await (event, session) in client.auth.authStateChanges {
            guard !Task.isCancelled, event != .initialSession else { continue }
            guard session?.user.id != countOwnerID else { continue }

            countGeneration += 1
            countOwnerID = nil
            unreadCount = nil
            NativeApplicationBadgeCoordinator.clear()
            realtimeRefreshTask?.cancel()
            realtimeRefreshTask = nil
            realtimeConnectionGeneration += 1
        }
    }

    @MainActor private func scheduleRealtimeCountRefresh() {
        realtimeRefreshTask?.cancel()
        realtimeRefreshTask = Task { @MainActor in
            do {
                try await Task.sleep(
                    nanoseconds: InAppNotificationRefreshPolicy.realtimeDebounceNanoseconds
                )
            } catch {
                return
            }
            guard InAppNotificationRefreshPolicy.shouldRefresh(
                isSceneActive: scenePhase == .active, isCancelled: Task.isCancelled
            ) else { return }
            await refreshCount()
        }
    }

    @MainActor private func refreshCountPeriodically() async {
        while InAppNotificationRefreshPolicy.shouldRefresh(
            isSceneActive: scenePhase == .active, isCancelled: Task.isCancelled
        ) {
            guard await waitForRealtimeRetry() else { return }
            await refreshCount()
        }
    }

    @MainActor private func waitForRealtimeRetry() async -> Bool {
        do {
            try await Task.sleep(
                nanoseconds: InAppNotificationRefreshPolicy.activeRefreshIntervalNanoseconds
            )
            return InAppNotificationRefreshPolicy.shouldRefresh(
                isSceneActive: scenePhase == .active, isCancelled: Task.isCancelled
            )
        } catch {
            return false
        }
    }
}

struct InAppNotificationsView: View {
    let role: CosignNotificationRole
    let initialNotificationID: UUID?

    init(role: CosignNotificationRole, initialNotificationID: UUID? = nil) {
        self.role = role
        self.initialNotificationID = initialNotificationID
    }

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.scenePhase) private var scenePhase
    @State private var rows: [InAppNotificationRow] = []
    @State private var cursor: InAppNotificationCursor?
    @State private var unreadCount: Int?
    @State private var loading = true
    @State private var refreshing = false
    @State private var failed = false
    @State private var loadingMore = false
    @State private var moreFailed = false
    @State private var openingID: UUID?
    @State private var queuedOpen: InAppNotificationInteractionPolicy.QueuedOpen?
    @State private var queuedOpenUnavailable = false
    @State private var retryingReadID: UUID?
    @State private var markingVisibleRead = false
    @State private var readStatusFailures: Set<UUID> = []
    @State private var selected: CosignNotificationTarget?
    @State private var generation = 0
    @State private var listOwnerID: UUID?
    @State private var realtimeRefreshPending = false
    @State private var realtimeConnectionGeneration = 0
    @State private var realtimeRefreshTask: Task<Void, Never>?
    @State private var notificationAnalyticsRecorded = false
    @State private var initialPushLookupStarted = false
    @State private var initialPushLookupInProgress = false
    @State private var initialPushLookupMessage: String?
    @State private var initialPushLookupCanRetry = false
    @State private var initialPushLookupActionTitle = "Retry"
    @State private var preferencesPresented = false

    private var feedReadInProgress: Bool { loading || refreshing || loadingMore }
    private var notificationOpenInProgress: Bool { openingID != nil || queuedOpen != nil }

    private var dark: Bool { colorScheme == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var surface: Color { dark ? CosignTheme.darkSurface : CosignTheme.softSurface }
    private var accent: Color { CosignTheme.selectionAccent(isDark: dark) }
    private var actionFill: Color { dark ? CosignTheme.darkAppearanceAccent : CosignTheme.purple }
    private var actionForeground: Color { dark ? CosignTheme.darkCanvas : .white }
    private var cardBorder: Color { dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder }
    private var visibleUnreadNotificationIDs: [UUID] {
        InAppNotificationVisibleReadPolicy.notificationIDs(in: rows)
    }
    private var realtimeTaskKey: String {
        "\(scenePhase == .active ? "active" : "inactive")-\(realtimeConnectionGeneration)"
    }

    private var releaseDestinations: InAppNotificationInteractionPolicy.ReleaseDestinations? {
        guard CosignBackend.isProduction else { return nil }
        return .init(
            marketplace: CosignBackend.marketplaceEnabled(role == .creator ? .creatorDeals : .brandCampaigns),
            dealCommunication: CosignBackend.dealCommunicationEnabled(
                role == .creator ? .creatorConversation : .brandInbox
            ),
            support: SupportTicketsAvailability.ready,
            deliverables: DealDeliverablesView.isEnabled(for: role == .creator ? .creator : .brand),
            agreements: CosignBackend.dealAgreementsEnabled,
            completion: CosignBackend.dealCompletionEnabled,
            creatorFriends: CosignBackend.creatorCommunityEnabled(.friends),
            creatorCircles: CreatorCirclesAvailability.ready,
            walletHistory: role == .creator && CosignBackend.deskEnabled(previewFlag: "COSIGN_ENABLE_CREATOR_DESK_PREVIEW")
        )
    }

    private func openTarget(for row: InAppNotificationRow) -> CosignNotificationTarget? {
        InAppNotificationInteractionPolicy.openTarget(row, for: role, release: releaseDestinations)
    }

    @ViewBuilder private var unreadSummaryHeader: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 8) {
                if let unreadCount, unreadCount > 0 {
                    unreadCountSummary
                }
                if !visibleUnreadNotificationIDs.isEmpty {
                    markLoadedAsReadButton
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            HStack {
                if let unreadCount, unreadCount > 0 {
                    unreadCountSummary
                }
                Spacer(minLength: 8)
                if !visibleUnreadNotificationIDs.isEmpty {
                    markLoadedAsReadButton
                }
            }
        }
    }

    private var unreadCountSummary: some View {
        HStack(spacing: 7) {
            Circle().fill(accent).frame(width: 7, height: 7)
                .accessibilityHidden(true)
            Text("\(unreadCount ?? 0) unread")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(ink)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("notification-feed.unread-count")
    }

    private var markLoadedAsReadButton: some View {
        Button {
            Task { await markVisibleNotificationsRead() }
        } label: {
            HStack(spacing: 6) {
                if markingVisibleRead {
                    ProgressView().controlSize(.small).tint(accent)
                        .accessibilityHidden(true)
                }
                Text(markingVisibleRead
                    ? "Marking loaded as read…"
                    : "Mark loaded as read")
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(
                maxWidth: dynamicTypeSize.isAccessibilitySize ? .infinity : nil,
                minHeight: 44,
                alignment: .leading
            )
            .contentShape(Rectangle())
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(accent)
        .disabled(notificationOpenInProgress || retryingReadID != nil ||
                  markingVisibleRead || initialPushLookupInProgress || feedReadInProgress)
        .accessibilityLabel(markingVisibleRead
            ? "Marking loaded notifications as read"
            : "Mark loaded as read")
        .accessibilityHint(
            "Marks unread notifications in the loaded list as read. Pages not loaded stay unchanged."
        )
        .accessibilityIdentifier("notification-feed.mark-loaded-read")
    }

    var body: some View {
        if CosignBackend.isProduction && !CosignBackend.inAppNotificationsEnabled {
            ContentUnavailableView("Notifications unavailable", systemImage: "bell.slash")
        } else {
            notificationFeed
        }
    }

    private var notificationFeed: some View {
        ZStack {
            (dark ? CosignTheme.darkCanvas : CosignTheme.canvas).ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if CosignBackend.notificationPreferencesEnabled {
                        HStack {
                            Spacer(minLength: 8)
                            Button {
                                preferencesPresented = true
                            } label: {
                                Label("Manage", systemImage: "slider.horizontal.3")
                                    .font(.subheadline.weight(.semibold))
                                    .frame(minHeight: 44)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(accent)
                            .accessibilityLabel("Notification preferences")
                            .accessibilityHint("Manage delivery and category preferences.")
                        }
                    }
                    if unreadCount.map({ $0 > 0 }) == true || !visibleUnreadNotificationIDs.isEmpty {
                        unreadSummaryHeader
                    }
                    if let initialPushLookupMessage {
                        initialPushLookupNotice(initialPushLookupMessage)
                    }
                    if queuedOpenUnavailable {
                        Text("Couldn’t open this notification. Try again.")
                            .font(.subheadline)
                            .foregroundStyle(muted)
                            .accessibilityAddTraits(.updatesFrequently)
                    }
                    content
                }
                .frame(maxWidth: CosignTheme.workspaceContentMaxWidth, alignment: .leading)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, CosignTheme.mobileContentInset).padding(.vertical, 16)
            }
            .scrollIndicators(.hidden)
            .refreshable { await refreshAfterRealtimeInvalidation() }
        }
        .sheet(isPresented: $preferencesPresented) {
            NavigationStack {
                NotificationPreferencesView(role: role)
                    .toolbar {
                        ToolbarItem(placement: .topBarLeading) {
                            Button("Done") { preferencesPresented = false }
                                .accessibilityIdentifier("notification-preferences-done")
                        }
                    }
                    .toolbar(.visible, for: .navigationBar)
            }
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
        }
        .onAppear {
            guard !notificationAnalyticsRecorded else { return }
            notificationAnalyticsRecorded = true
            let route: ProductAnalyticsRouteKey = role == .creator
                ? .creatorNotifications : .brandNotifications
            guard let analyticsOwnerID = ProductAnalyticsService.currentAuthenticatedActorID else { return }
            Task { await ProductAnalyticsService.recordPageView(route, expectedActorID: analyticsOwnerID) }
        }
        .navigationDestination(item: $selected) { target in
            destination(for: target)
        }
        .onDisappear {
            queuedOpen = nil
            queuedOpenUnavailable = false
            realtimeRefreshPending = false
            realtimeRefreshTask?.cancel()
            realtimeRefreshTask = nil
        }
        .task(id: realtimeTaskKey) { await refreshWhileActive() }
        .task { await watchAuthChanges() }
    }

    @ViewBuilder private var content: some View {
        if loading && rows.isEmpty {
            loadingState
        } else if failed && rows.isEmpty {
            loadFailureState
        } else {
            // Keep cached notices in place while Realtime/foreground reads run.
            // `.refreshable` already exposes user-initiated progress; adding a
            // full-width status plate for background revalidation makes the
            // populated feed look like it is stuck in a loading state.
            if failed { refreshFailureState }
            if rows.isEmpty { emptyState }
            if !rows.isEmpty {
                LazyVStack(spacing: 0) {
                    ForEach(rows) { row in
                        notificationRow(row)
                        if row.id != rows.last?.id {
                            Divider().overlay(cardBorder.opacity(0.8)).padding(.leading, 68)
                        }
                    }
                }
                .background(glassSurface(RoundedRectangle(cornerRadius: 21, style: .continuous)))
                .accessibilityIdentifier("notification-feed.items")
            }
            if cursor != nil {
                Button(loadingMore ? "Loading…" :
                       moreFailed ? "Retry loading more" : "Load more") {
                    Task { await loadMore() }
                }
                .disabled(feedReadInProgress || initialPushLookupInProgress ||
                          notificationOpenInProgress || retryingReadID != nil || markingVisibleRead)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(accent)
                .frame(maxWidth: .infinity, minHeight: 48)
                .background(surface, in: Capsule())
                .accessibilityLabel(loadingMore ? "Loading more notifications" :
                    moreFailed ? "Retry loading more notifications" : "Load more notifications")
                .accessibilityHint(loadingMore ? "" : "Loads the next page of notifications.")
            }
        }
    }

    private func initialPushLookupNotice(_ message: String) -> some View {
        HStack(alignment: .top, spacing: 11) {
            if initialPushLookupInProgress {
                ProgressView().tint(accent).accessibilityHidden(true)
            } else {
                Image(systemName: initialPushLookupCanRetry
                    ? "arrow.clockwise.circle" : "info.circle")
                    .foregroundStyle(accent)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 5) {
                Text(message)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(ink)
                    .fixedSize(horizontal: false, vertical: true)
                if initialPushLookupCanRetry {
                    Button(initialPushLookupActionTitle) {
                        Task { await retryInitialPushLookup() }
                    }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(accent)
                        .frame(minHeight: 36, alignment: .leading)
                        .disabled(initialPushLookupInProgress || feedReadInProgress)
                }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(glassSurface(RoundedRectangle(cornerRadius: 16, style: .continuous)))
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private func notificationRow(_ row: InAppNotificationRow) -> some View {
        let unread = row.read_at == nil
        let failedRead = readStatusFailures.contains(row.id)
        let isOpening = openingID == row.id || queuedOpen?.notificationID == row.id
        let canOpen = openTarget(for: row) != nil
        let rowTitle = title(for: row)
        let rowBody = body(for: row, canOpen: canOpen)
        let rowDate = dateLabel(row.created_at)

        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 0) {
                notificationOpenButton(
                    row, title: rowTitle, body: rowBody, date: rowDate, unread: unread,
                    failedRead: failedRead, isOpening: isOpening, canOpen: canOpen
                )
                if failedRead {
                    HStack {
                        Spacer(minLength: 0)
                        notificationReadRetryButton(row, title: rowTitle)
                    }
                    .padding(.trailing, 12)
                } else if unread {
                    HStack {
                        Spacer(minLength: 0)
                        notificationMarkReadButton(row, title: rowTitle)
                    }
                    .padding(.trailing, 12)
                }
            }
        } else {
            HStack(spacing: 0) {
                notificationOpenButton(
                    row, title: rowTitle, body: rowBody, date: rowDate, unread: unread,
                    failedRead: failedRead, isOpening: isOpening, canOpen: canOpen
                )
                if failedRead { notificationReadRetryButton(row, title: rowTitle) }
                else if unread { notificationMarkReadButton(row, title: rowTitle) }
            }
        }
    }

    @ViewBuilder private func notificationOpenButton(
        _ row: InAppNotificationRow,
        title rowTitle: String,
        body rowBody: String?,
        date rowDate: String,
        unread: Bool,
        failedRead: Bool,
        isOpening: Bool,
        canOpen: Bool
    ) -> some View {
        let content = notificationRowContent(
            row, title: rowTitle, body: rowBody, date: rowDate,
            unread: unread, failedRead: failedRead, isOpening: isOpening,
            showsDisclosure: canOpen
        )

        if canOpen {
            Button {
                Task {
                    guard let currentRow = rows.first(where: { $0.id == row.id }) else { return }
                    await open(currentRow)
                }
            } label: { content }
                .buttonStyle(.plain)
                .disabled(notificationOpenInProgress || retryingReadID != nil || markingVisibleRead ||
                          initialPushLookupInProgress || selected != nil)
                .accessibilityElement(children: .ignore)
                .accessibilityIdentifier("notification-feed.open.\(row.event_type.rawValue).\(row.id.uuidString.lowercased())")
                .accessibilityLabel(notificationAccessibilityLabel(
                    title: rowTitle, body: rowBody, date: rowDate, unread: unread,
                    failedRead: failedRead, isOpening: isOpening, action: actionLabel(for: row)
                ))
                .accessibilityHint(failedRead
                    ? "Opens the notification. Retry to confirm its read status."
                    : "")
        } else {
            content
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(notificationAccessibilityLabel(
                    title: rowTitle, body: rowBody, date: rowDate, unread: unread,
                    failedRead: failedRead, isOpening: isOpening, action: "Activity update"
                ))
                .accessibilityHint(failedRead
                    ? "This update has no in-app destination. Retry to confirm its read status."
                    : unread
                        ? "This update has no in-app destination. You can still mark it as read."
                        : "This update has no in-app destination.")
        }
    }

    private func notificationRowContent(
        _ row: InAppNotificationRow,
        title rowTitle: String,
        body rowBody: String?,
        date rowDate: String,
        unread: Bool,
        failedRead: Bool,
        isOpening: Bool,
        showsDisclosure: Bool
    ) -> some View {
        HStack(alignment: .top, spacing: 12) {
            notificationIcon(row, unread: unread, isOpening: isOpening)
            VStack(alignment: .leading, spacing: 5) {
                notificationHeading(title: rowTitle, date: rowDate, unread: unread)
                if let rowBody {
                    Text(rowBody)
                        .font(.caption)
                        .foregroundStyle(muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if failedRead {
                    Label("Read status not confirmed", systemImage: "arrow.clockwise.circle")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(dark ? CosignTheme.darkWarningInk : CosignTheme.warningInk)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
            if showsDisclosure {
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(muted.opacity(0.72))
                    .frame(minHeight: 42)
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    @ViewBuilder private func notificationIcon(
        _ row: InAppNotificationRow,
        unread: Bool,
        isOpening: Bool
    ) -> some View {
        Group {
            if isOpening {
                ProgressView().tint(accent).frame(width: 42, height: 42)
            } else {
                Image(systemName: symbol(for: row))
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(dark ? CosignTheme.darkAppearanceAccent : CosignTheme.appearanceAccent)
                    .frame(width: 42, height: 42)
            }
        }
        .background(CosignTheme.selectionSurface(isDark: dark), in: Circle())
        .accessibilityHidden(true)
    }

    @ViewBuilder private func notificationHeading(
        title: String,
        date: String,
        unread: Bool
    ) -> some View {
        let titleWeight: Font.Weight = unread ? .semibold : .medium
        let inlineTitle = HStack(spacing: 7) {
            if unread { unreadMarker }
            Text(title)
                .font(.subheadline.weight(titleWeight))
                .foregroundStyle(ink)
                .fixedSize()
        }
        .fixedSize()
        let wrappedTitle = HStack(alignment: .top, spacing: 7) {
            if unread { unreadMarker.padding(.top, 7) }
            Text(title)
                .font(.subheadline.weight(titleWeight))
                .foregroundStyle(ink)
                .fixedSize(horizontal: false, vertical: true)
        }
        let dateView = Text(date)
            .font(.caption2.weight(.medium))
            .foregroundStyle(muted)

        if unread {
            // The unread dot and trailing mark-read control both consume
            // horizontal room. Keep the date on its own line so the title
            // remains legible at larger text sizes instead of crowding it.
            VStack(alignment: .leading, spacing: 4) {
                wrappedTitle
                dateView
            }
        } else {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    inlineTitle
                    Spacer(minLength: 0)
                    dateView.fixedSize()
                }
                VStack(alignment: .leading, spacing: 4) {
                    wrappedTitle
                    dateView
                }
            }
        }
    }

    private var unreadMarker: some View {
        Circle()
            .fill(accent)
            .frame(width: 7, height: 7)
            .accessibilityHidden(true)
    }

    private func notificationAccessibilityLabel(
        title: String,
        body: String?,
        date: String,
        unread: Bool,
        failedRead: Bool,
        isOpening: Bool,
        action: String
    ) -> String {
        var parts = [title, unread ? "unread" : "read", date, action]
        if let body { parts.insert(body, at: 1) }
        if failedRead { parts.append("read status not confirmed") }
        if isOpening { parts.append("opening") }
        return parts.joined(separator: ", ")
    }

    private func notificationReadRetryButton(
        _ row: InAppNotificationRow,
        title: String
    ) -> some View {
        let isRetrying = retryingReadID == row.id
        return Button { Task { await markReadWithoutOpening(for: row) } } label: {
            Group {
                if isRetrying {
                    ProgressView().tint(accent)
                } else {
                    Label("Retry", systemImage: "arrow.clockwise")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(accent)
                }
            }
            .frame(minWidth: 44, minHeight: 44)
            .padding(.horizontal, 4)
            .background(accent.opacity(0.09), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(notificationOpenInProgress || retryingReadID != nil || markingVisibleRead ||
                  initialPushLookupInProgress || feedReadInProgress)
        .accessibilityLabel(isRetrying
            ? "Updating read status for \(title)"
            : "Retry read status for \(title)")
        .accessibilityHint("Marks it as read without opening the notification.")
    }

    private func notificationMarkReadButton(
        _ row: InAppNotificationRow,
        title: String
    ) -> some View {
        let isMarkingRead = retryingReadID == row.id
        return Button { Task { await markReadWithoutOpening(for: row) } } label: {
            Group {
                if isMarkingRead {
                    ProgressView().tint(accent)
                } else {
                    Image(systemName: "checkmark")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(muted)
                }
            }
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(notificationOpenInProgress || retryingReadID != nil || markingVisibleRead ||
                  initialPushLookupInProgress || feedReadInProgress)
        .accessibilityLabel(isMarkingRead ? "Marking read: \(title)" : "Mark read: \(title)")
        .accessibilityHint("Marks this notification as read without opening it.")
        .accessibilityIdentifier("notification-feed.mark-read.\(row.id.uuidString)")
    }

    @ViewBuilder private func destination(for target: CosignNotificationTarget) -> some View {
        switch target {
        case .dealMessage(let notice):
            if let listOwnerID {
                MessageNoticeDetail(target: .deal(notice), ownerID: listOwnerID)
            }
        case .campaignRoomMessage(let notice):
            if let listOwnerID {
                MessageNoticeDetail(target: .room(notice), ownerID: listOwnerID)
            }
        case .creatorFriendMessage(let profileID, let notificationID, let messageID):
            if let listOwnerID {
                MessageNoticeDetail(
                    target: .friend(profileID: profileID, notificationID: notificationID, messageID: messageID),
                    ownerID: listOwnerID
                )
            }
        case .creatorFriendRequest(let connectionID, let eventID):
            CreatorCommunityView(initialFriendNotice: CreatorFriendNoticeRoute(
                eventID: eventID, connectionID: connectionID, bucket: "incoming"
            ))
        case .creatorFriendAccepted(let connectionID, let eventID):
            CreatorCommunityView(initialFriendNotice: CreatorFriendNoticeRoute(
                eventID: eventID, connectionID: connectionID, bucket: "friends"
            ))
        case .creatorCircleInvite(let invitationID):
            CreatorCommunityView(initialCircleInvitationID: invitationID)
        case .creatorCircleMention(let circleID, let channelID, let messageID, let notificationID):
            CreatorCommunityView(
                initialCircleID: circleID,
                initialCircleChannelID: channelID,
                initialCircleMessageID: messageID,
                initialCircleMentionNoticeID: notificationID
            )
        case .creatorCircleJoinRequest(let circleID, let notificationID):
            CreatorCommunityView(initialCircleID: circleID, initialJoinRequestNoticeID: notificationID)
        case .creatorCircleJoinDecision(let notice):
            if let listOwnerID {
                CircleJoinDecisionNoticeDetail(target: notice, ownerID: listOwnerID)
            }
        case .creatorApplicationUnderReview(_, let campaignID, let campaignVersion):
            PublicCampaignDetailView(
                campaignID: campaignID,
                expectedPublishedVersion: campaignVersion
            )
        case .creatorApplicationPassed(let campaignID, let campaignVersion):
            PublicCampaignDetailView(
                campaignID: campaignID,
                expectedPublishedVersion: campaignVersion
            )
        case .creatorOutreachOffer(let dealID):
            CreatorDealsView(initialOutreachDealID: dealID)
        case .creatorDeliverable(let notice):
            if let listOwnerID {
                DealDeliverablesView(
                    dealID: notice.dealID, role: .creator, standalone: true,
                    initialDeliverableID: notice.deliverableID, expectedOwnerID: listOwnerID,
                    creatorReviewNotice: notice
                )
                .id(notice.notificationID)
            }
        case .creatorRoom(let campaignID, let dealID):
            CampaignRoomView(campaignID: campaignID, workspaceID: nil,
                             dealID: dealID)
        case .brandMessage(let dealID, let workspaceID):
            NotificationDealConversationDestination(
                dealID: dealID, role: .brand, workspaceID: workspaceID
            )
        case .brandDeliverable(let notice):
            if let listOwnerID {
                BrandDeliverableNotificationDestination(target: notice, ownerID: listOwnerID)
            }
        case .brandCampaignPostLink(let dealID, let workspaceID, let notificationID):
            if let listOwnerID {
                BrandCampaignPostNotificationDestination(
                    dealID: dealID, workspaceID: workspaceID, notificationID: notificationID, ownerID: listOwnerID
                )
            }
        case .brandApplication(let applicationID, let campaignID, let workspaceID):
            BrandApplicantDeepLinkView(
                applicationID: applicationID, campaignID: campaignID,
                workspaceID: workspaceID
            )
        case .brandCompletion(let dealID, let workspaceID):
            if DealCompletionDisputeAvailability.participantReady, let listOwnerID {
                dealCompletionDestination(dealID: dealID, workspaceID: workspaceID, ownerID: listOwnerID)
            } else if !CosignBackend.isProduction {
                NotificationBrandDealWorkspaceDestination(
                    dealID: dealID, workspaceID: workspaceID,
                    screenTitle: "Payment status"
                ) { _ in
                    DealPaymentStatusView(
                        dealID: dealID, role: .brand, stage: .creatorMarkedComplete, brandWorkspaceID: workspaceID
                    )
                }
            }
        case .creatorCompletionDispute(let dealID, let notificationID):
            completionReviewDestination(dealID: dealID, notificationID: notificationID, role: .creator) {
                CreatorDealWorkspaceView(dealID: dealID, initialSection: .completionReview)
            }
        case .brandCompletionDispute(let dealID, let workspaceID, let notificationID):
            completionReviewDestination(dealID: dealID, notificationID: notificationID, role: .brand) {
                NotificationBrandDealWorkspaceDestination(
                    dealID: dealID, workspaceID: workspaceID,
                    screenTitle: "Payment status"
                ) { card in
                    if let stage = CosignDealStage(rawValue: card.deal_stage.rawValue) {
                        DealPaymentStatusView(dealID: dealID, role: .brand, stage: stage, brandWorkspaceID: workspaceID)
                    }
                }
            }
        case .creatorCompletionApproved(let target):
            if let listOwnerID, CosignBackend.dealCompletionEnabled || CosignBackend.dealPaymentRecordsEnabled {
                CreatorCompletionApprovalNoticeDetail(target: target, ownerID: listOwnerID)
                    .id(target.notificationID)
            } else if !CosignBackend.isProduction {
                NotificationDealConversationDestination(dealID: target.dealID, role: .creator)
            }
        case .creatorContractReview(let dealID):
            CreatorDealWorkspaceView(dealID: dealID, initialSection: .agreement)
        case .creatorWithdrawnDeal(let dealID, let campaignID):
            NotificationDealConversationDestination(
                dealID: dealID, role: .creator, archivedCreatorCampaignID: campaignID
            )
        case .brandContract(let dealID, let workspaceID):
            NotificationBrandDealWorkspaceDestination(
                dealID: dealID, workspaceID: workspaceID,
                screenTitle: "Agreements"
            ) { card in
                if CosignBackend.isProduction {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 12) {
                            Text(card.contract_state.title)
                                .font(.headline)
                                .accessibilityAddTraits(.isHeader)
                            if let listOwnerID, card.hasSignedCopy {
                                SignedDealContractCopyView(
                                    dealID: card.deal_id, expectedVersion: card.contract_version,
                                    expectedOwnerID: listOwnerID
                                )
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(CosignTheme.mobileContentInset)
                    }
                } else {
                    BrandContractsView(
                        workspaceID: workspaceID,
                        brandName: "Brand",
                        initialDealID: dealID
                    )
                }
            }
        case .creatorWallet(let notificationID, let event):
            if let listOwnerID {
                CreatorWalletNoticeDetail(
                    notificationID: notificationID, event: event, ownerID: listOwnerID
                )
            }
        case .creatorCampaignDeadline(let dealID):
            CreatorDealWorkspaceView(dealID: dealID)
        case .brandCampaignDeadline(let campaignID, let workspaceID):
            NotificationBrandCampaignDeadlineDestination(
                campaignID: campaignID, workspaceID: workspaceID
            )
        case .supportTicket(let ticketID):
            if let listOwnerID {
                SupportTicketsView(appearance: .system, initialTicketID: ticketID, linkedOwnerID: listOwnerID)
            }
        }
    }

    private func dealCompletionDestination(dealID: UUID, workspaceID: UUID?, ownerID: UUID) -> some View {
        ScrollView {
            DealCompletionWorkspaceView(dealID: dealID, workspaceID: workspaceID, expectedOwnerID: ownerID)
                .padding(CosignTheme.mobileContentInset)
        }
        .navigationTitle("Completion")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func completionReviewDestination<DealDestination: View>(
        dealID: UUID, notificationID: UUID, role: DealDeliverableActorRole,
        @ViewBuilder deal: @escaping () -> DealDestination
    ) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if DealCompletionDisputeAvailability.participantReady, let listOwnerID {
                    DealCompletionDisputePanel(
                        dealID: dealID, role: role, stage: nil,
                        expectedOwnerID: listOwnerID, notificationID: notificationID
                    )
                } else {
                    Text("Completion review is unavailable in this build.")
                        .font(.subheadline)
                        .foregroundStyle(muted)
                }
                if role == .creator || !CosignBackend.isProduction {
                    NavigationLink {
                        deal()
                    } label: {
                        Label("Open deal", systemImage: "arrow.up.right")
                            .frame(minHeight: 44)
                    }
                    .buttonStyle(.bordered)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
        }
        .navigationTitle("Completion review")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var loadingState: some View {
        HStack(spacing: 12) {
            ProgressView().tint(accent).accessibilityHidden(true)
            Text("Loading notifications")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(muted)
        }
        .frame(maxWidth: .infinity, minHeight: 112)
        .background(glassSurface(RoundedRectangle(cornerRadius: 21, style: .continuous)))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Loading notifications")
        .accessibilityIdentifier("notification-feed.loading")
    }

    private var loadFailureState: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Couldn’t load notifications", systemImage: "exclamationmark.triangle")
                .font(.headline)
                .foregroundStyle(ink)
                .fixedSize(horizontal: false, vertical: true)

            Button("Retry") { Task { await refreshAfterRealtimeInvalidation() } }
                .buttonStyle(.borderedProminent)
                .tint(actionFill)
                .foregroundStyle(actionForeground)
                .frame(minHeight: 44)
                .accessibilityHint("Loads your notifications again.")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(glassSurface(RoundedRectangle(cornerRadius: 21, style: .continuous)))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("notification-feed.failure")
    }

    private var refreshFailureState: some View {
        HStack(alignment: .center, spacing: 12) {
            Label("Couldn’t refresh", systemImage: "arrow.clockwise.circle")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(ink)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Button("Retry") { Task { await refreshAfterRealtimeInvalidation() } }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(accent)
                .frame(minWidth: 44, minHeight: 44)
                .accessibilityHint("Refreshes the notification list.")
        }
        .padding(.leading, 14)
        .padding(.trailing, 8)
        .background(glassSurface(RoundedRectangle(cornerRadius: 16, style: .continuous)))
        .accessibilityElement(children: .contain)
    }

    private var emptyState: some View {
        Text("No notifications yet")
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(ink)
        .frame(maxWidth: .infinity, minHeight: 72, alignment: .leading)
        .padding(.horizontal, 16)
        .background(glassSurface(RoundedRectangle(cornerRadius: 21, style: .continuous)))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("notification-feed.empty")
    }

    @ViewBuilder private func glassSurface<Shape: InsettableShape>(_ shape: Shape) -> some View {
        if dark {
            shape.fill(surface)
                .overlay { shape.fill(CosignTheme.darkAppearanceAccent.opacity(0.07)) }
                .overlay {
                    shape.strokeBorder(cardBorder, lineWidth: 1)
                }
                .shadow(color: accent.opacity(0.13), radius: 17, x: 0, y: 7)
        } else {
            shape.fill(CosignTheme.contentGlassWash)
                .overlay { shape.strokeBorder(CosignTheme.contentGlassBorder, lineWidth: 0.9) }
                .shadow(color: accent.opacity(0.07), radius: 17, x: 0, y: 7)
        }
    }

    private func title(for row: InAppNotificationRow) -> String {
        switch row.event_type {
        case .privateMessage:
            role == .creator ? "Brand message" : "Creator message"
        case .creatorFriendMessage: "Friend message"
        case .friendRequest: "Friend request"
        case .friendAccepted: "Friend request accepted"
        case .circleInvite: "Circle invitation"
        case .circleMention: "Circle mention"
        case .circleJoinRequest: "Circle join request"
        case .circleJoinApproved: "Circle request approved"
        case .circleJoinDeclined: "Circle request declined"
        case .campaignAnnouncement: "Campaign update"
        case .campaignRoomMessage: "Campaign room message"
        case .applicationAccepted: "Application accepted"
        case .contractForReview: "Agreement ready for review"
        case .contractWithdrawnPreStart: "Deal withdrawn before work started"
        case .creatorContractSigned: "Creator signed the agreement"
        case .applicationPassed: "Application decision"
        case .applicationUnderReview: "Application under review"
        case .applicationWithdrawn: "Application withdrawn"
        case .brandOutreach: "Brand invitation"
        case .campaignOutreachResponse: "Creator responded to your invitation"
        case .completionSubmitted: "Completion ready for review"
        case .completionApproved: "Work approved"
        case .completionDisputed: "Completion review requested"
        case .disputeResponseReceived: "Creator responded to review"
        case .disputeResolved: "Completion review decided"
        case .newApplication: "New applicant"
        case .deliverableSubmitted: "Deliverable submitted"
        case .revisionRequested: "Revision requested"
        case .deliverableApproved: "Deliverable approved"
        case .campaignPostLinked: "Creator matched a campaign post"
        case .creatorPayoutPaid: "Withdrawal complete"
        case .creatorPayoutFailed: "Payout needs attention"
        case .paymentAvailable: "Funds available"
        case .campaignDueSoon: "Campaign deadline is coming up"
        case .campaignDeadline: "Applications close soon"
        case .supportTicketReply: "Support replied"
        case .unsupported: "New activity"
        }
    }

    private func body(for row: InAppNotificationRow, canOpen: Bool) -> String? {
        if CosignBackend.isProduction && !canOpen {
            switch row.event_type {
            case .contractWithdrawnPreStart: return "The Brand archived this deal."
            case .brandOutreach: return "A Brand invited you to work on a campaign."
            case .creatorContractSigned: return nil
            case .disputeResolved: return "Cosign recorded a decision."
            case .paymentAvailable: return "Your campaign payment cleared."
            case .campaignDueSoon: return "An active campaign deadline is within 24 hours."
            case .campaignDeadline: return "Applications for one of your campaigns close within 24 hours."
            default: break
            }
        }
        return switch row.event_type {
        case .contractForReview:
            "The Brand signed and sent the agreement for your review."
        case .contractWithdrawnPreStart:
            "The Brand archived this deal. You can still read the conversation."
        case .brandOutreach:
            "A Brand invited you to work on a campaign. Review the invitation and respond in Deals."
        case .creatorContractSigned:
            "The signed copy is available in Contracts."
        case .applicationPassed:
            "You weren’t selected for this campaign."
        case .applicationWithdrawn:
            "The creator withdrew this application."
        case .completionApproved:
            "The Brand approved your completed work."
        case .completionDisputed:
            "The Brand asked Cosign to review a completed deliverable. Completion and payment are paused."
        case .disputeResponseReceived:
            "The Creator added a response. The case is ready for Cosign’s review."
        case .disputeResolved:
            "Cosign recorded a decision. Review the outcome and next step."
        case .friendRequest:
            "A Creator wants to connect with you."
        case .friendAccepted:
            "You’re now connected on Cosign."
        case .circleMention:
            "A Creator mentioned you in a Circle."
        case .circleJoinRequest:
            "A Creator requested to join your Circle."
        case .circleJoinApproved:
            "Your request to join a Circle was approved."
        case .circleJoinDeclined:
            "Your request to join a Circle was declined."
        case .campaignPostLinked:
            "A Creator matched a verified social post to this campaign."
        case .creatorPayoutPaid:
            "Stripe confirmed this payout."
        case .creatorPayoutFailed:
            "Stripe reported a problem with this payout."
        case .paymentAvailable:
            "Your cleared campaign payment is now in Wallet."
        case .campaignDueSoon:
            "An active campaign deadline is within 24 hours. Open the deal to review your work."
        case .campaignDeadline:
            "Applications for one of your campaigns close within 24 hours. Review the campaign before its listing closes."
        case .unsupported:
            "Update Cosign to open this notification."
        default:
            nil
        }
    }

    private func symbol(for row: InAppNotificationRow) -> String {
        switch row.event_type {
        case .privateMessage, .creatorFriendMessage: "bubble.left.and.bubble.right.fill"
        case .friendRequest, .friendAccepted, .circleInvite, .circleMention,
             .circleJoinRequest, .circleJoinApproved, .circleJoinDeclined: "person.2.fill"
        case .campaignAnnouncement: "megaphone.fill"
        case .campaignRoomMessage: "bubble.left.fill"
        case .brandOutreach: "envelope.badge.fill"
        case .campaignOutreachResponse: "bubble.left.and.bubble.right.fill"
        case .applicationPassed: "xmark.circle.fill"
        case .applicationAccepted, .deliverableApproved: "checkmark.seal.fill"
        case .contractForReview, .creatorContractSigned: "doc.text.fill"
        case .contractWithdrawnPreStart: "archivebox.fill"
        case .applicationUnderReview: "eye.fill"
        case .completionSubmitted: "checkmark.circle.fill"
        case .completionApproved: "checkmark.seal.fill"
        case .completionDisputed, .disputeResponseReceived, .disputeResolved: "scale.3d"
        case .newApplication, .applicationWithdrawn: "person.crop.rectangle.stack.fill"
        case .deliverableSubmitted: "doc.text.fill"
        case .revisionRequested: "arrow.uturn.backward.circle.fill"
        case .campaignPostLinked: "play.rectangle.fill"
        case .creatorPayoutPaid: "checkmark.circle.fill"
        case .creatorPayoutFailed: "exclamationmark.arrow.circlepath"
        case .paymentAvailable: "dollarsign.circle.fill"
        case .campaignDueSoon, .campaignDeadline: "calendar.badge.clock"
        case .supportTicketReply: "bubble.left.and.bubble.right.fill"
        case .unsupported: "bell.badge.fill"
        }
    }

    private func actionLabel(for row: InAppNotificationRow) -> String {
        switch row.event_type {
        case .privateMessage, .creatorFriendMessage: "Open message"
        case .friendRequest: "Review request"
        case .friendAccepted: "View friends"
        case .circleInvite: "View invitation"
        case .circleMention: "View message"
        case .circleJoinRequest: "Review request"
        case .circleJoinApproved, .circleJoinDeclined: "View decision"
        case .campaignAnnouncement: "View update"
        case .campaignRoomMessage, .applicationAccepted: "Open room"
        case .brandOutreach: "View invitation"
        case .contractForReview: "Review agreement"
        case .contractWithdrawnPreStart: "View archived conversation"
        case .creatorContractSigned: "View agreement"
        case .applicationPassed: "View campaign"
        case .campaignOutreachResponse: "Open conversation"
        case .applicationUnderReview: "View campaign"
        case .completionSubmitted: "Review completion"
        case .completionApproved:
            (CosignBackend.dealCompletionEnabled || CosignBackend.dealPaymentRecordsEnabled)
                ? "View approval" : "Open conversation"
        case .completionDisputed, .disputeResolved: "View case"
        case .disputeResponseReceived: "Review case"
        case .newApplication: "Review applicant"
        case .applicationWithdrawn: "View application"
        case .deliverableSubmitted, .revisionRequested: "Review"
        case .deliverableApproved: "View"
        case .campaignPostLinked: "Review post"
        case .creatorPayoutPaid, .creatorPayoutFailed, .paymentAvailable: "View activity"
        case .campaignDueSoon: "Open deal"
        case .campaignDeadline: "Review applicants"
        case .supportTicketReply: "Open support case"
        case .unsupported: "Update Cosign to open"
        }
    }

    @MainActor private func refreshWhileActive() async {
        guard InAppNotificationRefreshPolicy.shouldRefresh(
            isSceneActive: scenePhase == .active, isCancelled: Task.isCancelled
        ) else { return }
        if listOwnerID == nil && rows.isEmpty {
            await refresh()
        } else {
            await refreshAfterRealtimeInvalidation()
        }
        while InAppNotificationRefreshPolicy.shouldRefresh(
            isSceneActive: scenePhase == .active, isCancelled: Task.isCancelled
        ) {
            guard let ownerID = listOwnerID else {
                guard await waitForRealtimeRetry() else { return }
                await refreshAfterRealtimeInvalidation()
                continue
            }

            do {
                let client = try CosignBackend.client
                let currentOwnerID = client.auth.currentSession?.user.id
                guard currentOwnerID == ownerID else {
                    await refreshAfterRealtimeInvalidation()
                    continue
                }

                let channel = client.channel(
                    InAppNotificationRealtimeContract.topic(for: ownerID)
                ) { config in
                    config.isPrivate = true
                }
                let updates = channel.broadcastStream(
                    event: InAppNotificationRealtimeContract.event
                )
                let reconnects = channel.statusChange
                let reconnectTask = Task { @MainActor in
                    var hasSubscribed = false
                    for await status in reconnects {
                        guard InAppNotificationRefreshPolicy.shouldRefresh(
                            isSceneActive: scenePhase == .active,
                            isCancelled: Task.isCancelled
                        ) else { break }
                        if case .subscribed = status {
                            if hasSubscribed {
                                let authenticatedOwnerID = client.auth.currentSession?.user.id
                                guard authenticatedOwnerID == ownerID else {
                                    await refreshAfterRealtimeInvalidation()
                                    break
                                }
                                scheduleRealtimeRefresh()
                            } else {
                                hasSubscribed = true
                            }
                            continue
                        }

                        guard case .unsubscribed = status, hasSubscribed else { continue }
                        do {
                            try await Task.sleep(
                                nanoseconds: InAppNotificationRefreshPolicy
                                    .realtimeReconnectGraceNanoseconds
                            )
                        } catch {
                            return
                        }
                        let stillUnsubscribed: Bool
                        if case .unsubscribed = channel.status {
                            stillUnsubscribed = true
                        } else {
                            stillUnsubscribed = false
                        }
                        guard InAppNotificationRefreshPolicy.shouldRecoverUnsubscribedRealtimeChannel(
                            hasSubscribed: hasSubscribed,
                            isStillUnsubscribed: stillUnsubscribed,
                            isSceneActive: scenePhase == .active,
                            isCancelled: Task.isCancelled
                        ) else { continue }

                        await refreshAfterRealtimeInvalidation()
                        await client.removeChannel(channel)
                        realtimeConnectionGeneration += 1
                        return
                    }
                }

                do {
                    try await channel.subscribeWithError()
                    guard InAppNotificationRefreshPolicy.shouldRefresh(
                        isSceneActive: scenePhase == .active,
                        isCancelled: Task.isCancelled
                    ) else {
                        reconnectTask.cancel()
                        await client.removeChannel(channel)
                        return
                    }
                    // Close the gap between the first RPC read and the
                    // Broadcast join so changes cannot be missed at startup.
                    await refreshAfterRealtimeInvalidation()

                    // Broadcast is an invalidation hint, not a durable event
                    // log. Reconcile periodically while the screen is active
                    // in case a message is missed without a visible reconnect.
                    let periodicRefreshTask = Task { @MainActor in
                        await refreshPeriodically()
                    }
                    await withTaskCancellationHandler {
                        for await _ in updates {
                            guard InAppNotificationRefreshPolicy.shouldRefresh(
                                isSceneActive: scenePhase == .active,
                                isCancelled: Task.isCancelled
                            ) else { break }

                            let authenticatedOwnerID = client.auth.currentSession?.user.id
                            guard authenticatedOwnerID == ownerID else {
                                await refreshAfterRealtimeInvalidation()
                                break
                            }
                            scheduleRealtimeRefresh()
                        }
                    } onCancel: {
                        periodicRefreshTask.cancel()
                    }
                    periodicRefreshTask.cancel()
                } catch {
                    // Keep the notification list usable if Realtime is disabled
                    // or its authenticated channel cannot be joined.
                }
                reconnectTask.cancel()
                await client.removeChannel(channel)
            } catch {
                // Authentication or channel setup can recover on the next pass.
            }

            guard await waitForRealtimeRetry() else { return }
            await refreshAfterRealtimeInvalidation()
        }
    }

    @MainActor private func watchAuthChanges() async {
        guard let client = try? CosignBackend.client else { return }
        for await (event, session) in client.auth.authStateChanges {
            guard !Task.isCancelled, event != .initialSession else { continue }
            let eventOwnerID = session?.user.id
            guard eventOwnerID != listOwnerID else { continue }

            generation += 1
            clearAccountScopedState()
            listOwnerID = nil
            loading = true
            refreshing = false
            failed = false
            loadingMore = false
            moreFailed = false
            realtimeRefreshPending = false
            realtimeRefreshTask?.cancel()
            realtimeRefreshTask = nil
            realtimeConnectionGeneration += 1
        }
    }

    @MainActor private func scheduleRealtimeRefresh() {
        if feedReadInProgress || notificationOpenInProgress ||
            retryingReadID != nil || markingVisibleRead || initialPushLookupInProgress {
            realtimeRefreshPending = true
            return
        }
        realtimeRefreshTask?.cancel()
        realtimeRefreshTask = Task { @MainActor in
            do {
                try await Task.sleep(
                    nanoseconds: InAppNotificationRefreshPolicy.realtimeDebounceNanoseconds
                )
            } catch {
                return
            }
            guard InAppNotificationRefreshPolicy.shouldRefresh(
                isSceneActive: scenePhase == .active, isCancelled: Task.isCancelled
            ) else { return }
            await refreshAfterRealtimeInvalidation()
        }
    }

    @MainActor private func waitForRealtimeRetry() async -> Bool {
        do {
            try await Task.sleep(
                nanoseconds: InAppNotificationRefreshPolicy.activeRefreshIntervalNanoseconds
            )
        } catch {
            return false
        }
        return InAppNotificationRefreshPolicy.shouldRefresh(
            isSceneActive: scenePhase == .active, isCancelled: Task.isCancelled
        )
    }

    @MainActor private func refreshPeriodically() async {
        while InAppNotificationRefreshPolicy.shouldRefresh(
            isSceneActive: scenePhase == .active, isCancelled: Task.isCancelled
        ) {
            guard await waitForRealtimeRetry() else { return }
            await refreshAfterRealtimeInvalidation()
        }
    }

    @MainActor private func refreshAfterRealtimeInvalidation() async {
        guard InAppNotificationRefreshPolicy.canApplyRealtimeInvalidation(
            isSceneActive: scenePhase == .active,
            isCancelled: Task.isCancelled,
            isLoading: loading,
            isRefreshing: refreshing,
            isLoadingMore: loadingMore,
            isOpeningNotification: notificationOpenInProgress || initialPushLookupInProgress,
            isRetryingRead: retryingReadID != nil || markingVisibleRead
        ) else {
            realtimeRefreshPending = true
            return
        }
        realtimeRefreshPending = false
        await refresh()
    }

    @MainActor private func flushPendingRealtimeRefresh() async {
        guard realtimeRefreshPending,
              InAppNotificationRefreshPolicy.canApplyRealtimeInvalidation(
                  isSceneActive: scenePhase == .active,
                  isCancelled: Task.isCancelled,
                  isLoading: loading,
                  isRefreshing: refreshing,
                  isLoadingMore: loadingMore,
                  isOpeningNotification: notificationOpenInProgress || initialPushLookupInProgress,
                  isRetryingRead: retryingReadID != nil || markingVisibleRead
              ) else { return }
        realtimeRefreshPending = false
        await refresh()
    }

    @MainActor private func refresh() async {
        generation += 1
        let request = generation
        loading = rows.isEmpty
        refreshing = !rows.isEmpty
        failed = false
        loadingMore = false
        moreFailed = false
        openingID = nil
        retryingReadID = nil

        guard let ownerID = currentNotificationOwnerID() else {
            guard request == generation else { return }
            clearAccountScopedState()
            listOwnerID = nil
            loading = false
            refreshing = false
            failed = true
            return
        }
        guard request == generation else { return }
        if let listOwnerID, listOwnerID != ownerID {
            clearAccountScopedState()
            NativeApplicationBadgeCoordinator.clear()
            loading = true
            refreshing = false
        }
        listOwnerID = ownerID

        do {
            let result = try await InAppNotificationPagePolicy.refreshedSnapshot(
                through: rows.last?.pageCursor
            ) { before in
                let page = try await InAppNotificationsService.list(
                    role: role, expectedOwnerID: ownerID, before: before)
                guard isCurrentListRequest(request, ownerID: ownerID) else {
                    throw InAppNotificationsError.ownerChanged
                }
                return page
            }
            let badge = try? await InAppNotificationsService.unreadCount(
                role: role, expectedOwnerID: ownerID)
            guard isCurrentListRequest(request, ownerID: ownerID) else {
                discardStaleListRequest(request)
                return
            }
            try Task.checkCancellation()
            rows = result.notifications
            cursor = result.nextCursor
            readStatusFailures.formIntersection(
                Set(rows.filter { $0.read_at == nil }.map(\.id))
            )
            if let badge {
                unreadCount = badge
                NativeApplicationBadgeCoordinator.refresh(expectedOwnerID: ownerID)
            }
            loading = false
            refreshing = false
            await locateInitialPushNotificationIfNeeded()
        } catch {
            guard request == generation else { return }
            guard isCurrentListRequest(request, ownerID: ownerID) else {
                discardStaleListRequest(request)
                return
            }
            if queuedOpen != nil {
                queuedOpen = nil
                queuedOpenUnavailable = !Task.isCancelled
            }
            failed = !Task.isCancelled
            loading = false
            refreshing = false
        }
        await resumeQueuedOpen()
        await flushPendingRealtimeRefresh()
    }

    @MainActor private func retryInitialPushLookup() async {
        guard !feedReadInProgress, !initialPushLookupInProgress,
              !notificationOpenInProgress, retryingReadID == nil, !markingVisibleRead else { return }
        initialPushLookupStarted = false
        initialPushLookupMessage = nil
        initialPushLookupCanRetry = false
        initialPushLookupActionTitle = "Retry"
        await locateInitialPushNotificationIfNeeded()
    }

    /// APNs data is only a notification ID hint. Search the authenticated,
    /// recipient-scoped RPC pages and route with the validated stored row.
    @MainActor private func locateInitialPushNotificationIfNeeded() async {
        guard let initialNotificationID, !initialPushLookupStarted else { return }
        initialPushLookupStarted = true
        initialPushLookupInProgress = true
        initialPushLookupMessage = "Finding this notification…"
        initialPushLookupCanRetry = false

        guard let ownerID = listOwnerID else {
            finishInitialPushLookup(
                message: "Couldn’t confirm your account. Retry to look for this notification.",
                canRetry: true
            )
            return
        }
        let request = generation
        guard isCurrentListRequest(request, ownerID: ownerID) else {
            discardStaleListRequest(request)
            return
        }

        if let row = rows.first(where: { $0.id == initialNotificationID }) {
            await openLocatedPushNotification(row)
            return
        }

        var nextCursor = cursor
        var fetchedPages = 0
        while let pageCursor = nextCursor,
              NativePushNotificationTapPolicy.shouldContinueNotificationLookup(
                  fetchedPages: fetchedPages, hasMore: true
              ), !Task.isCancelled {
            do {
                let page = try await InAppNotificationsService.list(
                    role: role, expectedOwnerID: ownerID, before: pageCursor
                )
                guard isCurrentListRequest(request, ownerID: ownerID) else {
                    discardStaleListRequest(request)
                    return
                }
                var seen = Set(rows.map(\.id))
                rows += page.notifications.filter { seen.insert($0.id).inserted }
                cursor = page.nextCursor
                nextCursor = page.nextCursor
                fetchedPages += 1

                if let row = page.notifications.first(where: { $0.id == initialNotificationID }) {
                    await openLocatedPushNotification(row)
                    return
                }
            } catch {
                guard request == generation else { return }
                if Task.isCancelled {
                    initialPushLookupStarted = false
                    finishInitialPushLookup(
                        message: "The search paused. Retry to open this alert.",
                        canRetry: true
                    )
                    return
                }
                guard isCurrentListRequest(request, ownerID: ownerID) else {
                    discardStaleListRequest(request)
                    return
                }
                finishInitialPushLookup(
                    message: "Couldn’t locate that notification. Retry or browse your activity below.",
                    canRetry: true
                )
                return
            }
        }

        let lookupEnd = NativePushNotificationLookupEnd.resolve(
            taskCancelled: Task.isCancelled,
            hasMore: nextCursor != nil
        )
        switch lookupEnd {
        case .paused:
            initialPushLookupStarted = false
            finishInitialPushLookup(
                message: "The search paused. Retry to open this alert.",
                canRetry: true
            )
        case .olderNotificationsRemain:
            finishInitialPushLookup(
                message: "This alert may be farther back. Continue searching, or load more below.",
                canRetry: lookupEnd.hasAnotherSearchBatch,
                actionTitle: "Continue search"
            )
        case .notificationNotFound:
            finishInitialPushLookup(
                message: "This alert is no longer in your notification history.",
                canRetry: false
            )
        }
    }

    @MainActor private func openLocatedPushNotification(_ row: InAppNotificationRow) async {
        guard row.target(for: role) != nil else {
            finishInitialPushLookup(
                message: "Update Cosign to open this notification.",
                canRetry: false
            )
            return
        }
        guard openTarget(for: row) != nil else {
            finishInitialPushLookup(
                message: "This notification’s destination is unavailable in this version of Cosign.",
                canRetry: false
            )
            return
        }
        finishInitialPushLookup(message: nil, canRetry: false)
        await open(row)
    }

    @MainActor private func finishInitialPushLookup(
        message: String?, canRetry: Bool, actionTitle: String = "Retry"
    ) {
        initialPushLookupInProgress = false
        initialPushLookupMessage = message
        initialPushLookupCanRetry = canRetry
        initialPushLookupActionTitle = actionTitle
    }

    @MainActor private func loadMore() async {
        guard let cursor, let ownerID = listOwnerID, !feedReadInProgress,
              !initialPushLookupInProgress, !notificationOpenInProgress, retryingReadID == nil,
              !markingVisibleRead else { return }
        let request = generation
        // Reserve the page request before the owner lookup suspends. Otherwise
        // rapid taps can start two requests for the same cursor.
        loadingMore = true
        moreFailed = false
        guard isCurrentListRequest(request, ownerID: ownerID) else {
            discardStaleListRequest(request)
            return
        }
        do {
            let page = try await InAppNotificationsService.list(
                role: role, expectedOwnerID: ownerID, before: cursor)
            guard isCurrentListRequest(request, ownerID: ownerID) else {
                discardStaleListRequest(request)
                return
            }
            var seen = Set(rows.map(\.id))
            rows += page.notifications.filter { seen.insert($0.id).inserted }
            self.cursor = page.nextCursor
        } catch {
            guard request == generation else { return }
            guard isCurrentListRequest(request, ownerID: ownerID) else {
                discardStaleListRequest(request)
                return
            }
            moreFailed = true
        }
        if request == generation {
            loadingMore = false
            await resumeQueuedOpen()
            await flushPendingRealtimeRefresh()
        }
    }

    @MainActor private func markVisibleNotificationsRead() async {
        guard !feedReadInProgress, InAppNotificationBatchReadPolicy.canStart(
            isMarkingVisibleRead: markingVisibleRead,
            isOpeningNotification: notificationOpenInProgress,
            isRetryingRead: retryingReadID != nil,
            isLocatingPushNotification: initialPushLookupInProgress
        ), let ownerID = listOwnerID else { return }
        let notificationIDs = visibleUnreadNotificationIDs
        guard !notificationIDs.isEmpty else { return }

        // Reserve the snapshot before awaiting the first batch request.
        markingVisibleRead = true
        let request = generation
        let batchLimit = InAppNotificationsService.readBatchLimit
        for offset in stride(from: 0, to: notificationIDs.count, by: batchLimit) {
            guard isCurrentListRequest(request, ownerID: ownerID) else {
                discardStaleListRequest(request)
                return
            }
            let ids = Array(notificationIDs[offset..<min(offset + batchLimit, notificationIDs.count)])
            let confirmed: [UUID: String]
            do {
                confirmed = try await InAppNotificationsService.markLoadedRead(
                    ids: ids, role: role, expectedOwnerID: ownerID)
            } catch {
                confirmed = [:]
            }
            guard isCurrentListRequest(request, ownerID: ownerID) else {
                discardStaleListRequest(request)
                return
            }
            let requested = Set(ids)
            for index in rows.indices where rows[index].read_at == nil && requested.contains(rows[index].id) {
                let notificationID = rows[index].id
                if let readAt = confirmed[notificationID] {
                    rows[index].read_at = readAt
                    readStatusFailures.remove(notificationID)
                    unreadCount = unreadCount.map { max(0, $0 - 1) }
                } else {
                    readStatusFailures.insert(notificationID)
                }
            }
        }

        guard request == generation else { return }
        if isCurrentListRequest(request, ownerID: ownerID) {
            if let badge = try? await InAppNotificationsService.unreadCount(
                role: role, expectedOwnerID: ownerID) {
                guard isCurrentListRequest(request, ownerID: ownerID) else {
                    discardStaleListRequest(request)
                    return
                }
                unreadCount = badge
                NativeApplicationBadgeCoordinator.refresh(expectedOwnerID: ownerID)
            }
            markingVisibleRead = false
            await flushPendingRealtimeRefresh()
        } else {
            discardStaleListRequest(request)
        }
    }

    @MainActor private func resumeQueuedOpen() async {
        guard let pending = queuedOpen else { return }
        queuedOpen = nil
        guard !Task.isCancelled, scenePhase == .active, selected == nil,
              isCurrentListRequest(generation, ownerID: pending.ownerID) else { return }
        guard let row = pending.resolve(
            in: rows, ownerID: listOwnerID, role: role, release: releaseDestinations
        ) else {
            queuedOpenUnavailable = true
            return
        }
        await open(row)
    }

    @MainActor private func open(_ row: InAppNotificationRow) async {
        guard !Task.isCancelled, !notificationOpenInProgress, selected == nil,
              retryingReadID == nil, !markingVisibleRead,
              !initialPushLookupInProgress,
              let target = openTarget(for: row), let ownerID = listOwnerID else { return }
        let request = generation
        guard isCurrentListRequest(request, ownerID: ownerID) else {
            discardStaleListRequest(request)
            return
        }
        queuedOpenUnavailable = false
        // Navigation for an already-read row can start without changing the snapshot.
        if feedReadInProgress && row.read_at == nil {
            queuedOpen = .init(notificationID: row.id, ownerID: ownerID, target: target)
            return
        }
        openingID = row.id
        if row.read_at == nil {
            do {
                let readAt = try await InAppNotificationsService.markRead(
                    id: row.id, expectedOwnerID: ownerID)
                guard isCurrentListRequest(request, ownerID: ownerID) else {
                    discardStaleListRequest(request)
                    return
                }
                updateReadStatus(for: row, readAt: readAt)
                NativeApplicationBadgeCoordinator.refresh(expectedOwnerID: ownerID)
            } catch {
                guard request == generation else { return }
                guard isCurrentListRequest(request, ownerID: ownerID) else {
                    discardStaleListRequest(request)
                    return
                }
                let currentUnreadIDs = Set(rows.filter { $0.read_at == nil }.map(\.id))
                if InAppNotificationRequestPolicy.mayApplyReadFailure(
                    notificationID: row.id, requestGeneration: request,
                    currentGeneration: generation, currentUnreadIDs: currentUnreadIDs
                ) {
                    readStatusFailures.insert(row.id)
                }
            }
        }
        guard isCurrentListRequest(request, ownerID: ownerID) else {
            discardStaleListRequest(request)
            return
        }
        selected = target
        let analyticsRoute: ProductAnalyticsRouteKey = role == .creator
            ? .creatorNotifications : .brandNotifications
        Task {
            await ProductAnalyticsService.record(
                .notificationOpened,
                at: analyticsRoute,
                eventID: row.id,
                expectedActorID: ownerID
            )
        }
        openingID = nil
        await flushPendingRealtimeRefresh()
    }

    @MainActor private func markReadWithoutOpening(for row: InAppNotificationRow) async {
        guard !feedReadInProgress, !notificationOpenInProgress, retryingReadID == nil, !markingVisibleRead,
              !initialPushLookupInProgress, row.read_at == nil,
              let ownerID = listOwnerID else { return }
        let request = generation
        // Disable the row action synchronously before checking the account;
        // the check awaits auth storage and otherwise leaves a same-tick gap.
        retryingReadID = row.id
        guard isCurrentListRequest(request, ownerID: ownerID) else {
            discardStaleListRequest(request)
            return
        }
        do {
            let readAt = try await InAppNotificationsService.markRead(
                id: row.id, expectedOwnerID: ownerID)
            guard isCurrentListRequest(request, ownerID: ownerID) else {
                discardStaleListRequest(request)
                return
            }
            updateReadStatus(for: row, readAt: readAt)
            NativeApplicationBadgeCoordinator.refresh(expectedOwnerID: ownerID)
        } catch {
            guard request == generation else { return }
            guard isCurrentListRequest(request, ownerID: ownerID) else {
                discardStaleListRequest(request)
                return
            }
            let currentUnreadIDs = Set(rows.filter { $0.read_at == nil }.map(\.id))
            if InAppNotificationRequestPolicy.mayApplyReadFailure(
                notificationID: row.id, requestGeneration: request,
                currentGeneration: generation, currentUnreadIDs: currentUnreadIDs
            ) {
                readStatusFailures.insert(row.id)
            }
        }
        if request == generation {
            retryingReadID = nil
            await flushPendingRealtimeRefresh()
        }
    }

    @MainActor private func isCurrentListRequest(_ request: Int, ownerID: UUID) -> Bool {
        guard InAppNotificationRequestPolicy.accepts(
            requestGeneration: request, currentGeneration: generation
        ), listOwnerID == ownerID else { return false }
        let currentOwnerID = currentNotificationOwnerID()
        return InAppNotificationViewRequestContext.accepts(
            requestGeneration: request,
            currentGeneration: generation,
            requestOwnerID: ownerID,
            currentOwnerID: currentOwnerID,
            listOwnerID: listOwnerID
        )
    }

    @MainActor private func discardStaleListRequest(_ request: Int) {
        guard request == generation else { return }
        generation += 1
        clearAccountScopedState()
        listOwnerID = nil
        loading = false
        refreshing = false
        failed = true
        loadingMore = false
        moreFailed = false
    }

    @MainActor private func clearAccountScopedState() {
        NativeApplicationBadgeCoordinator.clear()
        rows = []
        cursor = nil
        unreadCount = nil
        readStatusFailures = []
        selected = nil
        openingID = nil
        queuedOpen = nil
        queuedOpenUnavailable = false
        retryingReadID = nil
        markingVisibleRead = false
        realtimeRefreshPending = false
        realtimeRefreshTask?.cancel()
        realtimeRefreshTask = nil
        initialPushLookupStarted = false
        initialPushLookupInProgress = false
        initialPushLookupMessage = nil
        initialPushLookupCanRetry = false
        initialPushLookupActionTitle = "Retry"
    }

    @MainActor private func updateReadStatus(for row: InAppNotificationRow, readAt: String) {
        guard let index = rows.firstIndex(where: { $0.id == row.id }),
              rows[index].read_at == nil else { return }
        rows[index].read_at = readAt
        readStatusFailures.remove(row.id)
        unreadCount = unreadCount.map { max(0, $0 - 1) }
    }

    private func dateLabel(_ value: String) -> String {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let date = fractional.date(from: value) ?? ISO8601DateFormatter().date(from: value)
        guard let date else { return "Earlier" }
        let calendar = Calendar.current
        if calendar.isDateInToday(date) {
            return date.formatted(date: .omitted, time: .shortened)
        }
        if calendar.isDateInYesterday(date) { return "Yesterday" }
        if let days = calendar.dateComponents([.day], from: date, to: .now).day, days < 7 {
            return date.formatted(.dateTime.weekday(.abbreviated))
        }
        return date.formatted(date: .abbreviated, time: .omitted)
    }
}

/// Resolves the exact Brand workspace/campaign pair before showing its
/// applicant queue. The shared campaign summary RPC confirms membership and
/// workspace scope before any campaign details are rendered.
private struct NotificationBrandCampaignDeadlineDestination: View {
    let campaignID: UUID
    let workspaceID: UUID

    @State private var campaign: BrandCampaignSummary?
    @State private var resolving = true
    @State private var requestGeneration = 0

    private var contextKey: String {
        "\(campaignID.uuidString)-\(workspaceID.uuidString)"
    }

    var body: some View {
        Group {
            if let campaign, let version = campaign.published_version {
                BrandApplicantsView(
                    campaignID: campaignID,
                    workspaceID: workspaceID,
                    version: version,
                    title: campaign.title ?? "Untitled campaign",
                    kind: campaign.campaign_type,
                    initialFilter: .toReview
                )
            } else if resolving {
                VStack(spacing: 12) {
                    ProgressView().tint(CosignTheme.purple)
                    Text("Checking campaign access")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(CosignTheme.muted)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ContentUnavailableView {
                    Label("Campaign no longer available", systemImage: "lock")
                } description: {
                    Text("Cosign couldn’t confirm access to this campaign in the selected Brand workspace.")
                } actions: {
                    Button("Try again") { Task { await resolveCampaign() } }
                }
            }
        }
        .task(id: contextKey) { await resolveCampaign() }
        .task { await watchAuthChanges() }
        .onDisappear { requestGeneration += 1 }
    }

    @MainActor private func resolveCampaign() async {
        requestGeneration += 1
        let request = requestGeneration
        campaign = nil
        resolving = true

        guard let authClient = try? CosignBackend.client,
              let ownerID = authClient.auth.currentSession?.user.id else {
            resolving = false
            return
        }

        do {
            guard case .ready(let resolvedWorkspaceID, _, _) =
                    try await OnboardingResumeService.brand(
                        selectedWorkspaceID: workspaceID
                    ), resolvedWorkspaceID == workspaceID else {
                throw OnboardingResumeError.workspaceUnavailable
            }
            let resolvedCampaign = try await BrandCampaignSummariesService.findCampaign(
                campaignID: campaignID,
                workspaceID: workspaceID,
                ownerID: ownerID
            )
            guard request == requestGeneration, !Task.isCancelled,
                  let currentOwnerID = authClient.auth.currentSession?.user.id,
                  currentOwnerID == ownerID else { return }
            campaign = resolvedCampaign?.campaign_id == campaignID
                ? resolvedCampaign : nil
            resolving = false
        } catch {
            guard request == requestGeneration, !Task.isCancelled else { return }
            campaign = nil
            resolving = false
        }
    }

    @MainActor private func watchAuthChanges() async {
        guard let client = try? CosignBackend.client else { return }
        for await (event, _) in client.auth.authStateChanges {
            guard !Task.isCancelled, event != .initialSession else { continue }
            await resolveCampaign()
        }
    }
}

/// Resolves a notification's exact Brand workspace/deal pair before showing
/// the private deal screen. The deliverable RPC also checks active membership,
/// but it takes only a deal ID; keep the workspace ID carried by the alert in
/// the authorization path so stale or mismatched deep links cannot drift.
private struct MessageNoticeDetail: View {
    enum Target: Hashable {
        case deal(DealMessageNoticeTarget)
        case friend(profileID: UUID, notificationID: UUID, messageID: UUID)
        case room(CampaignRoomMessageNoticeTarget)

        var isFriend: Bool {
            if case .friend = self { return true }
            return false
        }

        var isRoom: Bool {
            if case .room = self { return true }
            return false
        }
    }

    private struct Message {
        let title: String?
        let body: String
        let sentAt: String
    }

    let target: Target
    let ownerID: UUID

    private enum Resolution {
        case message(Message)
        case legacyConversation
        case unavailable
        case failed
    }

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var colorScheme
    @State private var observedOwnerID: UUID?
    @State private var authChecked = false
    @State private var result: (target: Target, resolution: Resolution)?
    @State private var requestID = UUID()
    @State private var verifiedDealNotice: DealMessageNoticeTarget?
    @State private var openedDealConversation: DealConversationNoticeScope?

    private var activeTarget: Target? {
        guard scenePhase == .active, observedOwnerID == ownerID,
              currentNotificationOwnerID() == ownerID else { return nil }
        return target
    }

    private var visibleResolution: Resolution? {
        guard let result, result.target == activeTarget else { return nil }
        return result.resolution
    }

    private var accessibilityPrefix: String {
        switch target {
        case .friend: "friend-message-notice"
        case .deal: "deal-message-notice"
        case .room: "room-message-notice"
        }
    }

    var body: some View {
        Group {
            if case .legacyConversation = visibleResolution {
                conversation(allowsLegacyFallback: true)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        switch visibleResolution {
                        case .message(let message):
                            messageCard(message)
                            Group {
                                if case .deal(let notice) = target {
                                    Button {
                                        openedDealConversation = DealConversationNoticeScope(
                                            target: notice, ownerID: ownerID, allowsLegacyFallback: false
                                        )
                                    } label: {
                                        openConversationLabel
                                    }
                                } else {
                                    NavigationLink { conversation() } label: { openConversationLabel }
                                }
                            }
                            .buttonStyle(.bordered)
                            .accessibilityIdentifier("\(accessibilityPrefix).conversation")
                        case .unavailable:
                            unavailableMessage
                        case .failed:
                            ContentUnavailableView {
                                Label("Couldn’t load this message", systemImage: "exclamationmark.circle")
                            } actions: {
                                Button("Try again") { Task { await loadMessage() } }
                                    .frame(minHeight: 44)
                            }
                        case nil, .legacyConversation:
                            if authChecked && observedOwnerID != ownerID {
                                unavailableMessage
                            } else {
                                ProgressView("Checking message access…")
                                    .frame(maxWidth: .infinity, minHeight: 72)
                            }
                        }
                    }
                    .frame(maxWidth: CosignTheme.workspaceContentMaxWidth, alignment: .leading)
                    .frame(maxWidth: .infinity)
                    .padding(CosignTheme.mobileContentInset)
                }
                .navigationTitle(target.isRoom ? "Campaign Room" : "Conversation")
                .navigationBarTitleDisplayMode(.inline)
                .refreshable { await loadMessage() }
            }
        }
        .navigationDestination(item: $openedDealConversation) { scope in
            dealConversation(scope)
        }
        .task { await watchOwner() }
        .task(id: activeTarget) { await watchMessage() }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { invalidateResult() }
        }
    }

    private var openConversationLabel: some View {
        Label(target.isRoom ? "Open room" : "Open conversation",
              systemImage: "bubble.left.and.bubble.right")
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, minHeight: 44)
    }

    private func dealConversation(_ scope: DealConversationNoticeScope) -> some View {
        NotificationDealConversationDestination(
            dealID: scope.target.dealID, role: scope.target.role == .creator ? .creator : .brand,
            workspaceID: scope.target.workspaceID, noticeScope: scope
        )
    }

    @ViewBuilder private func conversation(allowsLegacyFallback: Bool = false) -> some View {
        switch target {
        case .deal(let deal):
            dealConversation(DealConversationNoticeScope(
                target: deal, ownerID: ownerID, allowsLegacyFallback: allowsLegacyFallback
            ))
        case .friend(let profileID, _, _):
            CreatorFriendConversationView(profileID: profileID)
        case .room(let room):
            CampaignRoomView(
                notice: room, ownerID: ownerID, allowsLegacyNoticeFallback: allowsLegacyFallback
            )
        }
    }

    private var unavailableMessage: some View {
        ContentUnavailableView("Message unavailable", systemImage: "bubble.left",
                               description: Text("This notification’s message couldn’t be opened."))
    }

    private func messageCard(_ message: Message) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(message.title ?? (target.isFriend ? "Friend" : "Campaign"))
                .font(.headline).accessibilityAddTraits(.isHeader)
            Text(DealMessagesService.dateLabel(message.sentAt))
                .font(.subheadline).foregroundStyle(.secondary)
            Group {
                if target.isFriend {
                    Text(verbatim: message.body)
                } else {
                    Text(DealMessageLinkPolicy.attributedText(in: message.body))
                }
            }
            .font(.body)
            .accessibilityIdentifier("\(accessibilityPrefix).body")
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cosignBrandCard(isDark: colorScheme == .dark, padding: 16, cornerRadius: 18)
    }

    @MainActor private func invalidateResult() {
        requestID = UUID()
        result = nil
    }

    @MainActor private func watchOwner() async {
        authChecked = true
        guard let client = try? CosignBackend.client else { return }
        observedOwnerID = client.auth.currentSession?.user.id
        for await (_, session) in client.auth.authStateChanges {
            guard !Task.isCancelled else { return }
            let currentOwnerID = session?.user.id
            if currentOwnerID != observedOwnerID { invalidateResult() }
            if currentOwnerID != ownerID { openedDealConversation = nil }
            observedOwnerID = currentOwnerID
        }
    }

    @MainActor private func watchMessage() async {
        guard let activeTarget else { return }
        await loadMessage()
        while !Task.isCancelled, self.activeTarget == activeTarget {
            if case .legacyConversation = visibleResolution { return }
            do {
                try await Task.sleep(nanoseconds: InAppNotificationRefreshPolicy.activeRefreshIntervalNanoseconds)
            } catch { return }
            guard self.activeTarget == activeTarget else { return }
            await loadMessage(clearExisting: false)
        }
    }

    @MainActor private func loadMessage(clearExisting: Bool = true) async {
        guard !Task.isCancelled, let activeTarget else { return }
        if clearExisting { invalidateResult() } else { requestID = UUID() }
        let request = requestID
        let resolution: Resolution
        do {
            let message: Message?
            switch activeTarget {
            case .deal(let deal):
                let record = try await InAppNotificationsService.dealMessageNoticeRecord(
                    target: deal, expectedOwnerID: ownerID
                )
                message = record.map { Message(title: $0.campaign_title, body: $0.body, sentAt: $0.sent_at) }
            case .friend(let profileID, let notificationID, let messageID):
                let record = try await InAppNotificationsService.friendMessageNoticeRecord(
                    profileID: profileID, notificationID: notificationID, messageID: messageID,
                    expectedOwnerID: ownerID
                )
                message = record.map { Message(title: $0.sender_display_name, body: $0.body, sentAt: $0.sent_at) }
            case .room(let room):
                let record = try await InAppNotificationsService.campaignRoomMessageNoticeRecord(
                    target: room, expectedOwnerID: ownerID
                )
                message = record.map {
                    let title = $0.channel == "announcement" ? "Campaign announcement" :
                        ($0.sender_role == "brand" ? "Brand message" : "Creator message")
                    return Message(title: title, body: $0.body, sentAt: $0.sent_at)
                }
            }
            resolution = message.map(Resolution.message) ?? .unavailable
        } catch let error as PostgrestError where error.code == "PGRST202" {
            if case .deal(let notice) = activeTarget, verifiedDealNotice == notice {
                resolution = .failed
            } else {
                resolution = .legacyConversation
            }
        } catch let error as PostgrestError where ["42501", "28000"].contains(error.code) {
            resolution = .unavailable
        } catch {
            if case .deal = activeTarget, !clearExisting,
               case .message = visibleResolution { return }
            resolution = .failed
        }
        guard !Task.isCancelled, request == requestID, self.activeTarget == activeTarget else { return }
        if case .deal(let notice) = activeTarget, case .message = resolution {
            verifiedDealNotice = notice
        }
        result = (activeTarget, resolution)
    }
}

private struct CircleJoinDecisionNoticeDetail: View {
    let target: CircleJoinDecisionNoticeTarget
    let ownerID: UUID

    private enum Resolution {
        case decision(CircleJoinDecisionNoticeRecord)
        case legacyRoom(UUID)
        case unavailable
        case failed
    }

    private struct Scope: Equatable {
        let target: CircleJoinDecisionNoticeTarget
        let session: EmailRecoverySessionPolicy.Identity
    }

    @Environment(\.scenePhase) private var scenePhase
    @State private var observedSession: EmailRecoverySessionPolicy.Identity?
    @State private var authChecked = false
    @State private var result: (scope: Scope, resolution: Resolution)?
    @State private var requestID = UUID()

    private var activeScope: Scope? {
        guard scenePhase == .active, let observedSession, observedSession.ownerID == ownerID,
              observedSession.sessionID != nil, EmailAuthService.activeRecoveryIdentity == observedSession else {
            return nil
        }
        return Scope(target: target, session: observedSession)
    }

    private var visibleResolution: Resolution? {
        guard let result, result.scope == activeScope else { return nil }
        return result.resolution
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                switch visibleResolution {
                case .decision(let record):
                    decisionDetails(record)
                case .legacyRoom(let circleID):
                    ContentUnavailableView("Circle decision unavailable", systemImage: "person.2")
                    openCircleLink(circleID)
                case .unavailable:
                    ContentUnavailableView("Circle decision unavailable", systemImage: "person.2")
                case .failed:
                    ContentUnavailableView {
                        Label("Couldn’t load the Circle decision", systemImage: "exclamationmark.circle")
                    } actions: {
                        Button("Try again") {
                            guard let scope = activeScope else { return }
                            Task { await loadDecision(in: scope, clearing: true) }
                        }
                            .frame(minHeight: 44)
                    }
                case nil:
                    if authChecked && (observedSession?.ownerID != ownerID || observedSession?.sessionID == nil) {
                        ContentUnavailableView("Circle decision unavailable", systemImage: "person.2")
                    } else {
                        ProgressView("Loading Circle decision…")
                            .frame(maxWidth: .infinity, minHeight: 72)
                    }
                }
                if visibleResolution != nil, CreatorCirclesAvailability.ready {
                    NavigationLink {
                        CreatorCommunityView(showCirclesInitially: true)
                    } label: {
                        Text("View circles").frame(minHeight: 44)
                    }
                    .buttonStyle(.bordered)
                }
            }
            .frame(maxWidth: CosignTheme.workspaceContentMaxWidth, alignment: .leading)
            .frame(maxWidth: .infinity)
            .padding(CosignTheme.mobileContentInset)
        }
        .navigationTitle("Circle request")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable {
            guard let scope = activeScope else { return }
            await loadDecision(in: scope, clearing: true)
        }
        .task(id: activeScope) {
            guard let scope = activeScope else { return }
            await watchDecision(in: scope)
        }
        .task { await watchOwner() }
        .onChange(of: activeScope) { _, next in
            if next == nil {
                requestID = UUID()
                result = nil
            }
        }
    }

    private func decisionDetails(_ record: CircleJoinDecisionNoticeRecord) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(record.decision == .approved ? "Request approved" : "Request declined")
                .font(.title2.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            if let circleName = record.circle_name {
                Text(circleName).font(.headline)
            }
            if let date = record.decisionDate {
                Text(date, format: .dateTime.year().month(.abbreviated).day().hour().minute())
                    .font(.footnote).foregroundStyle(.secondary)
                    .accessibilityLabel(Text("Decision date, \(date.formatted(date: .abbreviated, time: .shortened))"))
            }
            if record.can_open_circle, let circleID = record.circle_id,
               CreatorCirclesAvailability.ready {
                openCircleLink(circleID)
            } else if record.decision == .approved {
                Text("Access to this Circle is currently unavailable.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityIdentifier("creator-circle-decision-notification-record")
    }

    private func openCircleLink(_ circleID: UUID) -> some View {
        NavigationLink {
            CreatorCommunityView(initialCircleID: circleID)
        } label: {
            Text("Open Circle").frame(minHeight: 44)
        }
        .buttonStyle(.borderedProminent)
    }

    @MainActor private func watchOwner() async {
        authChecked = true
        guard let client = try? CosignBackend.client else { return }
        observedSession = EmailAuthService.activeRecoveryIdentity
        for await _ in client.auth.authStateChanges {
            guard !Task.isCancelled else { return }
            let next = EmailAuthService.activeRecoveryIdentity
            guard observedSession != next else { continue }
            requestID = UUID()
            result = nil
            observedSession = next
        }
    }

    @MainActor private func watchDecision(in scope: Scope) async {
        await loadDecision(in: scope, clearing: true)
        while !Task.isCancelled, activeScope == scope {
            do {
                try await Task.sleep(nanoseconds: InAppNotificationRefreshPolicy.activeRefreshIntervalNanoseconds)
            } catch {
                return
            }
            guard !Task.isCancelled, activeScope == scope else { return }
            await loadDecision(in: scope, clearing: false)
        }
    }

    @MainActor private func loadDecision(in scope: Scope, clearing: Bool) async {
        guard !Task.isCancelled, activeScope == scope else { return }
        let request = UUID()
        requestID = request
        if clearing { result = nil }
        let resolution: Resolution
        do {
            let record = try await InAppNotificationsService.circleJoinDecisionNoticeRecord(
                target: scope.target, expectedSession: scope.session
            )
            resolution = record.map(Resolution.decision) ?? .unavailable
        } catch let error as PostgrestError where error.code == "PGRST202" {
            guard !Task.isCancelled, requestID == request, activeScope == scope else { return }
            if let circleID = scope.target.expectedCircleID, CreatorCirclesAvailability.ready,
               (try? await CreatorCirclesService.room(
                    circleID, expectedOwnerID: ownerID, expectedSession: scope.session
               )) != nil {
                resolution = .legacyRoom(circleID)
            } else {
                resolution = .unavailable
            }
        } catch let error as PostgrestError where ["42501", "28000"].contains(error.code) {
            resolution = .unavailable
        } catch {
            resolution = .failed
        }
        guard !Task.isCancelled, requestID == request, activeScope == scope else { return }
        result = (scope, resolution)
    }
}

private struct CreatorCompletionApprovalNoticeDetail: View {
    let target: CreatorCompletionApprovalNoticeTarget
    let ownerID: UUID

    private enum Resolution {
        case approval(CreatorCompletionApprovalNoticeRecord)
        case legacyCompletion
        case unavailable
        case failed
    }

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var colorScheme
    @State private var observedSession: EmailRecoverySessionPolicy.Identity?
    @State private var authChecked = false
    @State private var result: (session: EmailRecoverySessionPolicy.Identity, resolution: Resolution)?
    @State private var requestID = UUID()

    private var activeSession: EmailRecoverySessionPolicy.Identity? {
        guard scenePhase == .active, let observedSession, observedSession.ownerID == ownerID,
              observedSession.sessionID != nil, EmailAuthService.activeRecoveryIdentity == observedSession else { return nil }
        return observedSession
    }

    private var visibleResolution: Resolution? {
        guard let result, result.session == activeSession else { return nil }
        return result.resolution
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                switch visibleResolution {
                case .approval(let record):
                    approvedDetails(record)
                    dealLinks
                case .legacyCompletion:
                    if CosignBackend.dealCompletionEnabled {
                        Text("Current completion status").font(.headline).accessibilityAddTraits(.isHeader)
                        DealCompletionWorkspaceView(dealID: target.dealID, workspaceID: nil, expectedOwnerID: ownerID)
                    } else {
                        unavailableState
                    }
                    dealLinks
                case .unavailable:
                    unavailableState
                case .failed:
                    ContentUnavailableView {
                        Label("Couldn’t load approval", systemImage: "exclamationmark.circle")
                    } actions: {
                        Button("Try again") { Task { await loadRecord() } }
                            .frame(minHeight: 44)
                    }
                case nil:
                    if authChecked, observedSession?.ownerID != ownerID || observedSession?.sessionID == nil {
                        unavailableState
                    } else {
                        ProgressView("Loading approval…")
                            .frame(maxWidth: .infinity, minHeight: 72)
                    }
                }
            }
            .frame(maxWidth: CosignTheme.workspaceContentMaxWidth, alignment: .leading)
            .frame(maxWidth: .infinity)
            .padding(CosignTheme.mobileContentInset)
        }
        .navigationTitle("Approval")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await loadRecord() }
        .task(id: activeSession) { await loadRecord() }
        .task { await watchAuthChanges() }
    }

    private var unavailableState: some View {
        ContentUnavailableView(
            "Approval unavailable", systemImage: "doc.text.magnifyingglass",
            description: Text("This notification’s approval couldn’t be opened.")
        )
    }

    private func approvedDetails(_ record: CreatorCompletionApprovalNoticeRecord) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Work approved", systemImage: "checkmark.seal.fill")
                .font(.headline).accessibilityAddTraits(.isHeader)
            Text("Agreement version \(record.contract_version)").font(.subheadline)
            if let date = record.approvedDate {
                Text(date.formatted(date: .abbreviated, time: .shortened))
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if record.payment_blocker == "unsupported_contract_payment_terms" {
                Text("Cosign support can help with the payment terms for this agreement.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cosignBrandCard(isDark: colorScheme == .dark, padding: 16, cornerRadius: 18)
        .accessibilityIdentifier("creator-completion-approval-record")
    }

    @ViewBuilder private var dealLinks: some View {
        if CosignBackend.dealPaymentRecordsEnabled {
            NavigationLink {
                ScrollView {
                    DealPaymentRecordsView(dealID: target.dealID, expectedOwnerID: ownerID)
                        .padding(CosignTheme.mobileContentInset)
                }
                .navigationTitle("Current payment records")
                .navigationBarTitleDisplayMode(.inline)
            } label: {
                Label("View current payment records", systemImage: "creditcard").frame(minHeight: 44)
            }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("creator-completion-approval-payment-records")
        }
        if CosignBackend.marketplaceEnabled(.creatorDealBrief) {
            NavigationLink {
                CreatorDealWorkspaceView(dealID: target.dealID, expectedOwnerID: ownerID)
            } label: {
                Label("Open deal", systemImage: "arrow.up.right").frame(minHeight: 44)
            }
            .buttonStyle(.bordered)
        }
    }

    @MainActor private func watchAuthChanges() async {
        authChecked = true
        guard let client = try? CosignBackend.client else { return }
        observedSession = EmailAuthService.activeRecoveryIdentity
        for await _ in client.auth.authStateChanges {
            guard !Task.isCancelled else { return }
            let active = EmailAuthService.activeRecoveryIdentity
            guard active != observedSession else { continue }
            requestID = UUID()
            result = nil
            observedSession = active
        }
    }

    @MainActor private func loadRecord() async {
        guard !Task.isCancelled, let session = activeSession else { return }
        let request = UUID()
        requestID = request
        result = nil
        let resolution: Resolution
        do {
            let record = try await InAppNotificationsService.creatorCompletionApprovalNoticeRecord(
                target: target, expectedSession: session
            )
            resolution = record.map(Resolution.approval) ?? .unavailable
        } catch let error as PostgrestError where error.code == "PGRST202" {
            resolution = .legacyCompletion
        } catch let error as PostgrestError where ["42501", "28000"].contains(error.code) {
            resolution = .unavailable
        } catch InAppNotificationsError.mismatchedResult {
            resolution = .unavailable
        } catch is DecodingError {
            resolution = .unavailable
        } catch is CancellationError {
            return
        } catch {
            resolution = .failed
        }
        guard !Task.isCancelled, request == requestID, activeSession == session else { return }
        result = (session, resolution)
    }
}

private struct CreatorWalletNoticeDetail: View {
    let notificationID: UUID
    let event: CosignNotificationEvent
    let ownerID: UUID

    private struct Scope: Equatable {
        let notificationID: UUID
        let event: CosignNotificationEvent
        let ownerID: UUID
    }

    private enum Resolution {
        case activity(CreatorWalletNoticeRecord)
        case unavailable
        case failed
    }

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var colorScheme
    @State private var observedOwnerID: UUID?
    @State private var authChecked = false
    @State private var result: (scope: Scope, resolution: Resolution)?
    @State private var requestID = UUID()

    private var activeScope: Scope? {
        guard scenePhase == .active, observedOwnerID == ownerID,
              currentNotificationOwnerID() == ownerID else { return nil }
        return Scope(notificationID: notificationID, event: event, ownerID: ownerID)
    }

    private var visibleResolution: Resolution? {
        guard let result, result.scope == activeScope else { return nil }
        return result.resolution
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                switch visibleResolution {
                case .activity(let record):
                    activityDetails(record)
                case .unavailable:
                    ContentUnavailableView(
                        "Wallet record unavailable", systemImage: "wallet.bifold",
                        description: Text("This notification’s record couldn’t be opened.")
                    )
                case .failed:
                    ContentUnavailableView {
                        Label("Couldn’t load wallet activity", systemImage: "exclamationmark.circle")
                    } actions: {
                        Button("Try again") { Task { await loadRecord() } }
                            .frame(minHeight: 44)
                    }
                case nil:
                    if authChecked && observedOwnerID != ownerID {
                        ContentUnavailableView("Wallet record unavailable", systemImage: "wallet.bifold")
                    } else {
                        ProgressView("Loading wallet activity…")
                            .frame(maxWidth: .infinity, minHeight: 72)
                    }
                }
                if visibleResolution != nil {
                    NavigationLink {
                        CreatorWalletNotificationDestination(ownerID: ownerID)
                    } label: {
                        Label("Open Wallet", systemImage: "wallet.bifold").frame(minHeight: 44)
                    }
                    .buttonStyle(.bordered)
                }
            }
            .frame(maxWidth: CosignTheme.workspaceContentMaxWidth, alignment: .leading)
            .frame(maxWidth: .infinity)
            .padding(CosignTheme.mobileContentInset)
        }
        .navigationTitle("Wallet activity")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await loadRecord() }
        .task(id: activeScope) { await loadRecord() }
        .task { await watchOwner() }
    }

    private func activityDetails(_ record: CreatorWalletNoticeRecord) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(record.payout_state == nil ? "Campaign payment" : "Withdrawal")
                .font(.headline).accessibilityAddTraits(.isHeader)
            let amount = DealPaymentCurrencyPresentation.amount(record.amount_minor, currencyCode: record.currency_code)
            if let state = record.payout_state {
                Text("Current status: \(state.title)").font(.subheadline.weight(.semibold))
                Text(state == .paid ? "Net paid \(amount)" : "Quoted payout \(amount)")
                    .font(.subheadline.weight(.semibold))
            } else {
                Text(amount).font(.title2.weight(.semibold))
                Text("Credited to your Wallet").font(.subheadline).foregroundStyle(.secondary)
            }
            if let date = record.notificationDate {
                let time = date.formatted(date: .abbreviated, time: .shortened)
                Text(record.event_type == .creatorPayoutFailed ? "Payout issue reported \(time)" : "Notified \(time)")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if let dealID = record.deal_id, CosignBackend.marketplaceEnabled(.creatorDealBrief) {
                NavigationLink {
                    CreatorDealWorkspaceView(dealID: dealID)
                } label: {
                    Label("Open deal", systemImage: "arrow.up.right").frame(minHeight: 44)
                }
                .buttonStyle(.bordered)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cosignBrandCard(isDark: colorScheme == .dark, padding: 16, cornerRadius: 18)
        .accessibilityIdentifier("creator-wallet-notification-record")
    }

    @MainActor private func watchOwner() async {
        authChecked = true
        guard let client = try? CosignBackend.client else { return }
        observedOwnerID = client.auth.currentSession?.user.id
        for await (_, session) in client.auth.authStateChanges {
            guard !Task.isCancelled else { return }
            let currentOwnerID = session?.user.id
            if currentOwnerID != observedOwnerID {
                result = nil
                requestID = UUID()
            }
            observedOwnerID = currentOwnerID
        }
    }

    @MainActor private func loadRecord() async {
        guard !Task.isCancelled, let scope = activeScope else { return }
        let request = UUID()
        requestID = request
        result = nil
        let resolution: Resolution
        do {
            let record = try await InAppNotificationsService.walletNoticeRecord(
                notificationID: scope.notificationID, expectedEvent: scope.event, expectedOwnerID: scope.ownerID
            )
            resolution = record.map(Resolution.activity) ?? .unavailable
        } catch let error as PostgrestError where error.code == "42501" || error.code == "PGRST202" {
            resolution = .unavailable
        } catch {
            resolution = .failed
        }
        guard !Task.isCancelled, request == requestID, activeScope == scope else { return }
        result = (scope, resolution)
    }
}

private struct BrandCampaignPostNotificationDestination: View {
    let dealID: UUID
    let workspaceID: UUID
    let notificationID: UUID
    let ownerID: UUID

    private struct RequestScope: Equatable {
        let ownerID: UUID
        let dealID: UUID
        let workspaceID: UUID
        let notificationID: UUID
    }

    private enum Resolution {
        case post(BrandDealCreatorPostLink)
        case unavailable
        case failed
    }

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var colorScheme
    @State private var observedOwnerID: UUID?
    @State private var authChecked = false
    @State private var result: (scope: RequestScope, resolution: Resolution)?
    @State private var requestID = UUID()

    private var activeScope: RequestScope? {
        guard scenePhase == .active, observedOwnerID == ownerID,
              currentNotificationOwnerID() == ownerID else { return nil }
        return RequestScope(ownerID: ownerID, dealID: dealID, workspaceID: workspaceID, notificationID: notificationID)
    }

    private var visibleResolution: Resolution? {
        guard let result, result.scope == activeScope else { return nil }
        return result.resolution
    }

    var body: some View {
        if CosignBackend.isProduction && !DealDeliverablesView.isEnabled(for: .brand) {
            ContentUnavailableView("Linked post unavailable", systemImage: "link")
        } else {
            noticeContent
        }
    }

    private var noticeContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                switch visibleResolution {
                case .post(let post):
                    postDetails(post)
                case .unavailable:
                    ContentUnavailableView(
                        "Linked post unavailable", systemImage: "link",
                        description: Text("This notification no longer opens a verified campaign post.")
                    )
                case .failed:
                    ContentUnavailableView {
                        Label("Couldn’t load this post", systemImage: "exclamationmark.circle")
                    } actions: {
                        Button("Try again") { Task { await loadPost() } }
                            .frame(minHeight: 44)
                    }
                case nil:
                    if authChecked && observedOwnerID != ownerID {
                        ContentUnavailableView("Sign in to view this post", systemImage: "person.crop.circle")
                    } else {
                        ProgressView("Checking linked post…")
                            .frame(maxWidth: .infinity, minHeight: 120)
                    }
                }
            }
            .frame(maxWidth: CosignTheme.workspaceContentMaxWidth, alignment: .leading)
            .frame(maxWidth: .infinity)
            .padding(CosignTheme.mobileContentInset)
        }
        .navigationTitle("Linked post")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await loadPost() }
        .task(id: activeScope) { await loadPost() }
        .task {
            authChecked = true
            guard let client = try? CosignBackend.client else { return }
            observedOwnerID = client.auth.currentSession?.user.id
            for await (_, session) in client.auth.authStateChanges {
                guard !Task.isCancelled else { return }
                observedOwnerID = session?.user.id
            }
        }
    }

    private func postDetails(_ post: BrandDealCreatorPostLink) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Verified \(post.platformName) post", systemImage: "checkmark.seal")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
                .fixedSize(horizontal: false, vertical: true)
            if let published = post.publishedDate {
                Text("Published \(published.formatted(date: .abbreviated, time: .shortened))")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let linked = post.linkedDate {
                Text("Matched \(linked.formatted(date: .abbreviated, time: .shortened))")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(post.is_late ? "Late" : "On time")
                .font(.subheadline.weight(.semibold))
            if let rawURL = post.provider_content_url, let url = URL(string: rawURL) {
                Link(destination: url) {
                    Label("Open \(post.platformName) post", systemImage: "arrow.up.right")
                        .frame(minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                .tint(CosignTheme.purple)
            }
            NavigationLink {
                DealDeliverablesView(dealID: dealID, role: .brand, standalone: true)
            } label: {
                Text("Open deliverables").frame(minHeight: 44)
            }
            .buttonStyle(.bordered)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cosignBrandCard(isDark: colorScheme == .dark, padding: 16, cornerRadius: 18)
        .accessibilityIdentifier("brand-campaign-post-notification")
    }

    @MainActor private func loadPost() async {
        guard !Task.isCancelled else { return }
        let generation = UUID()
        requestID = generation
        result = nil
        guard let scope = activeScope else { return }
        let resolution: Resolution
        do {
            let post = try await BrandDealCreatorPostLinksService.notifiedPost(
                notificationID: scope.notificationID, dealID: scope.dealID, workspaceID: scope.workspaceID,
                expectedUserID: scope.ownerID
            )
            resolution = post.map(Resolution.post) ?? .unavailable
        } catch let error as PostgrestError where error.code == "42501" || error.code == "PGRST202" {
            resolution = .unavailable
        } catch {
            resolution = .failed
        }
        guard !Task.isCancelled, generation == requestID, activeScope == scope else { return }
        result = (scope, resolution)
    }
}

private struct BrandDeliverableNotificationDestination: View {
    let target: BrandDeliverableNoticeTarget
    let ownerID: UUID

    private enum Resolution { case checking, authorized, olderBackend, unavailable }

    @State private var resolution = Resolution.checking
    @State private var requestID = UUID()

    var body: some View {
        Group {
            if currentNotificationOwnerID() != ownerID {
                unavailable
            } else {
                switch resolution {
                case .checking:
                    ProgressView("Checking review access")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                case .authorized:
                    deliverables
                case .olderBackend:
                    NotificationBrandDealWorkspaceDestination(
                        dealID: target.dealID, workspaceID: target.workspaceID,
                        screenTitle: "Deliverables"
                    ) { _ in deliverables }
                case .unavailable:
                    unavailable
                }
            }
        }
        .navigationTitle("Deliverables")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: requestID) { await resolveAccess(request: requestID) }
        .task { await watchOwner() }
    }

    private var deliverables: some View {
        DealDeliverablesView(
            dealID: target.dealID, role: .brand, standalone: true,
            initialDeliverableID: target.deliverableID, expectedOwnerID: ownerID
        )
    }

    private var unavailable: some View {
        ContentUnavailableView {
            Label("Couldn’t open this deliverable", systemImage: "lock")
        } description: {
            Text("Cosign couldn’t confirm your review access for this campaign.")
        } actions: {
            Button("Try again") { requestID = UUID() }
        }
    }

    @MainActor private func resolveAccess(request: UUID) async {
        guard !Task.isCancelled, request == requestID, currentNotificationOwnerID() == ownerID else { return }
        resolution = .checking
        let result: Resolution
        do {
            let authorized = try await InAppNotificationsService.canOpenBrandDeliverableNotice(
                target: target, expectedOwnerID: ownerID
            )
            result = authorized ? .authorized : .unavailable
        } catch let error as PostgrestError where error.code == "PGRST202" && !CosignBackend.isProduction {
            result = .olderBackend
        } catch {
            result = .unavailable
        }
        guard !Task.isCancelled, request == requestID, currentNotificationOwnerID() == ownerID else { return }
        resolution = result
    }

    @MainActor private func watchOwner() async {
        guard let client = try? CosignBackend.client else { return }
        for await (_, session) in client.auth.authStateChanges {
            guard !Task.isCancelled else { return }
            if session?.user.id != ownerID {
                resolution = .unavailable
                return
            }
        }
    }
}

private struct NotificationBrandDealWorkspaceDestination<Destination: View>: View {
    let dealID: UUID
    let workspaceID: UUID
    let screenTitle: String
    private let destination: (BrandContractCard) -> Destination

    init(
        dealID: UUID,
        workspaceID: UUID,
        screenTitle: String,
        @ViewBuilder destination: @escaping (BrandContractCard) -> Destination
    ) {
        self.dealID = dealID
        self.workspaceID = workspaceID
        self.screenTitle = screenTitle
        self.destination = destination
    }

    @State private var authorizedCard: BrandContractCard?
    @State private var resolving = true
    @State private var requestGeneration = 0

    private var contextKey: String {
        "\(dealID.uuidString)-\(workspaceID.uuidString)"
    }

    var body: some View {
        Group {
            if let authorizedCard {
                destination(authorizedCard)
            } else if resolving {
                VStack(spacing: 12) {
                    ProgressView().tint(CosignTheme.purple)
                    Text("Checking workspace access")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(CosignTheme.muted)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ContentUnavailableView {
                    Label("Couldn’t open this deal", systemImage: "lock")
                } description: {
                    Text("Cosign couldn’t confirm access to this deal. Check that you’re signed in to the right Brand workspace, then try again.")
                } actions: {
                    Button("Try again") { Task { await resolveAccess() } }
                }
            }
        }
        .navigationTitle(screenTitle)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: contextKey) { await resolveAccess() }
        .task { await watchAuthChanges() }
        .onDisappear { requestGeneration += 1 }
    }

    @MainActor private func resolveAccess() async {
        requestGeneration += 1
        let request = requestGeneration
        authorizedCard = nil
        resolving = true

        guard let authClient = try? CosignBackend.client,
              let ownerID = authClient.auth.currentSession?.user.id else {
            resolving = false
            return
        }

        do {
            let card = try await BrandContractsService.get(
                workspaceID: workspaceID, dealID: dealID,
                expectedActorID: ownerID
            )
            guard request == requestGeneration, !Task.isCancelled,
                  let currentOwnerID = authClient.auth.currentSession?.user.id,
                  currentOwnerID == ownerID else { return }
            authorizedCard = card?.deal_id == dealID ? card : nil
            resolving = false
        } catch {
            guard request == requestGeneration, !Task.isCancelled else { return }
            authorizedCard = nil
            resolving = false
        }
    }

    @MainActor private func watchAuthChanges() async {
        guard let client = try? CosignBackend.client else { return }
        for await (event, _) in client.auth.authStateChanges {
            guard !Task.isCancelled, event != .initialSession else { continue }
            await resolveAccess()
        }
    }
}

/// Resolves the same party-approved deal context used by each role's workspace
/// before handing notification deep links to the shared conversation screen.
private struct NotificationDealConversationDestination: View {
    let dealID: UUID
    let role: DealDeliverableActorRole
    var workspaceID: UUID? = nil
    var archivedCreatorCampaignID: UUID? = nil
    var noticeScope: DealConversationNoticeScope? = nil

    @State private var counterpartyName: String?
    @State private var campaignTitle: String?
    @State private var requestGeneration = 0
    @State private var checkingArchive = true
    @State private var verifiedArchive: (dealID: UUID, campaignID: UUID, ownerID: UUID)?

    private var fallbackCounterpartyName: String {
        role == .creator ? "Brand" : "Creator"
    }

    private var mayOpenConversation: Bool {
        guard let campaignID = archivedCreatorCampaignID else { return true }
        guard let archive = verifiedArchive,
              let client = try? CosignBackend.client else { return false }
        return role == .creator && archive.dealID == dealID && archive.campaignID == campaignID &&
            archive.ownerID == client.auth.currentSession?.user.id
    }

    var body: some View {
        Group {
            if mayOpenConversation {
                DealConversationView(
                    dealID: dealID,
                    counterpartyName: counterpartyName ?? fallbackCounterpartyName,
                    campaignTitle: campaignTitle ?? "Campaign",
                    deliverablesRole: role,
                    contractWorkspaceID: workspaceID,
                    forceReadOnly: archivedCreatorCampaignID != nil,
                    noticeScope: noticeScope
                )
            } else if checkingArchive {
                ProgressView("Checking conversation access…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ContentUnavailableView {
                    Label("Couldn’t open this conversation", systemImage: "lock")
                } description: {
                    Text("Cosign couldn’t confirm access to the archived deal.")
                } actions: {
                    Button("Try again") { Task { await loadHeaderContext() } }
                }
            }
        }
        .task(id: "\(dealID.uuidString)-\(role.rawValue)-\(workspaceID?.uuidString ?? "")-\(archivedCreatorCampaignID?.uuidString ?? "")") {
            await loadHeaderContext()
        }
        .task { await watchAuthChanges() }
        .onDisappear { requestGeneration += 1 }
    }

    @MainActor private func loadHeaderContext() async {
        requestGeneration += 1
        let request = requestGeneration
        counterpartyName = nil
        campaignTitle = nil
        verifiedArchive = nil
        checkingArchive = true
        defer {
            if request == requestGeneration { checkingArchive = false }
        }

        guard let authClient = try? CosignBackend.client,
              let ownerID = authClient.auth.currentSession?.user.id else { return }
        if let noticeScope {
            guard noticeScope.ownerID == ownerID else { return }
            // A messaging-only Brand seat has no obligation or agreement access.
            guard role != .brand else { return }
        }

        let context: (counterparty: String, campaign: String?)?
        do {
            switch role {
            case .creator:
                guard let workspace = try await CreatorDealWorkspaceService.load(
                    dealID: dealID, expectedOwnerID: ownerID
                ), workspace.deal_id == dealID else { return }
                if let archiveCampaignID = archivedCreatorCampaignID {
                    guard workspace.campaign_id == archiveCampaignID,
                          workspace.deal_stage == .readOnlyArchive else { return }
                }
                context = (workspace.brand_display_name, workspace.title)
            case .brand:
                guard let workspaceID,
                      let card = try await BrandContractsService.get(
                        workspaceID: workspaceID,
                        dealID: dealID,
                        expectedActorID: ownerID
                      ), card.deal_id == dealID else { return }
                context = (card.creator_display_name, card.campaign_title)
            }
        } catch {
            return
        }

        guard let context, request == requestGeneration, !Task.isCancelled,
              let currentOwnerID = authClient.auth.currentSession?.user.id,
              currentOwnerID == ownerID else { return }
        let name = context.counterparty.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = context.campaign?.trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty { counterpartyName = name }
        if let title, !title.isEmpty { campaignTitle = title }
        if role == .creator, let campaignID = archivedCreatorCampaignID {
            verifiedArchive = (dealID, campaignID, ownerID)
        }
    }

    @MainActor private func watchAuthChanges() async {
        guard let client = try? CosignBackend.client else { return }
        for await (event, _) in client.auth.authStateChanges {
            guard !Task.isCancelled, event != .initialSession else { continue }
            counterpartyName = nil
            campaignTitle = nil
            await loadHeaderContext()
        }
    }
}
