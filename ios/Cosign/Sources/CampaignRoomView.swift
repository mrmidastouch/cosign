import SwiftUI
import Supabase

private struct CampaignRoomBriefSection: Identifiable {
    let title: String
    let value: String

    var id: String { title }
}

private struct CampaignRoomIdentity: Equatable {
    let campaignID: UUID
    let workspaceID: UUID?
    let dealID: UUID?
}

private struct CampaignRoomRealtimeMarker: Equatable {
    let ownerID: UUID
    let room: CampaignRoomIdentity
    let channel: CampaignRoomChannel
}

private struct CampaignRoomDraftSession {
    let userID: UUID
    let identity: CampaignRoomIdentity
    let channel: CampaignRoomChannel
    let scope: String

    func matches(_ other: CampaignRoomDraftSession) -> Bool {
        userID == other.userID && identity == other.identity &&
            channel.rawValue == other.channel.rawValue && scope == other.scope
    }
}

private enum CampaignRoomRefreshPolicy {
    private static let retryableNetworkCodes: Set<Int> = [
        URLError.Code.notConnectedToInternet.rawValue,
        URLError.Code.timedOut.rawValue,
        URLError.Code.networkConnectionLost.rawValue,
        URLError.Code.cannotConnectToHost.rawValue,
        URLError.Code.cannotFindHost.rawValue,
        URLError.Code.dnsLookupFailed.rawValue
    ]

    static func canKeepLoadedContent(
        hasLoadedContent: Bool,
        sameRoom: Bool,
        sameUser: Bool,
        error: Error
    ) -> Bool {
        guard hasLoadedContent, sameRoom, sameUser else { return false }
        return retryableNetworkCodes.contains(networkCode(for: error) ?? 0)
    }

    static func isConfirmedAccessDenial(_ code: String?) -> Bool {
        guard let code else { return false }
        return ["42501", "28000"].contains(code)
    }

    private static func networkCode(for error: Error, depth: Int = 0) -> Int? {
        guard depth < 3 else { return nil }
        let bridged = error as NSError
        if bridged.domain == NSURLErrorDomain { return bridged.code }
        guard let underlying = bridged.userInfo[NSUnderlyingErrorKey] as? Error else {
            return nil
        }
        return networkCode(for: underlying, depth: depth + 1)
    }
}

private enum CampaignRoomTab: String, CaseIterable {
    case brief = "Brief"
    case announcement = "Announcements"
    case main = "Group chat"

    init(channel: CampaignRoomChannel?) {
        switch channel {
        case .main: self = .main
        case .announcement: self = .announcement
        case nil: self = .brief
        }
    }

    var channel: CampaignRoomChannel? {
        switch self {
        case .brief: nil
        case .announcement: .announcement
        case .main: .main
        }
    }
}

private struct CampaignRoomSendMark: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX + rect.width * 0.16,
                              y: rect.minY + rect.height * 0.5))
        path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.84,
                                 y: rect.minY + rect.height * 0.5))
        path.move(to: CGPoint(x: rect.minX + rect.width * 0.54,
                              y: rect.minY + rect.height * 0.2))
        path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.84,
                                 y: rect.minY + rect.height * 0.5))
        path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.54,
                                 y: rect.minY + rect.height * 0.8))
        return path
    }
}

// Brand and accepted Creators share campaign rooms; private deal threads stay separate.
struct CampaignRoomView: View {
    private struct NotificationEntry {
        let notice: CampaignRoomMessageNoticeTarget
        let ownerID: UUID
        let allowsLegacyFallback: Bool
    }

    let campaignID: UUID
    let workspaceID: UUID?
    let dealID: UUID?
    private let initialChannel: CampaignRoomChannel?
    private let notificationEntry: NotificationEntry?

    init(
        campaignID: UUID,
        workspaceID: UUID?,
        dealID: UUID?,
        initialChannel: CampaignRoomChannel? = nil
    ) {
        self.init(campaignID: campaignID, workspaceID: workspaceID, dealID: dealID,
                  initialChannel: initialChannel, notificationEntry: nil)
    }

    init(notice: CampaignRoomMessageNoticeTarget, ownerID: UUID, allowsLegacyNoticeFallback: Bool) {
        self.init(campaignID: notice.campaignID, workspaceID: notice.workspaceID, dealID: notice.dealID,
                  initialChannel: CampaignRoomChannel(rawValue: notice.channel),
                  notificationEntry: NotificationEntry(notice: notice, ownerID: ownerID,
                                                       allowsLegacyFallback: allowsLegacyNoticeFallback))
    }

    private init(
        campaignID: UUID,
        workspaceID: UUID?,
        dealID: UUID?,
        initialChannel: CampaignRoomChannel?,
        notificationEntry: NotificationEntry?
    ) {
        self.campaignID = campaignID
        self.workspaceID = workspaceID
        self.dealID = dealID
        self.initialChannel = initialChannel
        self.notificationEntry = notificationEntry
        _tab = State(initialValue: CampaignRoomTab(channel: initialChannel))
    }

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.scenePhase) private var scenePhase
    @State private var context: CampaignRoomContext?
    @State private var tab: CampaignRoomTab
    @State private var messages: [DealMessage] = []
    @State private var loadedChannel: CampaignRoomChannel?
    @State private var channelFailed = false
    @State private var cursor: CampaignRoomCursor?
    @State private var loading = true
    @State private var failed = false
    @State private var refreshNotice: String?
    @State private var loadingMore = false
    @State private var sending = false
    @State private var draft = ""
    @State private var draftSession: CampaignRoomDraftSession?
    @State private var draftSaveTask: Task<Void, Never>?
    @State private var pending: CampaignRoomAttempt?
    @State private var messageReport: ContentSafetyReportTarget?
    @State private var confirmedEcho: CampaignRoomAttempt?
    @State private var notice: String?
    @State private var userID: UUID?
    @State private var recoveryBlocked = false
    @State private var serverReadOnly = false
    @State private var channelAccessRevoked = false
    @State private var creatorReadOnly = false
    @State private var loadedUserID: UUID?
    @State private var loadGeneration = 0
    @State private var channelGeneration = 0
    @State private var sendGeneration = 0
    @State private var attemptConfirmed = false
    @State private var attemptRejected = false
    @State private var moreFailed = false
    @State private var loadedRoomIdentity: CampaignRoomIdentity?
    @State private var realtimeConnectionGeneration = 0
    @State private var realtimeRefreshPending = false
    @State private var realtimeRefreshInFlight = false
    @State private var realtimeDebounceTask: Task<Void, Never>?
    @State private var realtimeJoinedMarker: CampaignRoomRealtimeMarker?
    @State private var completedChannelReadGeneration: Int?

    private var realtimeTaskKey: String {
        let workspace = workspaceID?.uuidString.lowercased() ?? "creator"
        let deal = dealID?.uuidString.lowercased() ?? "no-deal"
        let channel = tab.channel?.rawValue ?? "brief"
        return "\(campaignID.uuidString.lowercased())-\(workspace)-\(deal)-\(channel)-\(scenePhase == .active ? "active" : "inactive")-\(realtimeConnectionGeneration)"
    }

    private var dark: Bool { colorScheme == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var accent: Color {
        dark ? CosignTheme.darkAppearanceAccent : CosignTheme.appearanceAccent
    }
    private var surface: Color { dark ? CosignTheme.darkSurface : CosignTheme.softSurface }
    private var canAnnounce: Bool { workspaceID != nil }
    private var draftExceedsLimit: Bool {
        draft.unicodeScalars.count > 4000
    }
    private var roomIdentity: CampaignRoomIdentity {
        CampaignRoomIdentity(campaignID: campaignID, workspaceID: workspaceID,
                             dealID: dealID)
    }
#if DEBUG
    private var isRealtimeAcceptanceOptIn: Bool {
        ProcessInfo.processInfo.arguments.contains(
            "-cosign.disableDealMessageFallbackForUITests"
        )
    }
#endif
    private func realtimeMarkerIdentifier(for item: CampaignRoomTab) -> String {
#if DEBUG
        guard isRealtimeAcceptanceOptIn, let channel = item.channel,
           tab == item,
           let marker = realtimeJoinedMarker,
           marker.ownerID == loadedUserID,
           marker.room == roomIdentity,
           marker.channel == channel else { return "" }
        return "campaign-room-realtime-\(channel.rawValue)"
#else
        return ""
#endif
    }
    private var readOnly: Bool {
        serverReadOnly || channelAccessRevoked || creatorReadOnly || context?.archived == true
    }
    private var visibleLocalEcho: CampaignRoomAttempt? {
        guard let channel = tab.channel else { return nil }
        if let pending, pending.campaignID == campaignID, pending.channel == channel {
            return pending
        }
        guard let confirmedEcho, confirmedEcho.campaignID == campaignID,
              confirmedEcho.channel == channel else { return nil }
        return confirmedEcho
    }
    private var roomContext: String {
        workspaceID == nil ? "Creator deal" : "Brand workspace"
    }
    private var campaignTitle: String {
        guard let title = context?.title?.trimmingCharacters(in: .whitespacesAndNewlines),
              !title.isEmpty else { return "Campaign room" }
        return title
    }
    private var dueDate: String? {
        guard let due = context?.dueAt?.trimmingCharacters(in: .whitespacesAndNewlines),
              !due.isEmpty else { return nil }
        return due
    }
    private var briefSections: [CampaignRoomBriefSection] {
        guard let context else { return [] }
        let sections: [(String, String?)] = [
            ("Brief", context.brief),
            ("Requirements", context.requirements),
            ("Deliverables", context.deliverablesSummary),
            ("Rights", context.rightsSummary),
            ("Account requirements", context.accountRequirements)
        ]
        return sections.compactMap { section in
            guard let value = section.1?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !value.isEmpty else { return nil }
            return CampaignRoomBriefSection(title: section.0, value: value)
        }
    }
    private var showsComposer: Bool {
        guard !loading, !failed else { return false }
        let canComposeHere = tab.channel == .main || canAnnounce
        return (tab.channel != nil && tab.channel == loadedChannel &&
                !readOnly && canComposeHere) ||
            pending != nil || recoveryBlocked ||
            (notice != nil && tab.channel != nil && !readOnly && canComposeHere)
    }

    private var releaseRoomReady: Bool {
        if workspaceID != nil { return CosignBackend.dealCommunicationEnabled(.brandRoom) }
        return dealID != nil && CosignBackend.dealCommunicationEnabled(.creatorRoom)
    }

    var body: some View {
        if CosignBackend.isProduction && !releaseRoomReady {
            ContentUnavailableView("Campaign room unavailable", systemImage: "person.2")
        } else {
            roomContent
        }
    }

    private var roomContent: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                Text(campaignTitle)
                    .font(.title3.weight(.semibold)).foregroundStyle(ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                roomContextLine
                roomNavigation
            }
            .frame(maxWidth: CosignTheme.workspaceContentMaxWidth, alignment: .leading)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, CosignTheme.mobileContentInset).padding(.vertical, 14)
            .background(surface)
            Divider()
            ScrollViewReader { scrollProxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        if loading {
                            loadingState("Loading campaign room")
                        } else if failed {
                            errorState(
                                "Couldn’t load this campaign room.",
                                retryHint: "Reloads the campaign room and its brief."
                            ) {
                                Task { await refreshRoom() }
                            }
                        } else {
                            if let refreshNotice {
                                Label(refreshNotice, systemImage: "arrow.clockwise.circle")
                                    .font(.footnote)
                                    .foregroundStyle(muted)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(12)
                                    .background(
                                        CosignTheme.selectionSurface(isDark: dark),
                                        in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    )
                                    .accessibilityAddTraits(.updatesFrequently)
                            }
                            if tab == .brief {
                                briefContent
                            } else {
                                channelContent
                            }
                        }
                    }
                    .frame(maxWidth: CosignTheme.workspaceContentMaxWidth)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, CosignTheme.mobileContentInset).padding(.vertical, 24)
                }
                .defaultScrollAnchor(.bottom)
                .refreshable { await refreshRoom() }
                .scrollIndicators(.hidden)
                .background(dark ? CosignTheme.darkCanvas : CosignTheme.canvas)
                .onChange(of: visibleLocalEcho?.messageID) { _, messageID in
                    guard let messageID else { return }
                    Task { @MainActor in
                        // Wait for the local echo to enter the layout before
                        // resolving its stable target in this channel.
                        await Task.yield()
                        withAnimation(.easeOut(duration: 0.18)) {
                            scrollProxy.scrollTo(messageID, anchor: .bottom)
                        }
                    }
                }
            }
            if showsComposer {
                Divider()
                composer
            }
        }
        .navigationTitle("Campaign room")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            let route = ProductAnalyticsNestedRoutePolicy.campaignRoom(
                isBrand: workspaceID != nil
            )
            guard let analyticsOwnerID = ProductAnalyticsService.currentAuthenticatedActorID,
                  notificationEntry.map({ $0.ownerID == analyticsOwnerID }) ?? true else { return }
            Task { await ProductAnalyticsService.recordPageView(route, expectedActorID: analyticsOwnerID) }
        }
        .task(id: realtimeTaskKey) {
            guard scenePhase == .active else { return }
            if notificationEntry != nil || context == nil || loadedRoomIdentity != roomIdentity || loadedUserID != userID {
                await load()
            }
            if notificationEntry != nil && failed { return }
            await refreshWhileActive()
        }
        .task(id: tab) {
            guard !loading, let channel = tab.channel else { return }
            await loadChannel(channel)
        }
        .task { await watchAuthChanges() }
        .sheet(item: $messageReport) { target in
            ContentSafetyReportSheet(target: target)
        }
        .onChange(of: roomIdentity) { _, _ in
            messageReport = nil
        }
        .onChange(of: tab) { oldTab, newTab in
            guard oldTab != newTab else { return }
            messageReport = nil
            flushCurrentDraft()
            draftSession = nil
            draft = ""
            realtimeDebounceTask?.cancel()
            realtimeDebounceTask = nil
            realtimeRefreshPending = false
            realtimeRefreshInFlight = false
            realtimeJoinedMarker = nil
        }
        .onChange(of: draft) { _, _ in
            scheduleDraftSave()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active {
                messageReport = nil
                flushCurrentDraft()
            }
        }
        .onChange(of: loading) { _, isLoading in
            guard !isLoading else { return }
            Task { @MainActor in await flushPendingRealtimeRefresh() }
        }
        .onChange(of: loadingMore) { _, isLoadingMore in
            guard !isLoadingMore else { return }
            Task { @MainActor in await flushPendingRealtimeRefresh() }
        }
        .onChange(of: sending) { _, isSending in
            guard !isSending else { return }
            Task { @MainActor in await flushPendingRealtimeRefresh() }
        }
        .onDisappear {
            messageReport = nil
            flushCurrentDraft()
            realtimeDebounceTask?.cancel()
            realtimeDebounceTask = nil
            realtimeRefreshPending = false
            realtimeRefreshInFlight = false
            realtimeJoinedMarker = nil
        }
    }

    private var roomContextLine: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 7) {
                Label("Shared campaign room", systemImage: "person.2.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(accent)
                Text("·").foregroundStyle(muted).accessibilityHidden(true)
                Text(roomContext)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(muted)
                Spacer(minLength: 4)
                if readOnly && !loading && !failed {
                    readOnlyBadge
                }
            }
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 7) {
                    Label("Shared campaign room", systemImage: "person.2.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(accent)
                    Text("·").foregroundStyle(muted).accessibilityHidden(true)
                    Text(roomContext)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(muted)
                }
                if readOnly && !loading && !failed {
                    readOnlyBadge
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Shared campaign room, \(roomContext)" +
            (readOnly && !loading && !failed ? ", read only" : ""))
    }

    private var readOnlyBadge: some View {
        Text("Read only")
            .font(.caption2.weight(.semibold))
            .foregroundStyle(muted)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(CosignTheme.selectionSurface(isDark: dark), in: Capsule())
            .accessibilityHidden(true)
    }

    private var roomNavigation: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize || dynamicTypeSize >= .xxLarge {
                VStack(spacing: 6) {
                    ForEach(CampaignRoomTab.allCases, id: \.self) { item in
                        roomTab(item, stacked: true)
                    }
                }
            } else {
                HStack(spacing: 4) {
                    ForEach(CampaignRoomTab.allCases, id: \.self) { item in
                        roomTab(item, stacked: false)
                    }
                }
            }
        }
        .padding(3)
        .background {
            let shape = RoundedRectangle(cornerRadius: 19, style: .continuous)
            if dark {
                shape.fill(.ultraThinMaterial)
                    .overlay { shape.fill(CosignTheme.darkSurface.opacity(0.5)) }
            } else {
                shape.fill(CosignTheme.contentGlassWash)
            }
        }
        .overlay {
            let shape = RoundedRectangle(cornerRadius: 19, style: .continuous)
            if dark {
                shape.strokeBorder(CosignTheme.darkSoftBorder, lineWidth: 1)
            } else {
                shape.strokeBorder(CosignTheme.contentGlassBorder, lineWidth: 1)
            }
        }
    }

    private func roomTab(_ item: CampaignRoomTab, stacked: Bool) -> some View {
        let selected = tab == item
        return Button {
            guard tab != item else { return }
            realtimeJoinedMarker = nil
            withAnimation(.easeInOut(duration: 0.16)) { tab = item }
        } label: {
            Group {
                if stacked {
                    HStack(spacing: 12) {
                        Text(item.rawValue)
                            .font(.body.weight(selected ? .semibold : .medium))
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                    .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                } else {
                    Text(item.rawValue)
                        .font(.caption.weight(selected ? .semibold : .medium))
                        .lineLimit(1)
                        .minimumScaleFactor(0.9)
                        .frame(maxWidth: .infinity, minHeight: 46)
                }
            }
            .foregroundStyle(selected ? accent : ink)
            .padding(.horizontal, stacked ? 12 : 4)
            .background {
                if selected {
                    RoundedRectangle(cornerRadius: 15, style: .continuous)
                        .fill(accent.opacity(dark ? 0.2 : 0.14))
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.rawValue)
        .accessibilityIdentifier(realtimeMarkerIdentifier(for: item))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder private var briefContent: some View {
        if briefSections.isEmpty && dueDate == nil {
            VStack(alignment: .leading, spacing: 12) {
                emptyState(
                    title: "No brief details",
                    detail: "The brand hasn’t added campaign details yet."
                )
                deliverablesAction
            }
        } else {
            VStack(alignment: .leading, spacing: 0) {
                if let dueDate {
                    HStack(spacing: 10) {
                        Text("Due")
                            .font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                        Spacer(minLength: 12)
                        Text(dueDate)
                            .font(.subheadline).foregroundStyle(muted)
                            .multilineTextAlignment(.trailing)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.vertical, 16)
                }
                ForEach(briefSections) { section in
                    if section.id != briefSections.first?.id || dueDate != nil {
                        Divider().overlay(dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder)
                    }
                    briefSection(section)
                }
            }
            .padding(.horizontal, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            deliverablesAction
        }
    }

    @ViewBuilder private var deliverablesAction: some View {
        if !CosignBackend.isProduction, workspaceID == nil, let dealID,
           DealDeliverablesView.isEnabled(for: .creator) {
            NavigationLink {
                DealDeliverablesView(dealID: dealID, role: .creator, standalone: true)
            } label: {
                Text("View deliverables")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(accent)
                    .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens deliverables for this deal.")
        }
    }

    private func briefSection(_ section: CampaignRoomBriefSection) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(section.title).font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                .accessibilityAddTraits(.isHeader)
            Text(section.value).font(.body).foregroundStyle(muted)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 14)
    }

    private var channelContent: some View {
        VStack(spacing: 15) {
            if tab == .announcement && !canAnnounce {
                Text("Announcements are posted by the brand.")
                    .font(.footnote).foregroundStyle(muted)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if cursor != nil {
                VStack(alignment: .leading, spacing: 4) {
                    if moreFailed {
                        Text("Earlier messages couldn’t load.")
                            .font(.caption)
                            .foregroundStyle(muted)
                            .accessibilityAddTraits(.updatesFrequently)
                    }
                    Button {
                        Task { await loadMore() }
                    } label: {
                        HStack(spacing: 8) {
                            if loadingMore {
                                ProgressView().tint(accent)
                                    .accessibilityHidden(true)
                            }
                            Text(loadingMore ? "Loading older messages" :
                                 moreFailed ? "Retry older messages" : "Load older messages")
                                .font(.footnote.weight(.semibold))
                            Spacer(minLength: 0)
                        }
                        .foregroundStyle(accent)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .disabled(loadingMore)
                    .accessibilityLabel(loadingMore ? "Loading older messages" :
                                         moreFailed ? "Retry older messages" : "Load older messages")
                    .accessibilityHint(loadingMore ? "" : "Loads earlier messages in this channel.")
                }
            }
            if readOnly, let notice {
                Text(notice)
                    .font(.footnote).foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(CosignTheme.selectionSurface(isDark: dark),
                                in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .accessibilityAddTraits(.updatesFrequently)
            }
            if channelFailed {
                VStack(spacing: 12) {
                    errorState(
                        tab == .announcement ? "Couldn’t load announcements." : "Couldn’t load messages.",
                        retryHint: "Reloads the selected channel."
                    ) {
                    if let channel = tab.channel {
                        Task {
                            if channelAccessRevoked {
                                await load()
                            } else {
                                await loadChannel(channel)
                            }
                        }
                        }
                    }
                    if let attempt = visibleLocalEcho { localEchoBubble(attempt) }
                }
            } else if loadedChannel != tab.channel {
                VStack(spacing: 12) {
                    loadingState(tab == .announcement ? "Loading announcements" : "Loading messages")
                    if let attempt = visibleLocalEcho { localEchoBubble(attempt) }
                }
            } else if messages.isEmpty && visibleLocalEcho == nil {
                emptyState(
                    title: tab == .announcement ? "No announcements" : "No messages yet",
                    detail: tab == .announcement
                        ? "Brand updates for this campaign will appear here."
                        : "Group chat is shared with campaign participants."
                )
            } else {
                ForEach(Array(messages.reversed())) { message in
                    messageBubble(message)
                        .modifier(MessageSafetyReportAction(
                            available: !message.sent_by_me && canReportMessages,
                            open: { openMessageReport(message) }
                        ))
                }
                if let attempt = visibleLocalEcho { localEchoBubble(attempt) }
            }
        }
    }

    private func loadingState(_ title: String) -> some View {
        HStack(spacing: 12) {
            ProgressView().tint(accent).accessibilityHidden(true)
            Text(title)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(muted)
                .accessibilityAddTraits(.updatesFrequently)
        }
        .frame(maxWidth: .infinity, minHeight: 72, alignment: .leading)
        .padding(.horizontal, 16)
        .background(CosignTheme.selectionSurface(isDark: dark),
                    in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
    }

    private func errorState(
        _ title: String,
        retryHint: String,
        retry: @escaping () -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Button("Retry", action: retry)
                .font(.subheadline.weight(.semibold))
                .buttonStyle(.borderedProminent)
                .tint(accent)
                .frame(minWidth: 88, minHeight: 44)
                .accessibilityHint(retryHint)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(CosignTheme.selectionSurface(isDark: dark),
                    in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .contain)
    }

    private func emptyState(title: String, detail: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(ink)
            if let detail {
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 72, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(CosignTheme.selectionSurface(isDark: dark),
                    in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private var canReportMessages: Bool {
        scenePhase == .active && context != nil && loadedRoomIdentity == roomIdentity
            && !channelAccessRevoked && loadedChannel != nil && loadedChannel == tab.channel
            && userID != nil && userID == loadedUserID
    }

    @MainActor private func openMessageReport(_ message: DealMessage) {
        guard canReportMessages, !message.sent_by_me, let userID,
              ContentSafetyReportService.currentOwnerID == userID,
              messages.contains(where: { $0.message_id == message.message_id && !$0.sent_by_me }) else { return }
        messageReport = ContentSafetyReportTarget(
            kind: .campaignMessage, ownerID: userID, contextID: campaignID, messageID: message.message_id
        )
    }

    private func messageBubble(_ message: DealMessage) -> some View {
        HStack {
            if message.sent_by_me { Spacer(minLength: 45) }
            VStack(alignment: .leading, spacing: 5) {
                Text(message.sent_by_me ? "You" :
                     message.sender_role == .brand ? "Brand" : "Creator")
                    .font(.caption2).foregroundStyle(muted)
                Text(DealMessageLinkPolicy.attributedText(in: message.body))
                    .font(.subheadline)
                    .foregroundStyle(message.sent_by_me ? Color.white : ink)
                    .tint(message.sent_by_me ? Color.white : accent)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14).padding(.vertical, 11)
                    .background(message.sent_by_me ? CosignTheme.purple :
                        (dark ? CosignTheme.darkSoftSurface : CosignTheme.softSurface),
                        in: RoundedRectangle(cornerRadius: 17))
                    .textSelection(.enabled)
                    .overlay {
                        if !message.sent_by_me {
                            RoundedRectangle(cornerRadius: 17).strokeBorder(
                                dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder,
                                lineWidth: 1
                            )
                        }
                    }
                Text(DealMessagesService.dateLabel(message.sent_at))
                    .font(.caption2).foregroundStyle(muted)
            }
            .frame(maxWidth: 420, alignment: .leading)
            if !message.sent_by_me { Spacer(minLength: 45) }
        }
        .accessibilityElement(children: .combine)
    }

    private func localEchoBubble(_ attempt: CampaignRoomAttempt) -> some View {
        HStack {
            Spacer(minLength: 45)
            VStack(alignment: .leading, spacing: 5) {
                Text("You")
                    .font(.caption2).foregroundStyle(muted)
                Text(DealMessageLinkPolicy.attributedText(in: attempt.body))
                    .font(.subheadline)
                    .foregroundStyle(Color.white)
                    .tint(.white)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14).padding(.vertical, 11)
                    .background(CosignTheme.purple,
                                in: RoundedRectangle(cornerRadius: 17, style: .continuous))
                    .textSelection(.enabled)
                Text(localEchoStatus(for: attempt))
                    .font(.caption2).foregroundStyle(muted)
                    .accessibilityAddTraits(.updatesFrequently)
            }
            .frame(maxWidth: 420, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
        .id(attempt.messageID)
    }

    private func localEchoStatus(for attempt: CampaignRoomAttempt) -> String {
        if pending?.messageID == attempt.messageID {
            if attemptRejected { return "Couldn’t send" }
            if attemptConfirmed { return "Sent" }
            return sending ? "Sending…" : "Not confirmed"
        }
        return "Sent"
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 9) {
            if let notice, pending == nil, !recoveryBlocked {
                Text(notice).font(.footnote).foregroundStyle(accent)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(11)
                    .background(CosignTheme.selectionSurface(isDark: dark),
                                in: RoundedRectangle(cornerRadius: 13))
                    .accessibilityAddTraits(.updatesFrequently)
            }
            if channelAccessRevoked {
                Text("Room access changed. Reload before sending or retrying.")
                    .font(.footnote).foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Reload") { Task { await load() } }
                    .buttonStyle(.bordered)
                    .frame(minWidth: 88, minHeight: 44)
                    .contentShape(Rectangle())
                    .accessibilityHint("Reloads the room and checks current access.")
            } else if recoveryBlocked {
                Text("A saved send couldn't be restored.")
                    .font(.footnote).foregroundStyle(muted)
                Button("Reload") { Task { await load() } }
                    .buttonStyle(.bordered)
                    .frame(minWidth: 88, minHeight: 44)
                    .contentShape(Rectangle())
                    .accessibilityHint("Reloads the saved send status.")
            } else if let pending {
                if attemptConfirmed {
                    Text("Message sent. Clear its saved confirmation before sending another.")
                        .font(.footnote).foregroundStyle(muted)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button("Clear saved confirmation") {
                        clearPendingAttempt(clearDraft: true)
                    }
                    .disabled(sending)
                    .buttonStyle(.bordered)
                    .tint(CosignTheme.purple)
                    .frame(maxWidth: .infinity, minHeight: 46)
                } else if attemptRejected {
                    Text("This saved message can’t be retried. Clear it to write another.")
                        .font(.footnote).foregroundStyle(muted)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button("Clear saved retry") { clearPendingAttempt() }
                        .disabled(sending)
                        .buttonStyle(.bordered)
                        .tint(CosignTheme.purple)
                        .frame(maxWidth: .infinity, minHeight: 46)
                } else {
                    Text(notice ?? (pending.channel == .announcement ?
                         "This announcement may have been sent." :
                         "This message may have been sent."))
                        .font(.footnote).foregroundStyle(muted)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(11)
                        .background(dark ? CosignTheme.darkSoftSurface : CosignTheme.softSurface,
                                    in: RoundedRectangle(cornerRadius: 13))
                    Button(sending ? "Retrying…" : "Retry same message") {
                        Task { await send(retry: true) }
                    }
                    .disabled(sending)
                    .buttonStyle(.borderedProminent)
                    .tint(CosignTheme.purple)
                    .frame(maxWidth: .infinity, minHeight: 46)
                }
            } else if tab == .announcement && !canAnnounce {
                Text("Announcements are posted by the brand.")
                    .font(.footnote).foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityAddTraits(.isStaticText)
            } else if let channel = tab.channel, loadedChannel == channel {
                messageComposerControls(channel)
            }
        }
        .frame(maxWidth: CosignTheme.workspaceContentMaxWidth)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, CosignTheme.mobileContentInset)
        .padding(.top, 10).padding(.bottom, 12)
        .background(surface)
    }

    @ViewBuilder private func messageComposerControls(_ channel: CampaignRoomChannel) -> some View {
        let announcement = channel == .announcement
        let input = TextField(announcement ? "Write an announcement" : "Write a message",
                             text: $draft, axis: .vertical)
            .lineLimit(1...4)
            .submitLabel(.send)
            .onSubmit { Task { await send(retry: false) } }
            .font(.body)
            .foregroundStyle(ink)
            .tint(accent)
            .padding(.horizontal, 14).padding(.vertical, 11)
            .background(CosignTheme.selectionSurface(isDark: dark),
                        in: RoundedRectangle(cornerRadius: 21))
            .frame(minHeight: 48)
            .disabled(sending)
            .accessibilityLabel(announcement ? "Announcement" : "Message")
            .accessibilityHint(draftExceedsLimit
                ? "Message exceeds the 4,000-character limit."
                : "Up to 4,000 characters.")

        let sendButton = Button {
            Task { await send(retry: false) }
        } label: {
            HStack(spacing: 7) {
                Text(announcement ? "Post" : "Send")
                    .font(.subheadline.weight(.semibold))
                CampaignRoomSendMark()
                    .stroke(Color.white, style: StrokeStyle(
                        lineWidth: 1.9, lineCap: .round, lineJoin: .round
                    ))
                    .frame(width: 16, height: 16)
                    .accessibilityHidden(true)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .frame(minWidth: 78, minHeight: 48)
            .background(CosignTheme.purple,
                        in: RoundedRectangle(cornerRadius: 17, style: .continuous))
        }
        .disabled(sending || draftExceedsLimit ||
            draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        .accessibilityLabel(announcement ? "Post announcement" : "Send message")
        .accessibilityHint(announcement ? "Posts to campaign announcements." :
                           "Sends a message in the campaign room.")

        if dynamicTypeSize >= .xxLarge {
            VStack(alignment: .leading, spacing: 9) {
                input
                if draftExceedsLimit {
                    messageLengthWarning
                }
                sendButton.frame(maxWidth: .infinity)
            }
        } else {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .bottom, spacing: 9) {
                    input
                    sendButton
                }
                if draftExceedsLimit {
                    messageLengthWarning
                }
            }
        }
    }

    private var messageLengthWarning: some View {
        Text("Message exceeds 4,000 characters.")
            .font(.caption)
            .foregroundStyle(dark ? CosignTheme.darkErrorInk : CosignTheme.errorInk)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.updatesFrequently)
    }

    @MainActor private func refreshRoom() async {
        let shouldReconnect = notificationEntry != nil && failed
        await load()
        if shouldReconnect, !Task.isCancelled, context != nil, !failed {
            realtimeConnectionGeneration += 1
        }
    }

    @MainActor private func load() async {
        loadGeneration += 1
        let request = loadGeneration
        let roomChanged = loadedRoomIdentity != roomIdentity
        var canPreserveLoadedRoom = context != nil && !roomChanged &&
            loadedUserID != nil && loadedUserID == userID
        var confirmedCurrentUser = false
        if roomChanged {
            messageReport = nil
            flushCurrentDraft()
            draftSession = nil
            channelGeneration += 1
            sendGeneration += 1
            context = nil
            messages = []
            loadedChannel = nil
            cursor = nil
            channelFailed = false
            loadingMore = false
            moreFailed = false
            pending = nil
            confirmedEcho = nil
            draft = ""
            notice = nil
            recoveryBlocked = false
            attemptConfirmed = false
            attemptRejected = false
            serverReadOnly = false
            channelAccessRevoked = false
            creatorReadOnly = false
            sending = false
        }
        loading = context == nil || notificationEntry != nil
        failed = false
        refreshNotice = nil
        do {
            guard let actorID = try CosignBackend.client.auth.currentSession?.user.id else {
                throw CampaignRoomError.ownerChanged
            }
            try await verifyNotificationAccess(expectedOwnerID: actorID)
            guard !Task.isCancelled, request == loadGeneration else { return }
            guard try CosignBackend.client.auth.currentSession?.user.id == actorID else {
                throw CampaignRoomError.ownerChanged
            }
            let identityChanged = loadedUserID != actorID || roomChanged
            if identityChanged {
                messageReport = nil
                flushCurrentDraft()
                draftSession = nil
                canPreserveLoadedRoom = false
                channelGeneration += 1
                context = nil
                messages = []
                loadedChannel = nil
                cursor = nil
                userID = actorID
                loadedUserID = actorID
                pending = nil
                confirmedEcho = nil
                draft = ""
                notice = nil
                recoveryBlocked = false
                attemptConfirmed = false
                attemptRejected = false
                channelFailed = false
                loadingMore = false
                moreFailed = false
                sendGeneration += 1
                sending = false
            }
            confirmedCurrentUser = !identityChanged
            let loaded: CampaignRoomContext
            if let workspaceID {
                loaded = try await CampaignRoomService.brandContext(
                    campaignID: campaignID, workspaceID: workspaceID,
                    expectedOwnerID: actorID
                )
                creatorReadOnly = false
            } else if let dealID {
                let (room, stage) = try await CampaignRoomService.creatorContext(
                    campaignID: campaignID, dealID: dealID, userID: actorID
                )
                loaded = room
                creatorReadOnly = stage == .completed || stage == .readOnlyArchive
            } else {
                throw CampaignRoomError.unavailable
            }
            guard !Task.isCancelled, request == loadGeneration else { return }
            guard try CosignBackend.client.auth.currentSession?.user.id == actorID else {
                throw CampaignRoomError.ownerChanged
            }
            userID = actorID
            loadedUserID = actorID
            do {
                let saved = try CampaignRoomAttemptStore.load(
                    userID: actorID, campaignID: campaignID
                )
                if let saved {
                    if identityChanged || pending?.messageID != saved.messageID {
                        flushCurrentDraft()
                        attemptConfirmed = false
                        attemptRejected = false
                        if notificationEntry == nil && (!identityChanged || initialChannel == nil) {
                            tab = saved.channel == .announcement ? .announcement : .main
                        }
                    }
                    pending = saved
                    notice = "Retry the saved message to confirm its status."
                } else if identityChanged {
                    pending = nil
                }
                recoveryBlocked = false
            } catch {
                recoveryBlocked = true
            }
            context = loaded
            loadedRoomIdentity = roomIdentity
            serverReadOnly = false
            loading = false
            if let channel = tab.channel { await loadChannel(channel) }
        } catch {
            guard request == loadGeneration else { return }
            channelGeneration += 1
            if CampaignRoomRefreshPolicy.canKeepLoadedContent(
                hasLoadedContent: canPreserveLoadedRoom && confirmedCurrentUser,
                sameRoom: loadedRoomIdentity == roomIdentity,
                sameUser: loadedUserID != nil && loadedUserID == userID,
                error: error
            ) {
                refreshNotice = "Couldn’t refresh the room. Showing the last loaded content."
                failed = false
            } else {
                if notificationEntry != nil {
                    resetForIdentityChange()
                } else {
                    messageReport = nil
                    context = nil
                    messages = []
                    loadedChannel = nil
                    cursor = nil
                }
                failed = true
            }
            loading = false
        }
    }

    @MainActor private func verifyNotificationAccess(expectedOwnerID: UUID) async throws {
        guard let notificationEntry else { return }
        guard notificationEntry.ownerID == expectedOwnerID else {
            throw CampaignRoomError.ownerChanged
        }
        guard initialChannel != nil else { throw CampaignRoomError.unavailable }
        do {
            guard try await InAppNotificationsService.campaignRoomMessageNoticeRecord(
                target: notificationEntry.notice, expectedOwnerID: expectedOwnerID
            ) != nil else { throw CampaignRoomError.unavailable }
        } catch let error as PostgrestError where
            notificationEntry.allowsLegacyFallback && error.code == "PGRST202" {
            // Older backends can still check the same owner's room membership below.
        }
    }

    @MainActor private func loadChannel(_ channel: CampaignRoomChannel) async {
        guard let requestedUser = userID else { return }
        let requestedRoom = roomIdentity
        channelGeneration += 1
        let request = channelGeneration
        completedChannelReadGeneration = nil
        let canPreserveLoadedChannel = loadedChannel == channel &&
            loadedRoomIdentity == roomIdentity && loadedUserID != nil &&
            loadedUserID == userID && context != nil
        loadingMore = false
        moreFailed = false
        if tab.channel == channel && !canPreserveLoadedChannel {
            loadedChannel = nil
            messages = []
            cursor = nil
            channelFailed = false
        }
        do {
            let page = try await CampaignRoomService.latestPages(
                campaignID: requestedRoom.campaignID, channel: channel,
                expectedOwnerID: requestedUser,
                overlapping: canPreserveLoadedChannel ? Set(messages.map(\.id)) : []
            )
            guard !Task.isCancelled, await authenticatedOwnerMatches(requestedUser),
                  request == channelGeneration, tab.channel == channel,
                  userID == requestedUser, loadedRoomIdentity == requestedRoom else { return }
            let loaded = canPreserveLoadedChannel
                ? CampaignRoomPage(messages: messages, nextCursor: cursor)
                : CampaignRoomPage(messages: [], nextCursor: nil)
            let mergedPage = DealMessageHistoryRefresh.merging(page, with: loaded)
            messages = mergedPage.messages
            if let confirmedEcho,
               confirmedEcho.campaignID == campaignID,
               confirmedEcho.channel == channel,
               page.messages.contains(where: { $0.message_id == confirmedEcho.messageID }) {
                self.confirmedEcho = nil
            }
            cursor = mergedPage.nextCursor
            loadedChannel = channel
            channelAccessRevoked = false
            refreshNotice = nil
            notice = nil
            if let pending, pending.channel == channel, !sending, !attemptConfirmed, !attemptRejected {
                let receipt: CampaignRoomSendReceiptStatus
                if let existing = page.messages.first(where: { $0.message_id == pending.messageID }) {
                    receipt = existing.sent_by_me && existing.body == pending.body ? .confirmed : .conflicting
                } else {
                    do {
                        receipt = try await CampaignRoomService.sendReceipt(
                            pending, expectedOwnerID: requestedUser, legacyMessages: page.messages
                        )
                    } catch CampaignRoomError.ownerChanged {
                        throw CampaignRoomError.ownerChanged
                    } catch let error as PostgrestError where ["42501", "28000"].contains(error.code) {
                        throw error
                    } catch {
                        receipt = .missing
                    }
                }
                guard request == channelGeneration, tab.channel == channel,
                      !sending, !attemptConfirmed, !attemptRejected,
                      isCurrentAttempt(pending, userID: requestedUser),
                      await authenticatedOwnerMatches(requestedUser) else { return }
                switch receipt {
                case .confirmed:
                    attemptConfirmed = true
                    attemptRejected = false
                    if clearPendingAttempt(
                        failureMessage: "Message sent. Clear its saved confirmation before sending another.",
                        clearDraft: true
                    ) {
                        notice = "Message sent."
                    }
                case .conflicting:
                    attemptConfirmed = false
                    attemptRejected = true
                    notice = "The saved message ID belongs to different content. Clear it before writing another."
                case .missing:
                    notice = "Message not confirmed. Retry the same message."
                }
            }
            restoreDraft(for: channel)
            completedChannelReadGeneration = request
        } catch is CancellationError {
            return
        } catch CampaignRoomError.ownerChanged {
            guard request == channelGeneration else { return }
            await reloadForCurrentOwner()
            return
        } catch let error as PostgrestError where
            CampaignRoomRefreshPolicy.isConfirmedAccessDenial(error.code) {
            guard request == channelGeneration, tab.channel == channel,
                  userID == requestedUser, roomIdentity == requestedRoom,
                  loadedRoomIdentity == requestedRoom else { return }
            markChannelAccessDenied(
                channel: channel, expectedOwnerID: requestedUser, expectedRoom: requestedRoom
            )
        } catch {
            if request == channelGeneration, tab.channel == channel,
               userID == requestedUser, roomIdentity == requestedRoom,
               loadedRoomIdentity == requestedRoom {
                if CampaignRoomRefreshPolicy.canKeepLoadedContent(
                    hasLoadedContent: canPreserveLoadedChannel,
                    sameRoom: loadedRoomIdentity == roomIdentity,
                    sameUser: loadedUserID != nil && loadedUserID == userID,
                    error: error
                ) {
                    refreshNotice = "Couldn’t refresh messages. Showing the last loaded messages."
                    channelFailed = false
                } else {
                    loadedChannel = nil
                    messages = []
                    cursor = nil
                    channelFailed = true
                }
            }
        }
    }

    @MainActor private func markChannelAccessDenied(
        channel: CampaignRoomChannel,
        expectedOwnerID: UUID,
        expectedRoom: CampaignRoomIdentity
    ) {
        guard tab.channel == channel, userID == expectedOwnerID,
              loadedUserID == expectedOwnerID, roomIdentity == expectedRoom,
              loadedRoomIdentity == expectedRoom else { return }
        messageReport = nil
        flushCurrentDraft()
        channelGeneration += 1
        sendGeneration += 1
        channelAccessRevoked = true
        loadedChannel = nil
        messages = []
        cursor = nil
        confirmedEcho = nil
        channelFailed = true
        loadingMore = false
        moreFailed = false
        sending = false
        realtimeJoinedMarker = nil
        completedChannelReadGeneration = nil
        notice = "Room access changed. Reload to check access."
    }

    @MainActor private func loadMore() async {
        guard let channel = tab.channel, let cursor, let requestedUser = userID,
              !loadingMore else { return }
        let requestedRoom = roomIdentity
        let request = channelGeneration
        loadingMore = true
        moreFailed = false
        do {
            let page = try await CampaignRoomService.list(
                campaignID: campaignID, channel: channel, before: cursor,
                expectedOwnerID: requestedUser
            )
            guard Set(page.messages.map(\.message_id)).count == page.messages.count else {
                throw CampaignRoomError.mismatchedResult
            }
            if request == channelGeneration, tab.channel == channel,
               userID == requestedUser, roomIdentity == requestedRoom,
               loadedRoomIdentity == requestedRoom {
                var seen = Set(messages.map(\.message_id))
                messages += page.messages.filter { seen.insert($0.message_id).inserted }
                self.cursor = page.nextCursor
            }
        } catch CampaignRoomError.ownerChanged {
            guard request == channelGeneration else { return }
            await reloadForCurrentOwner()
            return
        } catch let error as PostgrestError where
            CampaignRoomRefreshPolicy.isConfirmedAccessDenial(error.code) {
            guard request == channelGeneration, tab.channel == channel,
                  userID == requestedUser, roomIdentity == requestedRoom,
                  loadedRoomIdentity == requestedRoom else { return }
            markChannelAccessDenied(
                channel: channel, expectedOwnerID: requestedUser, expectedRoom: requestedRoom
            )
        } catch {
            if request == channelGeneration, tab.channel == channel,
               userID == requestedUser, roomIdentity == requestedRoom,
               loadedRoomIdentity == requestedRoom {
                moreFailed = true
            }
        }
        if request == channelGeneration { loadingMore = false }
    }

    @MainActor private func refreshWhileActive() async {
        defer {
            realtimeDebounceTask?.cancel()
            realtimeDebounceTask = nil
            realtimeRefreshPending = false
            realtimeRefreshInFlight = false
            realtimeJoinedMarker = nil
        }
        guard DealConversationRealtimeRefreshPolicy.shouldListen(
            isSceneActive: scenePhase == .active,
            isCancelled: Task.isCancelled
        ), let expectedChannel = tab.channel else { return }

        while DealConversationRealtimeRefreshPolicy.shouldListen(
            isSceneActive: scenePhase == .active,
            isCancelled: Task.isCancelled
        ), tab.channel == expectedChannel {
            guard let ownerID = loadedUserID, userID == ownerID else {
                await load()
                guard await waitForRealtimeRetry() else { return }
                continue
            }

            do {
                let client = try CosignBackend.client
                guard matchesLocalRealtimeScope(
                    ownerID: ownerID, expectedCampaignID: campaignID,
                    channel: expectedChannel
                ) else { return }
                guard await isCurrentRealtimeScope(
                    ownerID: ownerID, expectedCampaignID: campaignID,
                    channel: expectedChannel
                ) else {
                    await load()
                    guard await waitForRealtimeRetry() else { return }
                    continue
                }

                let channel = client.channel(
                    CampaignRoomMessageRealtimeContract.topic(
                        campaignID: campaignID, channel: expectedChannel
                    )
                ) { config in
                    config.isPrivate = true
                }
                let updates = channel.broadcastStream(
                    event: CampaignRoomMessageRealtimeContract.event
                )
                let reconnects = channel.statusChange
                let reconnectTask = Task { @MainActor in
                    var hasSubscribed = false
                    for await status in reconnects {
                        guard DealConversationRealtimeRefreshPolicy.shouldListen(
                            isSceneActive: scenePhase == .active,
                            isCancelled: Task.isCancelled
                        ) else { break }
                        if case .subscribed = status {
                            if hasSubscribed {
                                guard let currentOwnerID = client.auth.currentSession?.user.id else {
                                    continue
                                }
                                guard currentOwnerID == ownerID,
                                      matchesLocalRealtimeScope(
                                    ownerID: ownerID,
                                    expectedCampaignID: campaignID,
                                    channel: expectedChannel
                                      ) else { break }
                                await markRealtimeJoinedAfterRead(
                                    ownerID: ownerID,
                                    expectedCampaignID: campaignID,
                                    channel: expectedChannel
                                )
                            } else {
                                hasSubscribed = true
                            }
                            continue
                        }

                        if case .unsubscribed = status, hasSubscribed,
                           realtimeJoinedMarker == CampaignRoomRealtimeMarker(
                            ownerID: ownerID,
                            room: roomIdentity,
                            channel: expectedChannel
                           ) {
                            realtimeJoinedMarker = nil
                        }
                        guard case .unsubscribed = status, hasSubscribed else { continue }
                        do {
                            try await Task.sleep(
                                nanoseconds: DealConversationRealtimeRefreshPolicy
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
                        guard DealConversationRealtimeRefreshPolicy.shouldRecoverUnsubscribedRealtimeChannel(
                            hasSubscribed: hasSubscribed,
                            isStillUnsubscribed: stillUnsubscribed,
                            isSceneActive: scenePhase == .active,
                            isCancelled: Task.isCancelled
                        ) else { continue }

                        guard let currentOwnerID = client.auth.currentSession?.user.id,
                              currentOwnerID == ownerID,
                              matchesLocalRealtimeScope(
                                ownerID: ownerID,
                                expectedCampaignID: campaignID,
                                channel: expectedChannel
                              ) else { break }

                        // Let Supabase recover briefly, then replace a stale
                        // channel so the scoped task creates a fresh listener.
                        // The post-subscribe RPC closes any message gap.
                        await client.removeChannel(channel)
                        realtimeConnectionGeneration += 1
                        return
                    }
                }

                do {
                    try await channel.subscribeWithError()
                    guard DealConversationRealtimeRefreshPolicy.shouldListen(
                        isSceneActive: scenePhase == .active,
                        isCancelled: Task.isCancelled
                    ), await isCurrentRealtimeScope(
                        ownerID: ownerID,
                        expectedCampaignID: campaignID,
                        channel: expectedChannel
                    ) else {
                        reconnectTask.cancel()
                        await client.removeChannel(channel)
                        return
                    }

                    // Reload after joining so a message sent during setup is not missed.
                    await markRealtimeJoinedAfterRead(
                        ownerID: ownerID, expectedCampaignID: campaignID,
                        channel: expectedChannel
                    )
                    // Broadcasts are invalidations, not durable delivery. A
                    // quiet channel can miss one without visibly disconnecting,
                    // so periodically reconcile through the same owner-checked
                    // private RPC while this room remains active.
                    let fallbackRefreshTask = Task { @MainActor in
#if DEBUG
                        if isRealtimeAcceptanceOptIn { return }
#endif
                        while DealConversationRealtimeRefreshPolicy.shouldListen(
                            isSceneActive: scenePhase == .active,
                            isCancelled: Task.isCancelled
                        ) {
                            do {
                                try await Task.sleep(
                                    nanoseconds: CampaignRoomMessageRealtimeContract
                                        .fallbackRefreshIntervalNanoseconds
                                )
                            } catch {
                                return
                            }
                            guard !Task.isCancelled else { return }
                            guard await isCurrentRealtimeScope(
                                ownerID: ownerID,
                                expectedCampaignID: campaignID,
                                channel: expectedChannel
                            ) else { return }
                            scheduleRealtimeRefresh(
                                ownerID: ownerID,
                                expectedCampaignID: campaignID,
                                channel: expectedChannel
                            )
                        }
                    }
                    for await _ in updates {
                        guard DealConversationRealtimeRefreshPolicy.shouldListen(
                            isSceneActive: scenePhase == .active,
                            isCancelled: Task.isCancelled
                        ) else { break }
                        guard let currentOwnerID = client.auth.currentSession?.user.id else {
                            continue
                        }
                        guard currentOwnerID == ownerID,
                              matchesLocalRealtimeScope(
                            ownerID: ownerID,
                            expectedCampaignID: campaignID,
                            channel: expectedChannel
                              ) else { break }
                        // Payloads are invalidations only; the private list RPC
                        // remains the sole source of message content.
                        scheduleRealtimeRefresh(
                            ownerID: ownerID,
                            expectedCampaignID: campaignID,
                            channel: expectedChannel
                        )
                    }
                    if realtimeJoinedMarker == CampaignRoomRealtimeMarker(
                        ownerID: ownerID, room: roomIdentity, channel: expectedChannel
                    ) {
                        realtimeJoinedMarker = nil
                    }
                    fallbackRefreshTask.cancel()
                } catch {
                    // Keep the room usable with pull-to-refresh if Realtime is unavailable.
                }
                reconnectTask.cancel()
                await client.removeChannel(channel)
            } catch {
                // Auth or network errors are retried below while the app is active.
            }

            guard await waitForRealtimeRetry() else { return }
            await refreshVisibleChannel(
                ownerID: loadedUserID, expectedChannel: expectedChannel
            )
        }
    }

    @MainActor private func isCurrentRealtimeScope(
        ownerID: UUID,
        expectedCampaignID: UUID,
        channel: CampaignRoomChannel
    ) async -> Bool {
        guard matchesLocalRealtimeScope(
            ownerID: ownerID,
            expectedCampaignID: expectedCampaignID,
            channel: channel
        ) else { return false }
        guard let authenticatedOwnerID = try? CosignBackend.client.auth.currentSession?.user.id else {
            return false
        }
        return authenticatedOwnerID == ownerID && matchesLocalRealtimeScope(
            ownerID: ownerID,
            expectedCampaignID: expectedCampaignID,
            channel: channel
        )
    }

    @MainActor private func matchesLocalRealtimeScope(
        ownerID: UUID,
        expectedCampaignID: UUID,
        channel: CampaignRoomChannel
    ) -> Bool {
        scenePhase == .active && campaignID == expectedCampaignID &&
            tab.channel == channel && userID == ownerID && loadedUserID == ownerID &&
            context != nil && loadedRoomIdentity == roomIdentity
    }

    @MainActor @discardableResult private func refreshVisibleChannel(
        ownerID: UUID?, expectedChannel: CampaignRoomChannel
    ) async -> Bool {
        guard let ownerID, ownerID == userID, ownerID == loadedUserID,
              context != nil, tab.channel == expectedChannel,
              loadedRoomIdentity == roomIdentity else { return false }
        await loadChannel(expectedChannel)
        return completedChannelReadGeneration == channelGeneration &&
            tab.channel == expectedChannel && userID == ownerID &&
            loadedUserID == ownerID && loadedRoomIdentity == roomIdentity &&
            loadedChannel == expectedChannel && !channelFailed
    }

    @MainActor private func markRealtimeJoinedAfterRead(
        ownerID: UUID, expectedCampaignID: UUID, channel: CampaignRoomChannel
    ) async {
        guard campaignID == expectedCampaignID, tab.channel == channel,
              await refreshVisibleChannel(ownerID: ownerID, expectedChannel: channel),
              await isCurrentRealtimeScope(
                ownerID: ownerID, expectedCampaignID: expectedCampaignID, channel: channel
              ) else { return }
#if DEBUG
        guard isRealtimeAcceptanceOptIn else { return }
        realtimeJoinedMarker = CampaignRoomRealtimeMarker(
            ownerID: ownerID, room: roomIdentity, channel: channel
        )
#endif
    }

    @MainActor private func scheduleRealtimeRefresh(
        ownerID: UUID,
        expectedCampaignID: UUID,
        channel: CampaignRoomChannel
    ) {
        guard userID == ownerID, loadedUserID == ownerID,
              campaignID == expectedCampaignID, tab.channel == channel,
              loadedRoomIdentity == roomIdentity else { return }
        realtimeRefreshPending = true
        realtimeDebounceTask?.cancel()
        realtimeDebounceTask = Task { @MainActor in
            do {
                try await Task.sleep(
                    nanoseconds: DealConversationRealtimeRefreshPolicy.invalidationDebounceNanoseconds
                )
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            await flushPendingRealtimeRefresh(
                ownerID: ownerID,
                expectedCampaignID: expectedCampaignID,
                channel: channel
            )
        }
    }

    @MainActor private func flushPendingRealtimeRefresh(
        ownerID: UUID? = nil,
        expectedCampaignID: UUID? = nil,
        channel: CampaignRoomChannel? = nil
    ) async {
        let expectedOwner = ownerID ?? loadedUserID
        let expectedCampaign = expectedCampaignID ?? campaignID
        let expectedChannel = channel ?? tab.channel
        guard realtimeRefreshPending,
              let expectedOwner, let expectedChannel,
              await isCurrentRealtimeScope(
                ownerID: expectedOwner,
                expectedCampaignID: expectedCampaign,
                channel: expectedChannel
              ),
              DealConversationRealtimeRefreshPolicy.canRefresh(
                isSceneActive: scenePhase == .active,
                isCancelled: Task.isCancelled,
                isLoading: loading,
                isLoadingMore: loadingMore,
                isSending: sending,
                isRefreshingMessages: realtimeRefreshInFlight
              ) else { return }
        realtimeRefreshPending = false
        realtimeDebounceTask = nil
        realtimeRefreshInFlight = true
        await refreshVisibleChannel(
            ownerID: expectedOwner, expectedChannel: expectedChannel
        )
        realtimeRefreshInFlight = false
        await flushPendingRealtimeRefresh()
    }

    @MainActor private func waitForRealtimeRetry() async -> Bool {
        do {
            try await Task.sleep(
                nanoseconds: DealConversationRealtimeRefreshPolicy.reconnectIntervalNanoseconds
            )
        } catch {
            return false
        }
        return DealConversationRealtimeRefreshPolicy.shouldListen(
            isSceneActive: scenePhase == .active,
            isCancelled: Task.isCancelled
        )
    }

    @MainActor private func watchAuthChanges() async {
        guard let client = try? CosignBackend.client else { return }
        for await (event, session) in client.auth.authStateChanges {
            guard !Task.isCancelled, event != .initialSession else { continue }
            guard session?.user.id != loadedUserID else { continue }
            resetForIdentityChange()
            realtimeConnectionGeneration += 1
        }
    }

    @MainActor private func resetForIdentityChange() {
        messageReport = nil
        flushCurrentDraft()
        draftSession = nil
        loadGeneration += 1
        channelGeneration += 1
        sendGeneration += 1
        context = nil
        tab = CampaignRoomTab(channel: notificationEntry == nil ? nil : initialChannel)
        messages = []
        loadedChannel = nil
        channelFailed = false
        cursor = nil
        loading = true
        failed = false
        refreshNotice = nil
        loadingMore = false
        moreFailed = false
        sending = false
        channelAccessRevoked = false
        draft = ""
        pending = nil
        confirmedEcho = nil
        notice = nil
        userID = nil
        loadedUserID = nil
        loadedRoomIdentity = nil
        recoveryBlocked = false
        serverReadOnly = false
        creatorReadOnly = false
        attemptConfirmed = false
        attemptRejected = false
        realtimeDebounceTask?.cancel()
        realtimeDebounceTask = nil
        realtimeRefreshPending = false
        realtimeRefreshInFlight = false
    }

    @MainActor private func send(retry: Bool) async {
        guard !sending, !recoveryBlocked, !channelAccessRevoked, let userID else { return }
        let attempt: CampaignRoomAttempt
        if retry {
            guard let pending else { return }
            attempt = pending
        } else {
            guard pending == nil, !readOnly, let channel = tab.channel,
                  canAnnounce || channel == .main else { return }
            let body = draft.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !body.isEmpty, draft.unicodeScalars.count <= 4000 else {
                notice = "Write a message of 1–4000 characters."
                return
            }
            attempt = CampaignRoomAttempt(
                campaignID: campaignID, messageID: UUID(),
                channel: channel, body: body
            )
        }
        sendGeneration += 1
        let sendRequest = sendGeneration
        sending = true
        notice = nil
        guard await authenticatedOwnerMatches(userID) else {
            await reloadForCurrentOwner()
            return
        }
        guard sendRequest == sendGeneration else { return }

        if !retry {
            do {
                try CampaignRoomAttemptStore.save(attempt, userID: userID)
            } catch {
                notice = "The message couldn't be secured for retry. Try again."
                sending = false
                return
            }
            pending = attempt
        }
        do {
            if retry {
                do {
                    let receipt = try await CampaignRoomService.sendReceipt(
                        attempt, expectedOwnerID: userID
                    )
                    guard sendRequest == sendGeneration else { return }
                    guard await authenticatedOwnerMatches(userID) else {
                        await reloadForCurrentOwner()
                        return
                    }
                    guard isCurrentAttempt(attempt, userID: userID) else {
                        sending = false
                        return
                    }
                    switch receipt {
                    case .conflicting:
                        attemptRejected = true
                        _ = clearPendingAttempt(
                            failureMessage: "The saved message conflicts with content already in the room. Clear it before writing another."
                        )
                        notice = "The saved message ID belongs to different content. Clear it before writing another."
                        sending = false
                        return
                    case .confirmed:
                        await confirmSend(attempt, userID: userID, request: sendRequest)
                        return
                    case .missing:
                        break
                    }
                } catch {
                    guard sendRequest == sendGeneration else { return }
                    guard await authenticatedOwnerMatches(userID) else {
                        await reloadForCurrentOwner()
                        return
                    }
                    guard isCurrentAttempt(attempt, userID: userID) else {
                        sending = false
                        return
                    }

                    let authorizationWasRejected = error is AuthError ||
                        ((error as? PostgrestError).map {
                            ["42501", "28000", "22023", "23505", "55000"].contains($0.code)
                        } ?? false)
                    let recoveryStateWasInvalid = error is CampaignRoomError
                    guard CampaignRoomRetryPolicy.mayFallbackToPinnedSend(
                        ownerIsCurrent: true,
                        roomIsCurrent: true,
                        authorizationWasRejected: authorizationWasRejected,
                        recoveryStateWasInvalid: recoveryStateWasInvalid
                    ) else { throw error }

                    // The server send RPC is idempotent for this exact ID, channel,
                    // and body, and rechecks current room access before returning it.
                    // A temporary history failure therefore must not strand the saved send.
                }
            }
            guard await authenticatedOwnerMatches(userID) else {
                await reloadForCurrentOwner()
                return
            }
            guard sendRequest == sendGeneration,
                  isCurrentAttempt(attempt, userID: userID) else {
                sending = false
                return
            }
            _ = try await CampaignRoomService.send(
                attempt, expectedOwnerID: userID
            )
            guard sendRequest == sendGeneration else { return }
            guard await authenticatedOwnerMatches(userID) else {
                await reloadForCurrentOwner()
                return
            }
            guard isCurrentAttempt(attempt, userID: userID) else {
                sending = false
                return
            }
            Task {
                await ProductAnalyticsService.record(
                    .campaignRoomMessageSent,
                    at: workspaceID == nil ? .creatorCampaignRoom : .brandCampaignRoom,
                    eventID: attempt.messageID,
                    expectedActorID: userID
                )
            }
            await confirmSend(attempt, userID: userID, request: sendRequest)
        } catch CampaignRoomError.ownerChanged {
            guard sendRequest == sendGeneration else { return }
            await reloadForCurrentOwner()
            return
        } catch let error as PostgrestError {
            guard sendRequest == sendGeneration else { return }
            guard await authenticatedOwnerMatches(userID) else {
                await reloadForCurrentOwner()
                return
            }
            guard sendRequest == sendGeneration else { return }
            guard isCurrentAttempt(attempt, userID: userID) else {
                sending = false
                return
            }
            if ["22023", "23505", "55000"]
                .contains(error.code) {
                attemptRejected = true
                let filtered = error.code == "22023" && error.message == "campaign_message_filtered"
                let cleared = clearPendingAttempt(
                    failureMessage: "The message was rejected. Clear its saved retry before writing another.",
                    preserveFilteredDraft: filtered
                )
                if filtered {
                    notice = "This message was blocked by Cosign’s content rules. Edit it before sending again."
                } else {
                    notice = error.code == "55000" ?
                        "This campaign room is read-only." :
                        "The message was rejected. Reload before sending again."
                }
                if !cleared {
                    notice = "\(notice ?? "The message was rejected.") The saved retry couldn’t be cleared."
                }
                if error.code == "55000" { serverReadOnly = true }
            } else if CampaignRoomRefreshPolicy.isConfirmedAccessDenial(error.code) {
                markChannelAccessDenied(
                    channel: attempt.channel, expectedOwnerID: userID, expectedRoom: roomIdentity
                )
            } else {
                notice = "The send result is uncertain. Retry the same message."
            }
        } catch {
            guard sendRequest == sendGeneration else { return }
            guard await authenticatedOwnerMatches(userID) else {
                await reloadForCurrentOwner()
                return
            }
            guard sendRequest == sendGeneration else { return }
            guard isCurrentAttempt(attempt, userID: userID) else {
                sending = false
                return
            }
            notice = "The send result is uncertain. Retry the same message."
        }
        sending = false
    }

    @MainActor private func confirmSend(
        _ attempt: CampaignRoomAttempt, userID: UUID, request: Int
    ) async {
        guard request == sendGeneration else { return }
        guard isCurrentAttempt(attempt, userID: userID) else {
            sending = false
            return
        }
        guard await authenticatedOwnerMatches(userID) else {
            await reloadForCurrentOwner()
            return
        }
        guard request == sendGeneration,
              isCurrentAttempt(attempt, userID: userID) else { return }
        attemptConfirmed = true
        attemptRejected = false
        confirmedEcho = attempt
        let cleared = clearPendingAttempt(
            userID: userID,
            failureMessage: "Message sent. Clear its saved confirmation before sending another.",
            clearDraft: true
        )
        tab = attempt.channel == .announcement ? .announcement : .main
        await loadChannel(attempt.channel)
        // The room can change while the confirmation refresh is in flight.
        // Do not let this old send publish status into a different campaign or
        // account after that route's state has been reset.
        guard request == sendGeneration,
              attempt.campaignID == campaignID,
              userID == self.userID, userID == loadedUserID,
              loadedRoomIdentity == roomIdentity else { return }
        if !cleared && pending != nil {
            notice = "Message sent. Clear its saved confirmation before sending another."
        } else if channelFailed {
            notice = "Message sent. Reload the channel to see it."
        } else {
            notice = "Message sent."
        }
        sending = false
    }

    @MainActor @discardableResult private func clearPendingAttempt(
        userID: UUID? = nil,
        failureMessage: String = "The saved message couldn’t be cleared. Try again.",
        clearDraft: Bool = false,
        preserveFilteredDraft: Bool = false
    ) -> Bool {
        guard let attempt = pending,
              let owner = userID ?? self.userID,
              owner == self.userID, owner == loadedUserID,
              attempt.campaignID == campaignID else { return false }
        let attemptDraftSession = makeDraftSession(for: attempt.channel, userID: owner)
        let savedAttempt: CampaignRoomAttempt?
        do {
            savedAttempt = try CampaignRoomAttemptStore.load(userID: owner, campaignID: campaignID)
            if let savedAttempt, savedAttempt != attempt {
                notice = "The saved message changed. Reload before clearing it."
                return false
            }
            if clearDraft && savedAttempt != nil {
                let storedDraft = try ConversationDraftStore.load(
                    userID: owner, scope: attemptDraftSession.scope
                )
                if CampaignRoomRetryPolicy.matchesSentDraft(storedDraft, body: attempt.body) {
                    try ConversationDraftStore.clear(userID: owner, scope: attemptDraftSession.scope)
                }
            } else if preserveFilteredDraft {
                let storedDraft = try ConversationDraftStore.load(
                    userID: owner, scope: attemptDraftSession.scope
                )
                if storedDraft?.isEmpty != false {
                    try ConversationDraftStore.save(attempt.body, userID: owner, scope: attemptDraftSession.scope)
                }
            }
        } catch {
            notice = failureMessage
            return false
        }
        if clearDraft, let current = draftSession, current.matches(attemptDraftSession),
           CampaignRoomRetryPolicy.matchesSentDraft(draft, body: attempt.body) {
            draftSaveTask?.cancel()
            draftSaveTask = nil
            draft = ""
            draftSession = nil
        }
        do {
            if savedAttempt != nil {
                try CampaignRoomAttemptStore.clear(userID: owner, campaignID: campaignID)
            }
            pending = nil
            attemptConfirmed = false
            attemptRejected = false
            recoveryBlocked = false
            if let channel = tab.channel,
               loadedChannel == channel,
               context != nil,
               loadedRoomIdentity == roomIdentity,
               !readOnly {
                restoreDraft(for: channel)
                if !clearDraft, channel == attempt.channel, draft.isEmpty {
                    draftSession = attemptDraftSession
                    draft = attempt.body
                    scheduleDraftSave()
                }
            }
            return true
        } catch {
            pending = attempt
            notice = failureMessage
            return false
        }
    }

    private func makeDraftSession(
        for channel: CampaignRoomChannel, userID: UUID
    ) -> CampaignRoomDraftSession {
        let workspace = workspaceID?.uuidString.lowercased() ?? "creator"
        let deal = dealID?.uuidString.lowercased() ?? "no-deal"
        let scope = "campaign-room:\(campaignID.uuidString.lowercased()):" +
            "workspace:\(workspace):deal:\(deal):channel:\(channel.rawValue.lowercased())"
        return CampaignRoomDraftSession(
            userID: userID, identity: roomIdentity, channel: channel, scope: scope
        )
    }

    @MainActor private func restoreDraft(for channel: CampaignRoomChannel) {
        guard let owner = userID, owner == loadedUserID,
              context != nil, loadedRoomIdentity == roomIdentity,
              loadedChannel == channel, !loading, !failed, !channelFailed else {
            return
        }
        let session = makeDraftSession(for: channel, userID: owner)
        guard pending == nil else { return }
        guard !readOnly, channel == .main || canAnnounce else {
            draftSession = nil
            draft = ""
            return
        }
        if let current = draftSession, current.matches(session) { return }
        flushCurrentDraft()
        draftSaveTask?.cancel()
        draftSaveTask = nil
        draftSession = session
        do {
            draft = try ConversationDraftStore.load(
                userID: owner, scope: session.scope
            ) ?? ""
        } catch {
            draft = ""
            notice = "This draft couldn’t be restored from this device."
        }
    }

    @MainActor private func scheduleDraftSave() {
        guard let session = draftSession,
              pending == nil, !readOnly,
              session.userID == userID, session.userID == loadedUserID,
              session.identity == roomIdentity,
              session.identity == loadedRoomIdentity,
              session.channel == tab.channel,
              session.channel == loadedChannel,
              context != nil, !loading, !failed, !channelFailed,
              session.channel == .main || canAnnounce else { return }
        let value = draft
        draftSaveTask?.cancel()
        draftSaveTask = Task { @MainActor in
            do {
                try await Task.sleep(nanoseconds: 400_000_000)
            } catch {
                return
            }
            guard !Task.isCancelled,
                  let current = draftSession, current.matches(session),
                  draft == value, pending == nil, !readOnly,
                  userID == session.userID, loadedUserID == session.userID,
                  roomIdentity == session.identity,
                  loadedRoomIdentity == session.identity,
                  tab.channel == session.channel,
                  loadedChannel == session.channel,
                  context != nil, !loading, !failed, !channelFailed else { return }
            do {
                try ConversationDraftStore.save(
                    value, userID: session.userID, scope: session.scope
                )
            } catch {
                notice = "This draft couldn’t be saved securely on this device."
            }
            draftSaveTask = nil
        }
    }

    @MainActor private func flushCurrentDraft() {
        draftSaveTask?.cancel()
        draftSaveTask = nil
        guard let session = draftSession,
              pending == nil, !readOnly,
              session.userID == loadedUserID,
              session.identity == loadedRoomIdentity,
              context != nil,
              session.channel == .main || canAnnounce else { return }
        do {
            try ConversationDraftStore.save(
                draft, userID: session.userID, scope: session.scope
            )
        } catch {
            // A navigation change should not be blocked by a local Keychain error.
        }
    }

    @MainActor private func isCurrentAttempt(
        _ attempt: CampaignRoomAttempt, userID: UUID
    ) -> Bool {
        guard let current = pending else { return false }
        return self.userID == userID && loadedUserID == userID &&
            current.messageID == attempt.messageID &&
            current.campaignID == attempt.campaignID &&
            current.channel == attempt.channel && current.body == attempt.body
    }

    @MainActor private func authenticatedOwnerMatches(_ expectedOwnerID: UUID) async -> Bool {
        guard userID == expectedOwnerID, loadedUserID == expectedOwnerID,
              loadedRoomIdentity == roomIdentity else { return false }
        let currentOwnerID = try? CosignBackend.client.auth.currentSession?.user.id
        return CampaignRoomOwnerPolicy.accepts(
            expectedOwnerID: expectedOwnerID,
            currentOwnerID: currentOwnerID
        ) && userID == expectedOwnerID && loadedUserID == expectedOwnerID &&
            loadedRoomIdentity == roomIdentity
    }

    @MainActor private func reloadForCurrentOwner() async {
        resetForIdentityChange()
        realtimeConnectionGeneration += 1
        await load()
    }
}
