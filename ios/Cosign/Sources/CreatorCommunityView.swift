import SwiftUI
import Security

enum CreatorFriendActionAttemptStoreError: Error {
    case unavailable(OSStatus)
    case invalidSavedAttempt
    case anotherActionIsPending
}

struct CreatorFriendActionAttempt: Codable, Equatable {
    let operation: String
    let requestID: UUID
    let profileID: UUID
    let connectionID: UUID?
    let expectedVersion: Int?
    let category: String?
    let details: String?

    var retryLabel: String {
        operation == "report" ? "A report is awaiting confirmation." : "A friend action is awaiting confirmation."
    }

    static func request(profileID: UUID) -> Self {
        Self(operation: "send", requestID: UUID(), profileID: profileID,
             connectionID: nil, expectedVersion: nil, category: nil, details: nil)
    }

    static func transition(
        profileID: UUID, connectionID: UUID, action: String, version: Int
    ) -> Self {
        Self(operation: action, requestID: UUID(), profileID: profileID,
             connectionID: connectionID, expectedVersion: version, category: nil, details: nil)
    }

    static func safety(_ operation: String, profileID: UUID) -> Self {
        Self(operation: operation, requestID: UUID(), profileID: profileID,
             connectionID: nil, expectedVersion: nil, category: nil, details: nil)
    }

    static func report(profileID: UUID, category: String, details: String) -> Self {
        Self(operation: "report", requestID: UUID(), profileID: profileID,
             connectionID: nil, expectedVersion: nil, category: category, details: details)
    }

    var isValid: Bool {
        switch operation {
        case "send", "block", "unblock":
            connectionID == nil && expectedVersion == nil && category == nil && details == nil
        case "accept", "decline", "cancel", "remove":
            connectionID != nil && expectedVersion.map { $0 > 0 } == true
                && category == nil && details == nil
        case "report":
            connectionID == nil && expectedVersion == nil
                && ["harassment", "spam", "impersonation", "unsafe_content", "other"].contains(category ?? "")
                && details != nil && details == details?.trimmingCharacters(in: .whitespacesAndNewlines)
                && (details?.unicodeScalars.count ?? 2_001) <= 2_000
        default:
            false
        }
    }

    func perform(expectedOwnerID: UUID) async throws {
        guard isValid else { throw CreatorFriendActionAttemptStoreError.invalidSavedAttempt }
        switch operation {
        case "send":
            try await CreatorFriendsService.sendRequest(
                profileID: profileID, expectedOwnerID: expectedOwnerID, requestID: requestID
            )
        case "accept", "decline", "cancel", "remove":
            guard let connectionID, let expectedVersion else {
                throw CreatorFriendActionAttemptStoreError.invalidSavedAttempt
            }
            try await CreatorFriendsService.transition(
                connectionID: connectionID, action: operation,
                version: expectedVersion, expectedOwnerID: expectedOwnerID,
                requestID: requestID
            )
        case "block":
            try await CreatorFriendsService.block(
                profileID: profileID, expectedOwnerID: expectedOwnerID, requestID: requestID
            )
        case "unblock":
            try await CreatorFriendsService.unblock(
                profileID: profileID, expectedOwnerID: expectedOwnerID, requestID: requestID
            )
        case "report":
            guard let category, let details else {
                throw CreatorFriendActionAttemptStoreError.invalidSavedAttempt
            }
            _ = try await CreatorFriendsService.report(
                profileID: profileID, category: category,
                details: details, expectedOwnerID: expectedOwnerID, requestID: requestID
            )
        default:
            throw CreatorFriendActionAttemptStoreError.invalidSavedAttempt
        }
    }
}

enum CreatorFriendActionAttemptStore {
    private static let service = "com.cosign.creator-friend-action"

    private static func query(userID: UUID) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: userID.uuidString.lowercased()]
    }

    static func load(userID: UUID) throws -> CreatorFriendActionAttempt? {
        var request = query(userID: userID)
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else {
            throw CreatorFriendActionAttemptStoreError.unavailable(status)
        }
        guard let data = item as? Data,
              let attempt = try? JSONDecoder().decode(CreatorFriendActionAttempt.self, from: data),
              attempt.isValid else {
            throw CreatorFriendActionAttemptStoreError.invalidSavedAttempt
        }
        return attempt
    }

    static func save(_ attempt: CreatorFriendActionAttempt, userID: UUID) throws {
        guard attempt.isValid else {
            throw CreatorFriendActionAttemptStoreError.invalidSavedAttempt
        }
        if let saved = try load(userID: userID) {
            guard saved == attempt else {
                throw CreatorFriendActionAttemptStoreError.anotherActionIsPending
            }
            return
        }
        var item = query(userID: userID)
        item[kSecValueData as String] = try JSONEncoder().encode(attempt)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(item as CFDictionary, nil)
        if status == errSecSuccess { return }
        if status == errSecDuplicateItem, try load(userID: userID) == attempt { return }
        throw CreatorFriendActionAttemptStoreError.unavailable(status)
    }

    static func clear(userID: UUID) throws {
        let status = SecItemDelete(query(userID: userID) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw CreatorFriendActionAttemptStoreError.unavailable(status)
        }
    }

    @MainActor static func clear(_ attempt: CreatorFriendActionAttempt, userID: UUID) throws {
        guard let saved = try load(userID: userID) else { return }
        guard saved == attempt else { throw CreatorFriendActionAttemptStoreError.anotherActionIsPending }
        try clear(userID: userID)
    }
}

private enum CreatorFriendBucket: String, CaseIterable, Identifiable {
    case incoming
    case sent
    case friends

    var id: String { rawValue }
    var title: String {
        switch self {
        case .incoming: "Requests"
        case .sent: "Sent"
        case .friends: "Friends"
        }
    }
}

private enum CreatorCommunityRetry: Equatable {
    case refreshList
    case search
    case loadMore
    case friendAction

    var title: String {
        switch self {
        case .loadMore, .refreshList, .search, .friendAction: "Try again"
        }
    }
}

private enum CreatorCommunitySection: String, CaseIterable, Identifiable {
    case friends
    case circles

    var id: String { rawValue }
    var title: String {
        switch self {
        case .friends: "Friends"
        case .circles: "Circles"
        }
    }
}

private struct CreatorCommunitySurface: ViewModifier {
    let isDark: Bool
    let radius: CGFloat

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
    }

    @ViewBuilder
    func body(content: Content) -> some View {
        content
            .background {
                if isDark {
                    shape.fill(CosignTheme.darkSurface)
                        .overlay {
                            shape.fill(CosignTheme.darkAppearanceAccent.opacity(0.08))
                        }
                } else {
                    shape.fill(CosignTheme.contentGlassWash)
                }
            }
            .overlay {
                if isDark {
                    shape.strokeBorder(
                        LinearGradient(
                            colors: [.white.opacity(0.32), CosignTheme.darkSoftBorder.opacity(0.78)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ), lineWidth: 0.9
                    )
                } else {
                    shape.strokeBorder(CosignTheme.contentGlassBorder, lineWidth: 0.9)
                }
            }
    }
}

private struct CreatorCommunityInsetSurface: ViewModifier {
    let isDark: Bool
    let radius: CGFloat

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
    }

    @ViewBuilder
    func body(content: Content) -> some View {
        content
            .background {
                if isDark {
                    shape.fill(CosignTheme.darkSoftSurface)
                        .overlay {
                            shape.fill(CosignTheme.darkAppearanceAccent.opacity(0.05))
                        }
                } else {
                    shape.fill(CosignTheme.contentGlassWash)
                }
            }
            .overlay {
                if isDark {
                    shape.strokeBorder(CosignTheme.darkSoftBorder, lineWidth: 0.9)
                } else {
                    shape.strokeBorder(CosignTheme.contentGlassBorder, lineWidth: 0.9)
                }
            }
    }
}

private extension View {
    func creatorCommunitySurface(isDark: Bool, radius: CGFloat = CosignTheme.cardRadius) -> some View {
        modifier(CreatorCommunitySurface(isDark: isDark, radius: radius))
    }

    func creatorCommunityInsetSurface(isDark: Bool, radius: CGFloat = CosignTheme.cardRadius) -> some View {
        modifier(CreatorCommunityInsetSurface(isDark: isDark, radius: radius))
    }
}

enum CreatorCirclesAvailability {
    static var ready: Bool { CosignBackend.creatorCommunityEnabled(.circles) }
}

struct CreatorCommunityView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @AccessibilityFocusState private var unavailableInvitationFocused: Bool
    @Namespace private var communitySectionNamespace
    let initialCircleInvitationID: UUID?
    let initialCircleID: UUID?
    let initialCircleChannelID: UUID?
    let initialCircleMessageID: UUID?
    let initialCircleMentionNoticeID: UUID?
    let initialJoinRequestNoticeID: UUID?
    let initialFriendNotice: CreatorFriendNoticeRoute?
    let onOpenDesk: (() -> Void)?
    let onOpenBoard: (() -> Void)?
    let onOpenDeals: (() -> Void)?
    let onOpenOffice: (() -> Void)?
    let onOpenTraining: (() -> Void)?
    @State private var section: CreatorCommunitySection
    @State private var bucket: CreatorFriendBucket = .incoming
    @State private var showingAllFriends = false
    @State private var friendNoticeResult: (route: CreatorFriendNoticeRoute, ownerID: UUID, connection: CreatorFriendConnection?)?
    @State private var connections: [CreatorFriendConnection] = []
    @State private var loadedBucket: CreatorFriendBucket?
    @State private var nextCursor: CreatorFriendCursor?
    @State private var loadingMore = false
    @State private var blocked: [CreatorBlockedProfile] = []
    @State private var blockedFailed = false
    @State private var blockedGeneration = 0
    @State private var results: [CreatorFriendProfile] = []
    @State private var handle = ""
    @FocusState private var searchFieldFocused: Bool
    @State private var searchFeedback: String?
    @State private var canRetrySearch = false
    @State private var loading = true
    @State private var failed = false
    @State private var searching = false
    @State private var searchGeneration = 0
    @State private var busy = false
    @State private var notice: String?
    @State private var noticeRetry: CreatorCommunityRetry?
    @State private var pendingFriendAction: CreatorFriendActionAttempt?
    @State private var actionStorageUnavailable = false
    @State private var authenticationUncertain = false
    @State private var userID: UUID?
    @State private var signedOut = false
    @State private var generation = 0
    @State private var friendActionRequestID = UUID()

    private var dark: Bool { colorScheme == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var linkAccent: Color { CosignTheme.selectionAccent(isDark: dark) }
    private var loadedPageMatchesBucket: Bool {
        CreatorFriendListBucketPolicy.canPresentRows(
            loadedBucket: loadedBucket?.rawValue, selectedBucket: bucket.rawValue
        )
    }
    private var loadMoreFailed: Bool {
        if case .loadMore? = noticeRetry { return true }
        return false
    }

    private var shouldRunFriendListRefresh: Bool {
        scenePhase == .active && section == .friends && userID != nil && !signedOut
    }

    init(initialCircleInvitationID: UUID? = nil,
         initialCircleID: UUID? = nil,
         initialCircleChannelID: UUID? = nil,
         initialCircleMessageID: UUID? = nil,
         initialCircleMentionNoticeID: UUID? = nil,
         initialJoinRequestNoticeID: UUID? = nil,
         initialFriendNotice: CreatorFriendNoticeRoute? = nil,
         showCirclesInitially: Bool = false,
         onOpenDesk: (() -> Void)? = nil,
         onOpenBoard: (() -> Void)? = nil,
         onOpenDeals: (() -> Void)? = nil,
         onOpenOffice: (() -> Void)? = nil,
         onOpenTraining: (() -> Void)? = nil) {
        self.initialCircleInvitationID = initialCircleInvitationID
        self.initialCircleID = initialCircleID
        self.initialCircleChannelID = initialCircleChannelID
        self.initialCircleMessageID = initialCircleMessageID
        self.initialCircleMentionNoticeID = initialCircleMentionNoticeID
        self.initialJoinRequestNoticeID = initialJoinRequestNoticeID
        self.initialFriendNotice = initialFriendNotice
        self.onOpenDesk = onOpenDesk
        self.onOpenBoard = onOpenBoard
        self.onOpenDeals = onOpenDeals
        self.onOpenOffice = onOpenOffice
        self.onOpenTraining = onOpenTraining
        _section = State(initialValue: (showCirclesInitially || initialCircleInvitationID != nil || initialCircleID != nil)
            && CreatorCirclesAvailability.ready ? .circles : .friends)
        _bucket = State(initialValue: initialFriendNotice.flatMap { CreatorFriendBucket(rawValue: $0.bucket) } ?? .incoming)
    }

    private var hasWorkspaceNavigation: Bool { onOpenDesk != nil }

    private var activeFriendNotice: CreatorFriendNoticeRoute? {
        showingAllFriends ? nil : initialFriendNotice
    }

    private var visibleFriendNoticeConnection: CreatorFriendConnection? {
        guard let result = friendNoticeResult, result.route == activeFriendNotice, scenePhase == .active,
              CreatorFriendListOwnerPolicy.accepts(
                expectedOwnerID: result.ownerID, displayedOwnerID: userID,
                authenticatedOwnerID: try? CreatorFriendsService.currentOwnerID()
              ) else { return nil }
        return result.connection
    }

    private var initialCircleRouteKey: String {
        [initialCircleInvitationID, initialCircleID, initialCircleChannelID,
         initialCircleMessageID, initialCircleMentionNoticeID, initialJoinRequestNoticeID]
            .map { $0?.uuidString.lowercased() ?? "" }
            .joined(separator: ":")
    }

    private var navigationColumns: [GridItem] {
        Array(repeating: GridItem(.flexible(minimum: 0), spacing: 6), count: 3)
    }

    private var navigationBar: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                LazyVGrid(columns: navigationColumns, spacing: 6) {
                    workspaceNavItem("Desk", icon: "desk", action: onOpenDesk, accessibilityGrid: true)
                    workspaceNavItem("Board", icon: "board", action: onOpenBoard, accessibilityGrid: true)
                    navItem("Community", icon: "community", selected: true, accessibilityGrid: true)
                    workspaceNavItem("Deals", icon: "deals", action: onOpenDeals, accessibilityGrid: true)
                    CreatorTrainingLockedNavigationItem(isDark: dark, onSelect: onOpenTraining ?? {}, accessibilityGrid: true)
                    workspaceNavItem("Office", icon: "office", action: onOpenOffice, accessibilityGrid: true)
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Creator destinations")
            } else {
                HStack(spacing: 0) {
                    workspaceNavItem("Desk", icon: "desk", action: onOpenDesk)
                    workspaceNavItem("Board", icon: "board", action: onOpenBoard)
                    navItem("Community", icon: "community", selected: true)
                    workspaceNavItem("Deals", icon: "deals", action: onOpenDeals)
                    CreatorTrainingLockedNavigationItem(isDark: dark, onSelect: onOpenTraining ?? {})
                    workspaceNavItem("Office", icon: "office", action: onOpenOffice)
                }
            }
        }
        .cosignFloatingNavigationSurface(isDark: dark)
    }

    @ViewBuilder private func workspaceNavItem(_ title: String, icon: String,
                                                action: (() -> Void)?,
                                                accessibilityGrid: Bool = false) -> some View {
        if let action {
            Button(action: action) {
                navItem(title, icon: icon, accessibilityGrid: accessibilityGrid)
            }
            .buttonStyle(.plain)
        } else {
            navItem(title, icon: icon, disabled: true, accessibilityGrid: accessibilityGrid)
        }
    }

    private func navItem(_ title: String, icon: String, selected: Bool = false,
                         disabled: Bool = false, accessibilityGrid: Bool = false) -> some View {
        CosignWorkspaceNavigationTab(title: title, glyph: icon, selected: selected, disabled: disabled,
                                     isDark: dark, accessibilityGrid: accessibilityGrid)
    }

    private var friendsContent: some View {
        VStack(alignment: .leading, spacing: 13) {
            if initialCircleInvitationID != nil && !CreatorCirclesAvailability.ready {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "info.circle.fill")
                        .foregroundStyle(linkAccent)
                        .accessibilityHidden(true)
                    Text("Circle invite unavailable. Check Notifications for updates.")
                        .font(.footnote).foregroundStyle(muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(CosignTheme.cardPadding)
                    .creatorCommunitySurface(isDark: dark, radius: CosignTheme.cardRadius)
                    .accessibilityElement(children: .combine)
                    .accessibilityFocused($unavailableInvitationFocused)
                    .accessibilityAddTraits(.updatesFrequently)
            }
            if initialCircleID != nil && !CreatorCirclesAvailability.ready {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "info.circle.fill")
                        .foregroundStyle(linkAccent)
                        .accessibilityHidden(true)
                    Text(initialJoinRequestNoticeID == nil
                         ? "Circle message unavailable. Check Notifications for updates."
                         : "Circle join request unavailable in this build.")
                        .font(.footnote).foregroundStyle(muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(CosignTheme.cardPadding)
                .creatorCommunitySurface(isDark: dark, radius: CosignTheme.cardRadius)
                .accessibilityElement(children: .combine)
            }
            if signedOut {
                signedOutCommunityCard
            } else {
                searchCard
                if let searchFeedback {
                    statusCard(searchFeedback, retry: canRetrySearch ? .search : nil)
                }
                if !results.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Search results").font(.subheadline.weight(.semibold)).foregroundStyle(muted)
                        ForEach(results) { profile in
                            searchResult(profile, showsDivider: profile.id != results.last?.id)
                        }
                    }
                }
                friendList
                if let pendingFriendAction {
                    statusCard(pendingFriendAction.retryLabel, retry: .friendAction)
                } else if let notice, !loadMoreFailed, !authenticationUncertain {
                    statusCard(notice, retry: noticeRetry)
                } else if actionStorageUnavailable {
                    statusCard("A saved friend action could not be checked. Retry before sending another action.", retry: .refreshList)
                }
                safetyCard
            }
        }
    }

    private var signedOutCommunityCard: some View {
        VStack(alignment: .leading, spacing: 7) {
            Label("Sign in to use Community.", systemImage: "lock.fill")
                .font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                .accessibilityAddTraits(.isHeader)
            Text("Search, friend requests, and private conversations are available after you sign in.")
                .font(.footnote).foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .creatorCommunitySurface(isDark: dark, radius: CosignTheme.cardRadius)
        .accessibilityElement(children: .combine)
    }

    private var friendNoticeContent: some View {
        VStack(alignment: .leading, spacing: 13) {
            if signedOut {
                signedOutCommunityCard
            } else if failed || authenticationUncertain {
                statusCard("This notification couldn’t load.", retry: .refreshList)
            } else if let connection = visibleFriendNoticeConnection {
                connectionRow(connection)
                    .padding(.horizontal, 14)
                    .creatorCommunitySurface(isDark: dark, radius: CosignTheme.cardRadius)
                    .accessibilityIdentifier("creator-friend-notice.connection")
            } else if loading {
                ProgressView("Checking this notification…")
            } else {
                statusCard("This notification no longer opens an active friend connection.", retry: nil)
            }
            if let pendingFriendAction {
                if let connection = visibleFriendNoticeConnection,
                   pendingFriendAction.connectionID == connection.connection_id,
                   pendingFriendAction.expectedVersion == connection.version {
                    statusCard(pendingFriendAction.retryLabel, retry: .friendAction)
                } else {
                    statusCard("View all friends to recover your saved action.", retry: nil)
                }
            } else if let notice, !authenticationUncertain {
                statusCard(notice, retry: noticeRetry)
            }
            Button("View all friends") {
                showingAllFriends = true
                friendNoticeResult = nil
                Task { await refresh() }
            }
            .buttonStyle(.bordered)
            .frame(minHeight: 44)
            .disabled(busy)
        }
    }

    var body: some View {
        if CosignBackend.isProduction && !CosignBackend.creatorCommunityEnabled(.friends) {
            ContentUnavailableView("Community unavailable", systemImage: "person.2")
        } else {
            communityContent
        }
    }

    private var communityContent: some View {
        ScrollViewReader { scrollProxy in
            ZStack {
                (dark ? CosignTheme.darkCanvas : CosignTheme.canvas).ignoresSafeArea()
                RadialGradient(
                    colors: [(dark ? CosignTheme.darkAppearanceAccent : CosignTheme.lavenderWash).opacity(dark ? 0.18 : 0.72), .clear],
                    center: .topTrailing,
                    startRadius: 12,
                    endRadius: 460
                )
                .ignoresSafeArea()
                RadialGradient(
                    colors: [(dark ? CosignTheme.darkAppearanceAccent : CosignTheme.lavenderWash).opacity(dark ? 0.08 : 0.25), .clear],
                    center: .bottomLeading,
                    startRadius: 0,
                    endRadius: 340
                )
                .ignoresSafeArea()
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        if activeFriendNotice == nil && CreatorCirclesAvailability.ready {
                            sectionSwitcher
                        }
                        CosignWorkspacePageHeading(
                            title: activeFriendNotice.map { $0.bucket == "incoming" ? "Friend request" : "Friend request accepted" }
                                ?? (section == .friends ? "Friends" : "Circles"),
                            detail: nil,
                            isDark: dark
                        )
                        if activeFriendNotice != nil {
                            friendNoticeContent
                        } else if CreatorCirclesAvailability.ready {
                            ZStack(alignment: .top) {
                                CreatorCirclesPanel(
                                    isVisible: section == .circles,
                                    initialInvitationID: initialCircleInvitationID,
                                    initialCircleID: initialCircleID,
                                    initialChannelID: initialCircleChannelID,
                                    initialMessageID: initialCircleMessageID,
                                    initialMentionNoticeID: initialCircleMentionNoticeID,
                                    initialJoinRequestNoticeID: initialJoinRequestNoticeID,
                                    onInvitationLocated: { invitationID in
                                        if reduceMotion {
                                            scrollProxy.scrollTo(invitationID, anchor: .center)
                                        } else {
                                            withAnimation(.easeInOut(duration: 0.25)) {
                                                scrollProxy.scrollTo(invitationID, anchor: .center)
                                            }
                                        }
                                    },
                                    onMessageLocated: { messageID in
                                        Task { @MainActor in
                                            // Let the newly loaded message row enter the
                                            // ScrollView before asking the proxy to locate it.
                                            await Task.yield()
                                            guard initialCircleMessageID == messageID else { return }
                                            if reduceMotion {
                                                scrollProxy.scrollTo(messageID, anchor: .center)
                                            } else {
                                                withAnimation(.easeInOut(duration: 0.25)) {
                                                    scrollProxy.scrollTo(messageID, anchor: .center)
                                                }
                                            }
                                        }
                                    }
                                )
                                .opacity(section == .circles ? 1 : 0)
                                .offset(x: section == .circles ? 0 : 10)
                                .frame(maxWidth: .infinity)
                                .frame(height: section == .circles ? nil : 0)
                                .clipped()
                                .allowsHitTesting(section == .circles)
                                .accessibilityHidden(section != .circles)
                                if section == .friends {
                                    friendsContent
                                        .transition(.opacity.combined(with: .offset(x: -10)))
                                }
                            }
                            .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: section)
                        } else {
                            friendsContent
                        }
                    }
                    .frame(maxWidth: CosignTheme.workspaceContentMaxWidth, alignment: .leading)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, CosignTheme.mobileContentInset).padding(.top, 20).padding(.bottom, 30)
                }
                .accessibilityIdentifier("creator-community-scroll")
                .refreshable {
                    guard section == .friends, !busy, !searching else { return }
                    await refresh()
                }
            }
            .navigationTitle("Community")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(hasWorkspaceNavigation ? .hidden : .visible, for: .navigationBar)
            .onAppear {
                if let analyticsOwnerID = ProductAnalyticsService.currentAuthenticatedActorID {
                    Task { await ProductAnalyticsService.recordPageView(.creatorCommunity, expectedActorID: analyticsOwnerID) }
                }
                if initialCircleInvitationID != nil && !CreatorCirclesAvailability.ready {
                    unavailableInvitationFocused = true
                }
                if section == .friends { Task { await refresh() } }
            }
            .onChange(of: initialCircleRouteKey) { _, _ in
                guard CreatorCirclesAvailability.ready,
                      initialCircleInvitationID != nil || initialCircleID != nil else { return }
                section = .circles
            }
            .onChange(of: initialFriendNotice) { _, route in
                showingAllFriends = false
                friendNoticeResult = nil
                if let route, let noticeBucket = CreatorFriendBucket(rawValue: route.bucket) {
                    bucket = noticeBucket
                    section = .friends
                }
                Task { await refresh() }
            }
            .task { await watchAuthChanges() }
            .task(id: shouldRunFriendListRefresh) {
                await refreshFriendListPeriodically()
            }
            .onChange(of: bucket) { _, _ in
                guard section == .friends else { return }
                connections = []
                nextCursor = nil
                loading = true
                failed = false
                notice = nil
                noticeRetry = nil
                Task { await refresh() }
            }
            .onChange(of: section) { _, next in
                if next == .friends { Task { await refresh() } }
            }
            .onChange(of: scenePhase) { _, phase in
                guard phase == .active, section == .friends, !busy, !searching, !loading else { return }
                Task { await refresh() }
            }
        }
    }

    private var searchCard: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) {
                searchField
                searchButton
            }
            VStack(spacing: 3) {
                searchField
                searchButton.frame(maxWidth: .infinity)
            }
        }
        .padding(5)
        .creatorCommunitySurface(isDark: dark, radius: 22)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Find a Creator")
    }

    private var sectionSwitcher: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 3))
            : AnyLayout(HStackLayout(spacing: 3))
        return layout {
            ForEach(CreatorCommunitySection.allCases) { item in
                let selected = section == item
                Button {
                    withAnimation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.82)) {
                        section = item
                    }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: item == .friends ? "person.2.fill" : "circle.grid.2x2.fill")
                            .font(.footnote.weight(.semibold))
                            .accessibilityHidden(true)
                        Text(item.title)
                            .font(.subheadline.weight(selected ? .semibold : .medium))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .foregroundStyle(selected ? (dark ? CosignTheme.darkInk : ink) : muted)
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .padding(.horizontal, 10)
                    .background {
                        if selected {
                            let shape = RoundedRectangle(cornerRadius: 13, style: .continuous)
                            shape.fill(CosignTheme.selectionSurface(isDark: dark))
                                .overlay {
                                    shape.strokeBorder(
                                        linkAccent.opacity(dark ? 0.48 : 0.22), lineWidth: 0.9
                                    )
                                }
                                .matchedGeometryEffect(id: "community-section-selection", in: communitySectionNamespace)
                        }
                    }
                    .contentShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(item.title)
                .accessibilityValue(selected ? "Selected" : "")
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier("creator-community-section-\(item.rawValue)")
            }
        }
        .padding(4)
        .creatorCommunityInsetSurface(isDark: dark, radius: 17)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Community section")
    }

    private var searchField: some View {
        HStack(spacing: 9) {
            Image(systemName: "at").font(.subheadline.weight(.semibold)).foregroundStyle(muted)
                .accessibilityHidden(true)
            TextField("Cosign username", text: $handle)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .onSubmit { Task { await search() } }
                .focused($searchFieldFocused)
                .onChange(of: handle) { _, _ in
                    searchGeneration += 1
                    searching = false
                    results = []
                    searchFeedback = nil
                    canRetrySearch = false
                }
                .disabled(authenticationUncertain || signedOut || userID == nil)
                .accessibilityLabel("Cosign username")
            if !handle.isEmpty {
                Button {
                    handle = ""
                    searchFieldFocused = true
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(muted)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear username")
            }
        }
        .padding(.leading, 12)
        .frame(minHeight: 48)
    }

    private var searchButton: some View {
        Button { Task { await search() } } label: {
            HStack(spacing: 8) {
                if searching {
                    ProgressView().tint(dark ? CosignTheme.darkInk : ink)
                        .accessibilityHidden(true)
                }
                Text(searching ? "Searching" : "Search")
                    .font(.subheadline.weight(.semibold))
            }
            .frame(minWidth: 76, minHeight: 44)
            .padding(.horizontal, 5)
        }
        .buttonStyle(.plain)
        .foregroundStyle(dark ? CosignTheme.darkAppearanceAccent : CosignTheme.appearanceAccent)
        .background(dark ? CosignTheme.darkSurface : CosignTheme.surface, in: Capsule())
        .overlay(Capsule().strokeBorder(
            dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder,
            lineWidth: 1
        ))
        .disabled(searching || busy || authenticationUncertain || signedOut || userID == nil)
        .accessibilityLabel(searching ? "Searching creators" : "Search creators")
        .accessibilityHint(signedOut
            ? "Sign in to search by exact Cosign username"
            : authenticationUncertain
                ? "Refresh Community before searching"
                : userID == nil
                    ? "Wait for account access to finish loading"
                    : "Searches by exact Cosign username")
    }

    @ViewBuilder private var friendBucketSwitcher: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(spacing: 4) {
                    ForEach(CreatorFriendBucket.allCases) { item in
                        friendBucketButton(item, expanded: true)
                    }
                }
            } else {
                HStack(spacing: 4) {
                    ForEach(CreatorFriendBucket.allCases) { item in
                        friendBucketButton(item, expanded: false)
                    }
                }
            }
        }
        .padding(4)
        .creatorCommunityInsetSurface(isDark: dark, radius: 17)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Friend list category")
    }

    private func friendBucketButton(_ item: CreatorFriendBucket, expanded: Bool) -> some View {
        let selected = bucket == item
        return Button {
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.16)) {
                bucket = item
            }
        } label: {
            Text(item.title)
                .font(.subheadline.weight(selected ? .semibold : .medium))
                .lineLimit(expanded ? 1 : nil)
                .minimumScaleFactor(expanded ? 0.85 : 1)
                .foregroundStyle(selected
                    ? (dark ? CosignTheme.darkInk : ink)
                    : muted)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: expanded ? .leading : .center)
                .padding(.horizontal, expanded ? 14 : 0)
                .background {
                    if selected {
                        Capsule()
                            .fill(CosignTheme.selectionSurface(isDark: dark))
                            .overlay(Capsule().strokeBorder(
                                linkAccent.opacity(dark ? 0.48 : 0.22), lineWidth: 0.8
                            ))
                    }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var friendList: some View {
        VStack(alignment: .leading, spacing: 11) {
            friendBucketSwitcher
            if signedOut {
                Text("Sign in to use Community.")
                    .font(.subheadline).foregroundStyle(muted)
                    .frame(maxWidth: .infinity, minHeight: 62, alignment: .leading)
            } else if authenticationUncertain && (!loadedPageMatchesBucket || connections.isEmpty) {
                statusCard("Account access couldn’t be confirmed.", retry: .refreshList)
            } else if failed && (!loadedPageMatchesBucket || connections.isEmpty) {
                statusCard("Your \(bucket.title.lowercased()) could not load.", retry: .refreshList)
            } else if !loadedPageMatchesBucket || (loading && connections.isEmpty) {
                HStack(spacing: 10) { ProgressView().accessibilityHidden(true); Text("Loading your \(bucket.title.lowercased())…") }
                    .font(.subheadline).foregroundStyle(muted)
                    .frame(maxWidth: .infinity, minHeight: 62, alignment: .leading)
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.updatesFrequently)
            } else if connections.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    Text(emptyHeading).font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                    Text(emptyDetail).font(.footnote).foregroundStyle(muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 16)
                .accessibilityElement(children: .combine)
            } else {
                if authenticationUncertain {
                    Label("Account access couldn’t be confirmed. Showing the last loaded list.", systemImage: "wifi.slash")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(dark ? CosignTheme.darkWarningInk : CosignTheme.warningInk)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.updatesFrequently)
                    Button("Try again") { Task { await refresh() } }
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(linkAccent)
                        .frame(minHeight: 44, alignment: .leading)
                } else if failed {
                    Label("Couldn’t update the list. Showing the last results.", systemImage: "wifi.slash")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(dark ? CosignTheme.darkWarningInk : CosignTheme.warningInk)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.updatesFrequently)
                    Button("Try again") { Task { await refresh() } }
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(linkAccent)
                        .frame(minHeight: 44, alignment: .leading)
                }
                ForEach(connections) { connection in
                    VStack(spacing: 0) {
                        connectionRow(connection)
                        if connection.id != connections.last?.id {
                            Divider().overlay(muted.opacity(0.14)).padding(.leading, 56)
                        }
                    }
                    .id(connection.connection_id)
                }
                if nextCursor != nil {
                    Button {
                        Task { await loadMore() }
                    } label: {
                        HStack(spacing: 8) {
                            if loadingMore {
                                ProgressView().tint(linkAccent).accessibilityHidden(true)
                            }
                            Text(loadingMore ? "Loading…" : loadMoreFailed ? "Try again" : "Load more")
                        }
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(linkAccent)
                        .frame(maxWidth: .infinity, minHeight: 46)
                        .background(CosignTheme.selectionSurface(isDark: dark), in: Capsule())
                        .overlay(Capsule().strokeBorder(CosignTheme.controlBorder(isDark: dark), lineWidth: 1))
                    }
                    .disabled(loadingMore || busy || authenticationUncertain || signedOut || userID == nil)
                    .accessibilityHint(loadMoreFailed ? "Retries loading friend connections" : "Loads more friend connections")
                }
                if loadMoreFailed {
                    Label("More friends couldn’t load.", systemImage: "wifi.slash")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(dark ? CosignTheme.darkWarningInk : CosignTheme.warningInk)
                        .accessibilityAddTraits(.updatesFrequently)
                }
            }
        }
    }

    @ViewBuilder private var safetyCard: some View {
        if blocked.isEmpty && !blockedFailed {
            Label("Messaging is available to accepted friends.",
                  systemImage: "lock.fill")
                .font(.caption).foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 5).padding(.top, 5)
        } else {
            VStack(alignment: .leading, spacing: 9) {
                if blockedFailed {
                    HStack(alignment: .firstTextBaseline) {
                        Text("Blocked creators couldn’t load.")
                            .font(.footnote).foregroundStyle(muted)
                        Spacer(minLength: 8)
                        Button("Retry") { Task { await refreshBlocked() } }
                            .font(.footnote.weight(.semibold)).frame(minHeight: 44)
                    }
                }
                if !blocked.isEmpty {
                    Text("Blocked creators").font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                    ForEach(blocked) { person in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(person.display_name).font(.footnote.weight(.semibold)).foregroundStyle(ink)
                                Text("@\(person.handle)").font(.caption).foregroundStyle(muted)
                            }
                            Spacer()
                        Button("Unblock") {
                                Task { await perform(.safety("unblock", profileID: person.profile_id)) }
                            }
                                .font(.footnote.weight(.semibold)).frame(minHeight: 44)
                                .disabled(busy || pendingFriendAction != nil || authenticationUncertain)
                                .accessibilityLabel("Unblock \(person.display_name)")
                                .accessibilityHint("Allows \(person.display_name) to find and contact you again.")
                        }
                    }
                }
            }
            .padding(CosignTheme.cardPadding)
            .creatorCommunityInsetSurface(isDark: dark, radius: CosignTheme.cardRadius)
        }
    }

    private var emptyHeading: String {
        switch bucket {
        case .incoming: "No requests"
        case .sent: "No sent requests"
        case .friends: "No friends yet"
        }
    }

    private var emptyDetail: String {
        switch bucket {
        case .incoming: "Incoming friend requests appear here."
        case .sent: "Requests you send appear here."
        case .friends: "Search by username above to connect."
        }
    }

    @ViewBuilder private func searchResult(
        _ profile: CreatorFriendProfile, showsDivider: Bool
    ) -> some View {
        HStack(spacing: 10) {
            NavigationLink {
                CreatorFriendProfileView(profileID: profile.profile_id)
            } label: {
                HStack(spacing: 10) {
                    friendIdentity(profile)
                    Spacer(minLength: 2)
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.semibold)).foregroundStyle(muted.opacity(0.8))
                        .accessibilityHidden(true)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("View \(profile.display_name)’s profile")
            .accessibilityHint("Opens this Creator’s profile")

            if profile.friendship_state == "none" {
                Button("Add friend") {
                    Task { await perform(.request(profileID: profile.profile_id)) }
                }
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(linkAccent)
                    .frame(minHeight: 44)
                    .fixedSize(horizontal: true, vertical: false)
                    .accessibilityLabel("Add \(profile.display_name) as a friend")
                    .accessibilityHint("Sends a friend request to \(profile.display_name)")
            } else {
                Text(friendStateLabel(profile.friendship_state))
                    .font(.caption.weight(.medium)).foregroundStyle(muted)
                    .multilineTextAlignment(.trailing)
            }
        }
        .padding(.vertical, 10)
        .overlay(alignment: .bottom) {
            if showsDivider { Divider().overlay(muted.opacity(0.14)) }
        }
        .disabled(busy || pendingFriendAction != nil || authenticationUncertain)
    }

    @ViewBuilder private func connectionRow(_ item: CreatorFriendConnection) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    friendConnectionIdentity(item)
                        .fixedSize(horizontal: true, vertical: false)
                    Spacer(minLength: 4)
                    friendConnectionProfileLink(item)
                }

                VStack(alignment: .leading, spacing: 8) {
                    friendConnectionIdentity(item)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    friendConnectionProfileLink(item)
                }
            }
            if item.direction == "incoming" {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 9) {
                        declineRequestButton(item)
                        acceptRequestButton(item)
                    }
                    VStack(spacing: 7) {
                        acceptRequestButton(item)
                        declineRequestButton(item)
                    }
                }
            } else if item.direction == "sent" {
                Button("Cancel request") {
                    Task {
                        await perform(.transition(profileID: item.profile_id,
                            connectionID: item.connection_id, action: "cancel", version: item.version))
                    }
                }
                    .font(.footnote.weight(.medium)).foregroundStyle(muted)
                    .frame(minHeight: 44, alignment: .leading)
                    .accessibilityLabel("Cancel friend request to \(item.display_name)")
                    .accessibilityHint("Cancels the request you sent to \(item.display_name)")
            } else {
                NavigationLink {
                    CreatorFriendConversationView(profileID: item.profile_id)
                } label: {
                    Text("Message")
                        .font(.footnote.weight(.semibold)).foregroundStyle(linkAccent)
                        .frame(minHeight: 44, alignment: .leading)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Message \(item.display_name)")
                .accessibilityHint("Message \(item.display_name)")
            }
        }
        .padding(.vertical, 11)
        .disabled(busy || pendingFriendAction != nil)
    }

    private func friendConnectionIdentity(_ item: CreatorFriendConnection) -> some View {
        HStack(spacing: 10) {
            CreatorFriendAvatar(
                name: item.display_name, profileID: item.profile_id,
                avatarPath: item.avatar_path, size: 44
            )
            VStack(alignment: .leading, spacing: 3) {
                Text(item.display_name)
                    .font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                    .fixedSize(horizontal: false, vertical: true)
                Text("@\(item.handle)")
                    .font(.caption).foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func friendConnectionProfileLink(_ item: CreatorFriendConnection) -> some View {
        NavigationLink {
            CreatorFriendProfileView(profileID: item.profile_id)
        } label: {
            HStack(spacing: 4) {
                Text("Profile").font(.caption.weight(.semibold))
                Image(systemName: "chevron.right").font(.caption2.weight(.bold))
                    .accessibilityHidden(true)
            }
            .foregroundStyle(linkAccent)
            .frame(minWidth: 60, minHeight: 44)
            .contentShape(Rectangle())
        }
        .accessibilityLabel("View \(item.display_name)’s profile")
    }

    private func declineRequestButton(_ item: CreatorFriendConnection) -> some View {
        Button("Decline") {
            Task {
                await perform(.transition(profileID: item.profile_id,
                    connectionID: item.connection_id, action: "decline", version: item.version))
            }
        }
        .buttonStyle(.bordered).frame(maxWidth: .infinity, minHeight: 46)
        .accessibilityLabel("Decline \(item.display_name)’s friend request")
        .accessibilityHint("Declines the incoming friend request from \(item.display_name)")
    }

    private func acceptRequestButton(_ item: CreatorFriendConnection) -> some View {
        Button("Accept request") {
            Task {
                await perform(.transition(profileID: item.profile_id,
                    connectionID: item.connection_id, action: "accept", version: item.version))
            }
        }
        .buttonStyle(.borderedProminent)
        .tint(dark ? CosignTheme.darkAppearanceAccent : CosignTheme.purple)
        .frame(maxWidth: .infinity, minHeight: 46)
        .accessibilityLabel("Accept \(item.display_name)’s friend request")
        .accessibilityHint("Accepts the incoming friend request from \(item.display_name)")
    }

    private func friendIdentity(_ profile: CreatorFriendProfile) -> some View {
        HStack(spacing: 10) {
            CreatorFriendAvatar(
                name: profile.display_name, profileID: profile.profile_id,
                avatarPath: profile.avatar_path, size: 44
            )
            VStack(alignment: .leading, spacing: 3) {
                Text(profile.display_name).font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                Text("@\(profile.handle)").font(.caption).foregroundStyle(muted)
            }
        }
    }

    private func statusCard(_ message: String, retry: CreatorCommunityRetry?) -> some View {
        HStack(alignment: .center, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 9) {
                if case .some = retry {
                    Image(systemName: "exclamationmark.circle.fill")
                        .foregroundStyle(dark ? CosignTheme.darkWarningInk : CosignTheme.warningInk)
                        .accessibilityHidden(true)
                } else {
                    Image(systemName: "info.circle.fill")
                        .foregroundStyle(linkAccent)
                        .accessibilityHidden(true)
                }
                Text(message).font(.footnote).foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.updatesFrequently)
            }
            if let retry {
                Button(retry.title) { Task { await retryNotice(retry) } }
                    .buttonStyle(.plain)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(linkAccent)
                    .padding(.horizontal, 9)
                    .frame(minHeight: 44)
                    .disabled(busy || loading || loadingMore || searching)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 13)
        .padding(.vertical, 10)
        .creatorCommunityInsetSurface(isDark: dark, radius: 18)
        .accessibilityElement(children: .contain)
    }

    private func friendStateLabel(_ state: String) -> String {
        switch state {
        case "friends": "Already friends"
        case "incoming_pending": "Request waiting for you"
        case "outgoing_pending": "Request sent"
        default: "Creator"
        }
    }

    @MainActor private func search() async {
        guard !searching && !busy && !authenticationUncertain else { return }
        guard !signedOut, let expectedOwnerID = userID else {
            results = []
            searchFeedback = signedOut
                ? "Sign in to search for Creators."
                : "Account access is still loading. Try searching again in a moment."
            canRetrySearch = false
            return
        }
        let query = handle.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "@"))
        guard !query.isEmpty else {
            results = []
            searchFeedback = "Enter a Cosign username."
            canRetrySearch = false
            return
        }
        guard query.unicodeScalars.count <= 80,
              !query.contains(where: { $0.isWhitespace || $0.isNewline }) else {
            results = []
            searchFeedback = "Use one username with no spaces (up to 80 characters)."
            canRetrySearch = false
            return
        }
        searchFieldFocused = false
        searchGeneration += 1
        let request = searchGeneration
        searching = true
        searchFeedback = nil
        canRetrySearch = false
        results = []
        do {
            let found = try await CreatorFriendsService.search(
                query, expectedOwnerID: expectedOwnerID)
            guard request == searchGeneration else { return }
            let responseOwnerID = try? CreatorFriendsService.currentOwnerID()
            guard CreatorFriendSearchRequestContext.accepts(
                requestGeneration: request,
                currentGeneration: searchGeneration,
                requestOwnerID: expectedOwnerID,
                currentOwnerID: userID,
                authenticatedOwnerID: responseOwnerID
            ) else {
                guard request == searchGeneration else { return }
                results = []
                searchFeedback = "Search results couldn’t be tied to the current account. Refresh Community and try again."
                canRetrySearch = false
                await refresh()
                guard request == searchGeneration else { return }
                searching = false
                return
            }
            results = found
            if results.isEmpty {
                searchFeedback = "No creator found for that username."
            }
        } catch {
            guard request == searchGeneration else { return }
            let responseOwnerID = try? CreatorFriendsService.currentOwnerID()
            guard CreatorFriendSearchRequestContext.accepts(
                requestGeneration: request,
                currentGeneration: searchGeneration,
                requestOwnerID: expectedOwnerID,
                currentOwnerID: userID,
                authenticatedOwnerID: responseOwnerID
            ) else {
                guard request == searchGeneration else { return }
                results = []
                searchFeedback = "Search results couldn’t be tied to the current account. Refresh Community and try again."
                canRetrySearch = false
                await refresh()
                guard request == searchGeneration else { return }
                searching = false
                return
            }
            searchFeedback = "Search couldn’t load. Try again."
            canRetrySearch = true
        }
        guard request == searchGeneration else { return }
        searching = false
    }

    @MainActor private func retryNotice(_ action: CreatorCommunityRetry) async {
        notice = nil
        noticeRetry = nil
        switch action {
        case .refreshList: await refresh()
        case .search: searchFeedback = nil; await search()
        case .loadMore: await loadMore()
        case .friendAction:
            guard let pendingFriendAction else { await refresh(); return }
            await perform(pendingFriendAction)
        }
    }

    @MainActor private func perform(_ attempt: CreatorFriendActionAttempt) async {
        guard !busy && !authenticationUncertain && !signedOut,
              let expectedOwnerID = userID else { return }
        let requestGeneration = generation
        let requestID = UUID()
        friendActionRequestID = requestID
        busy = true
        defer {
            if friendActionRequestID == requestID { busy = false }
        }
        let actorID: UUID
        do {
            actorID = try CreatorFriendsService.currentOwnerID()
        } catch {
            guard requestID == friendActionRequestID,
                  requestGeneration == generation, userID == expectedOwnerID else { return }
            let observedOwnerID = try? CosignBackend.client.auth.currentSession?.user.id
            if observedOwnerID != expectedOwnerID {
                await reconcileAccountAfterOwnerCheck(
                    expectedOwnerID: expectedOwnerID, observedOwnerID: observedOwnerID
                )
                return
            }
            notice = "Account access couldn’t be confirmed. Retry before using Community."
            noticeRetry = .refreshList
            return
        }
        guard requestID == friendActionRequestID,
              requestGeneration == generation else { return }
        guard actorID == expectedOwnerID,
              CreatorFriendMutationOwnerPolicy.mayDispatch(
                expectedOwnerID: expectedOwnerID, activeOwnerID: userID
              ) else {
            await reconcileAccountAfterOwnerCheck(
                expectedOwnerID: expectedOwnerID, observedOwnerID: actorID
            )
            return
        }
        do {
            try CreatorFriendActionAttemptStore.save(attempt, userID: expectedOwnerID)
        } catch CreatorFriendActionAttemptStoreError.anotherActionIsPending {
            guard requestID == friendActionRequestID,
                  requestGeneration == generation, userID == expectedOwnerID else { return }
            do {
                pendingFriendAction = try CreatorFriendActionAttemptStore.load(userID: expectedOwnerID)
                actionStorageUnavailable = false
            } catch {
                actionStorageUnavailable = true
            }
            notice = "Retry the saved friend action before starting another."
            noticeRetry = pendingFriendAction == nil ? .refreshList : .friendAction
            return
        } catch {
            guard requestID == friendActionRequestID,
                  requestGeneration == generation, userID == expectedOwnerID else { return }
            notice = "This device could not securely save the retry, so nothing was sent."
            noticeRetry = nil
            return
        }
        notice = nil
        noticeRetry = nil
        searchFeedback = nil
        pendingFriendAction = attempt
        actionStorageUnavailable = false
        do {
            try await attempt.perform(expectedOwnerID: expectedOwnerID)
            guard await isCurrentCommunityActionRequest(
                requestID, ownerID: expectedOwnerID, generation: requestGeneration
            ) else { return }
            do {
                try CreatorFriendActionAttemptStore.clear(userID: expectedOwnerID)
                pendingFriendAction = nil
            } catch {
                notice = "Action confirmed. Retry once to clear its saved confirmation."
                noticeRetry = .friendAction
                pendingFriendAction = attempt
            }
            results = []
            busy = false
            await refresh()
        } catch {
            guard await isCurrentCommunityActionRequest(
                requestID, ownerID: expectedOwnerID, generation: requestGeneration
            ) else { return }
            results = []
            notice = "Couldn’t confirm. Retry the same friend action."
            noticeRetry = .friendAction
            busy = false
            await refresh()
        }
    }

    @MainActor private func isCurrentCommunityActionRequest(
        _ requestID: UUID, ownerID: UUID, generation requestGeneration: Int
    ) async -> Bool {
        guard requestID == friendActionRequestID,
              requestGeneration == generation,
              userID == ownerID,
              !signedOut,
              CreatorFriendMutationOwnerPolicy.mayDispatch(
                expectedOwnerID: ownerID, activeOwnerID: userID
              ) else { return false }
        let authenticatedOwnerID = try? CreatorFriendsService.currentOwnerID()
        guard requestID == friendActionRequestID,
              requestGeneration == generation,
              userID == ownerID else { return false }
        guard CreatorFriendListOwnerPolicy.accepts(
            expectedOwnerID: ownerID,
            displayedOwnerID: userID,
            authenticatedOwnerID: authenticatedOwnerID
        ) else {
            await reconcileAccountAfterOwnerCheck(
                expectedOwnerID: ownerID, observedOwnerID: authenticatedOwnerID
            )
            return false
        }
        return true
    }

    @MainActor private func refresh() async {
        let requestedBucket = bucket
        generation += 1
        let request = generation
        loading = connections.isEmpty
        loadingMore = false
        failed = false
        if noticeRetry == .refreshList {
            notice = nil
            noticeRetry = nil
        }
        defer {
            if request == generation {
                loading = false
            }
        }
        let actorID: UUID
        do {
            actorID = try CreatorFriendsService.currentOwnerID()
            guard CreatorFriendListBucketPolicy.canCommitPage(
                requestedBucket: requestedBucket.rawValue,
                selectedBucket: bucket.rawValue,
                requestGeneration: request,
                currentGeneration: generation
            ) else { return }
            if userID != actorID {
                resetAccountScopedCommunityData()
                userID = actorID
                loading = true
            }
            userID = actorID
            signedOut = false
            authenticationUncertain = false
            pendingFriendAction = try CreatorFriendActionAttemptStore.load(userID: actorID)
            actionStorageUnavailable = false
            if let pendingFriendAction {
                notice = pendingFriendAction.retryLabel
                noticeRetry = .friendAction
            } else if noticeRetry == .friendAction {
                notice = nil
                noticeRetry = nil
            }
            if activeFriendNotice == nil {
                blockedGeneration += 1
                let blockedRequest = blockedGeneration
                Task { await loadBlocked(request: blockedRequest, expectedOwnerID: actorID) }
            }
        } catch {
            guard CreatorFriendListBucketPolicy.canCommitPage(
                requestedBucket: requestedBucket.rawValue,
                selectedBucket: bucket.rawValue,
                requestGeneration: request,
                currentGeneration: generation
            ) else { return }
            let sessionUserID = try? CosignBackend.client.auth.currentSession?.user.id
            if sessionUserID == nil || userID != sessionUserID {
                resetAccountScopedCommunityData()
            }
            userID = sessionUserID
            signedOut = sessionUserID == nil
            if signedOut {
                failed = false
                notice = nil
                noticeRetry = nil
                return
            }
            signedOut = false
            authenticationUncertain = true
            failed = true
            notice = "Account access couldn’t be confirmed. Retry before using Community."
            noticeRetry = .refreshList
            return
        }
        if let route = activeFriendNotice {
            await refreshFriendNotice(route, request: request, expectedOwnerID: actorID)
            return
        }
        let friends: CreatorFriendPage
        do {
            friends = try await CreatorFriendsService.page(
                bucket: requestedBucket.rawValue, expectedOwnerID: actorID)
        } catch {
            guard CreatorFriendListBucketPolicy.canCommitPage(
                requestedBucket: requestedBucket.rawValue,
                selectedBucket: bucket.rawValue,
                requestGeneration: request,
                currentGeneration: generation
            ) else { return }
            let responseOwnerID = try? CreatorFriendsService.currentOwnerID()
            guard CreatorFriendListBucketPolicy.canCommitPage(
                requestedBucket: requestedBucket.rawValue,
                selectedBucket: bucket.rawValue,
                requestGeneration: request,
                currentGeneration: generation
            ) else { return }
            guard CreatorFriendListOwnerPolicy.accepts(
                expectedOwnerID: actorID,
                displayedOwnerID: userID,
                authenticatedOwnerID: responseOwnerID
            ) else {
                await reconcileAccountAfterOwnerCheck(
                    expectedOwnerID: actorID, observedOwnerID: responseOwnerID
                )
                return
            }
            failed = true
            return
        }

        guard CreatorFriendListBucketPolicy.canCommitPage(
            requestedBucket: requestedBucket.rawValue,
            selectedBucket: bucket.rawValue,
            requestGeneration: request,
            currentGeneration: generation
        ) else { return }
        let responseOwnerID = try? CreatorFriendsService.currentOwnerID()
        guard CreatorFriendListBucketPolicy.canCommitPage(
            requestedBucket: requestedBucket.rawValue,
            selectedBucket: bucket.rawValue,
            requestGeneration: request,
            currentGeneration: generation
        ) else { return }
        guard CreatorFriendListOwnerPolicy.accepts(
            expectedOwnerID: actorID,
            displayedOwnerID: userID,
            authenticatedOwnerID: responseOwnerID
        ) else {
            await reconcileAccountAfterOwnerCheck(
                expectedOwnerID: actorID, observedOwnerID: responseOwnerID
            )
            return
        }
        connections = friends.connections
        loadedBucket = requestedBucket
        nextCursor = friends.nextCursor
        failed = false
    }

    @MainActor private func refreshFriendNotice(
        _ route: CreatorFriendNoticeRoute, request: Int, expectedOwnerID: UUID
    ) async {
        let connection: CreatorFriendConnection?
        let lookupFailed: Bool
        do {
            connection = try await CreatorFriendsService.notifiedConnection(route, expectedOwnerID: expectedOwnerID)
            lookupFailed = false
        } catch {
            connection = nil
            lookupFailed = true
        }
        guard !Task.isCancelled, request == generation, route == activeFriendNotice else { return }
        let responseOwnerID = try? CreatorFriendsService.currentOwnerID()
        guard CreatorFriendListOwnerPolicy.accepts(
            expectedOwnerID: expectedOwnerID, displayedOwnerID: userID, authenticatedOwnerID: responseOwnerID
        ) else {
            await reconcileAccountAfterOwnerCheck(expectedOwnerID: expectedOwnerID, observedOwnerID: responseOwnerID)
            return
        }
        friendNoticeResult = (route, expectedOwnerID, connection)
        failed = lookupFailed
    }

    @MainActor private func reconcileAccountAfterOwnerCheck(
        expectedOwnerID: UUID,
        observedOwnerID: UUID?
    ) async {
        guard userID == expectedOwnerID else { return }
        let sessionOwnerID = try? CosignBackend.client.auth.currentSession?.user.id
        let nextOwnerID = observedOwnerID ?? sessionOwnerID
        guard nextOwnerID != expectedOwnerID else {
            authenticationUncertain = true
            failed = true
            loading = false
            loadingMore = false
            notice = "Account access couldn’t be confirmed. Retry before using Community."
            noticeRetry = .refreshList
            return
        }

        generation += 1
        resetAccountScopedCommunityData()
        userID = nextOwnerID
        loading = nextOwnerID != nil
        signedOut = nextOwnerID == nil
        if nextOwnerID != nil {
            await refresh()
        } else {
            loading = false
        }
    }

    @MainActor private func resetAccountScopedCommunityData() {
        friendActionRequestID = UUID()
        busy = false
        searchGeneration += 1
        blockedGeneration += 1
        connections = []
        friendNoticeResult = nil
        loadedBucket = nil
        nextCursor = nil
        loadingMore = false
        blocked = []
        blockedFailed = false
        results = []
        handle = ""
        searchFeedback = nil
        canRetrySearch = false
        searching = false
        pendingFriendAction = nil
        actionStorageUnavailable = false
        authenticationUncertain = false
        notice = nil
        noticeRetry = nil
        failed = false
    }

    @MainActor private func watchAuthChanges() async {
        guard let client = try? CosignBackend.client else { return }
        for await (event, session) in client.auth.authStateChanges {
            guard !Task.isCancelled else { return }
            let nextUserID = session?.user.id
            if event == .initialSession {
                if userID == nil {
                    userID = nextUserID
                    signedOut = nextUserID == nil
                }
                continue
            }
            guard nextUserID != userID else { continue }

            generation += 1
            resetAccountScopedCommunityData()
            userID = nextUserID
            loading = nextUserID != nil
            signedOut = nextUserID == nil

            if nextUserID != nil { await refresh() }
        }
    }

    @MainActor private func refreshFriendListPeriodically() async {
        guard shouldRunFriendListRefresh else { return }
        while !Task.isCancelled {
            do {
                try await Task.sleep(
                    nanoseconds: CreatorFriendListRefreshPolicy.fallbackRefreshIntervalNanoseconds
                )
            } catch {
                return
            }
            guard CreatorFriendListRefreshPolicy.shouldRefresh(
                isSceneActive: scenePhase == .active,
                isCancelled: Task.isCancelled
            ), section == .friends, !signedOut, !busy, !searching, !loading,
                !loadingMore, !authenticationUncertain, nextCursor == nil else {
                continue
            }
            await refresh()
        }
    }

    @MainActor private func loadMore() async {
        guard let nextCursor, let expectedOwnerID = userID, !signedOut,
              !loadingMore, !loading, !busy, !authenticationUncertain else { return }
        let request = generation
        let requestedBucket = bucket
        notice = nil
        noticeRetry = nil
        loadingMore = true
        let initialOwnerID = try? CreatorFriendsService.currentOwnerID()
        guard request == generation, requestedBucket == bucket else { return }
        guard CreatorFriendListOwnerPolicy.accepts(
            expectedOwnerID: expectedOwnerID,
            displayedOwnerID: userID,
            authenticatedOwnerID: initialOwnerID
        ) else {
            await reconcileAccountAfterOwnerCheck(
                expectedOwnerID: expectedOwnerID, observedOwnerID: initialOwnerID
            )
            return
        }
        do {
            let page = try await CreatorFriendsService.page(
                bucket: requestedBucket.rawValue, expectedOwnerID: expectedOwnerID,
                before: nextCursor)
            guard request == generation, requestedBucket == bucket else { return }
            let responseOwnerID = try? CreatorFriendsService.currentOwnerID()
            guard request == generation, requestedBucket == bucket else { return }
            guard CreatorFriendListOwnerPolicy.accepts(
                expectedOwnerID: expectedOwnerID,
                displayedOwnerID: userID,
                authenticatedOwnerID: responseOwnerID
            ) else {
                await reconcileAccountAfterOwnerCheck(
                    expectedOwnerID: expectedOwnerID, observedOwnerID: responseOwnerID
                )
                return
            }
            let known = Set(connections.map(\.connection_id))
            connections += page.connections.filter { !known.contains($0.connection_id) }
            self.nextCursor = page.nextCursor
        } catch {
            guard request == generation, requestedBucket == bucket else { return }
            let responseOwnerID = try? CreatorFriendsService.currentOwnerID()
            guard request == generation, requestedBucket == bucket else { return }
            guard CreatorFriendListOwnerPolicy.accepts(
                expectedOwnerID: expectedOwnerID,
                displayedOwnerID: userID,
                authenticatedOwnerID: responseOwnerID
            ) else {
                await reconcileAccountAfterOwnerCheck(
                    expectedOwnerID: expectedOwnerID, observedOwnerID: responseOwnerID
                )
                return
            }
            notice = "More friends could not load. Try again."
            noticeRetry = .loadMore
        }
        if request == generation, requestedBucket == bucket {
            loadingMore = false
        }
    }

    @MainActor private func loadBlocked(request: Int, expectedOwnerID: UUID) async {
        guard request == blockedGeneration, userID == expectedOwnerID, !signedOut else { return }
        let initialOwnerID = try? CreatorFriendsService.currentOwnerID()
        guard request == blockedGeneration else { return }
        guard CreatorFriendListOwnerPolicy.accepts(
            expectedOwnerID: expectedOwnerID,
            displayedOwnerID: userID,
            authenticatedOwnerID: initialOwnerID
        ) else {
            await reconcileAccountAfterOwnerCheck(
                expectedOwnerID: expectedOwnerID, observedOwnerID: initialOwnerID
            )
            return
        }
        do {
            let rows = try await CreatorFriendsService.blocked(
                expectedOwnerID: expectedOwnerID)
            guard request == blockedGeneration else { return }
            let responseOwnerID = try? CreatorFriendsService.currentOwnerID()
            guard request == blockedGeneration else { return }
            guard CreatorFriendListOwnerPolicy.accepts(
                expectedOwnerID: expectedOwnerID,
                displayedOwnerID: userID,
                authenticatedOwnerID: responseOwnerID
            ) else {
                await reconcileAccountAfterOwnerCheck(
                    expectedOwnerID: expectedOwnerID, observedOwnerID: responseOwnerID
                )
                return
            }
            blocked = rows
            blockedFailed = false
        } catch {
            guard request == blockedGeneration else { return }
            let responseOwnerID = try? CreatorFriendsService.currentOwnerID()
            guard request == blockedGeneration else { return }
            guard CreatorFriendListOwnerPolicy.accepts(
                expectedOwnerID: expectedOwnerID,
                displayedOwnerID: userID,
                authenticatedOwnerID: responseOwnerID
            ) else {
                await reconcileAccountAfterOwnerCheck(
                    expectedOwnerID: expectedOwnerID, observedOwnerID: responseOwnerID
                )
                return
            }
            blockedFailed = true
        }
    }

    @MainActor private func refreshBlocked() async {
        guard let expectedOwnerID = userID, !signedOut else { return }
        blockedGeneration += 1
        await loadBlocked(request: blockedGeneration, expectedOwnerID: expectedOwnerID)
    }
}

private struct CreatorFriendAnalyticsAccessRow: View {
    let title: String
    let isEnabled: Bool
    let symbol: String
    let isDark: Bool

    private var ink: Color { isDark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { isDark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var accent: Color { CosignTheme.selectionAccent(isDark: isDark) }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.caption.weight(.bold))
                .foregroundStyle(isEnabled ? accent : muted)
                .frame(width: 30, height: 30)
                .background(
                    (isEnabled ? accent : muted).opacity(isDark ? 0.16 : 0.09),
                    in: Circle()
                )
                .accessibilityHidden(true)
            Text(title)
                .font(.footnote.weight(.medium))
                .foregroundStyle(ink)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Text(isEnabled ? "On" : "Off")
                .font(.caption.weight(.semibold))
                .foregroundStyle(isEnabled ? accent : muted)
                .padding(.horizontal, 9)
                .frame(minHeight: 28)
                .background(
                    (isEnabled ? accent : muted).opacity(isDark ? 0.15 : 0.08),
                    in: Capsule()
                )
        }
        .padding(.vertical, 7)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(isEnabled ? "On" : "Off")
    }
}

private struct CreatorFriendAnalyticsAccessMap: View {
    let friendName: String
    let sharing: CreatorFriendAnalyticsSharing
    let accessibilitySummary: String
    let isDark: Bool

    var body: some View {
        VStack(spacing: 0) {
            CreatorFriendAnalyticsAccessRow(
                title: "Your analytics to \(friendName)",
                isEnabled: sharing.shared_by_me,
                symbol: "arrow.right",
                isDark: isDark
            )
            Divider().overlay((isDark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder).opacity(0.72))
            CreatorFriendAnalyticsAccessRow(
                title: "Their analytics to you",
                isEnabled: sharing.shared_with_me,
                symbol: "arrow.left",
                isDark: isDark
            )
        }
        .padding(.horizontal, 12)
        .creatorCommunityInsetSurface(isDark: isDark, radius: 16)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Analytics sharing")
        .accessibilityValue(accessibilitySummary)
    }
}

private struct CreatorFriendPublicDetailsView: View {
    let profileID: UUID
    let handle: String

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var profile: PublishedProfile?
    @State private var loading = true
    @State private var failed = false
    @State private var requestID = UUID()

    private var dark: Bool { colorScheme == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var accent: Color { dark ? CosignTheme.darkAppearanceAccent : CosignTheme.appearanceAccent }

    var body: some View {
        Group {
            if loading {
                HStack(spacing: 10) {
                    ProgressView().tint(accent).accessibilityHidden(true)
                    Text("Loading public profile details…")
                        .font(.footnote.weight(.medium)).foregroundStyle(muted)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(18)
                .creatorCommunitySurface(isDark: dark, radius: CosignTheme.cardRadius)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Loading public Creator details")
            } else if failed {
                VStack(alignment: .leading, spacing: 9) {
                    Text("Public profile details couldn’t load.")
                        .font(.footnote.weight(.medium)).foregroundStyle(muted)
                    Button("Retry profile details") { Task { await refresh() } }
                        .font(.footnote.weight(.semibold)).frame(minHeight: 44)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(18)
                .creatorCommunitySurface(isDark: dark, radius: CosignTheme.cardRadius)
            } else if let profile, case .creator(let details) = profile.details {
                publicContent(profile, details: details)
            }
        }
        .task(id: handle) { await refresh() }
    }

    private func publicContent(_ profile: PublishedProfile, details: PublishedCreatorDetails) -> some View {
        let experience = PublishedProfileDisplayRules.text(details.experience)
        let niches = PublishedProfileDisplayRules.values(details.niches)
        let signature = PublishedProfileDisplayRules.values(details.creative_signature)
        let interests = PublishedProfileDisplayRules.values(details.campaign_types)
        let work = details.work_example_urls.compactMap {
            PublishedProfileDisplayRules.externalURL($0)
        }

        return VStack(alignment: .leading, spacing: 14) {
            Text("Public profile")
                .font(.headline).foregroundStyle(ink)
                .accessibilityAddTraits(.isHeader)
            if let experience {
                publicFact("Experience", value: experience)
            }
            if !niches.isEmpty {
                publicFact("Niches", value: niches.joined(separator: " · "))
            }
            if !signature.isEmpty {
                publicFact("Creative signature", value: signature.joined(separator: " · "))
            }
            if !interests.isEmpty {
                publicFact("Campaign interests", value: interests.joined(separator: " · "))
            }
            if !work.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Selected work").font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                    ForEach(Array(work.enumerated()), id: \.offset) { index, url in
                        Link(destination: url) {
                            Group {
                                if dynamicTypeSize.isAccessibilitySize {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("Work example \(index + 1)")
                                            .font(.footnote.weight(.semibold))
                                        Text(url.host ?? "Open")
                                            .font(.caption).foregroundStyle(muted)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                } else {
                                    HStack(spacing: 8) {
                                        Text("Work example \(index + 1)")
                                            .font(.footnote.weight(.semibold))
                                        Spacer(minLength: 8)
                                        Text(url.host ?? "Open")
                                            .font(.caption).foregroundStyle(muted)
                                            .fixedSize(horizontal: false, vertical: true)
                                        Image(systemName: "arrow.up.right")
                                            .font(.caption.weight(.semibold)).foregroundStyle(accent)
                                            .accessibilityHidden(true)
                                    }
                                }
                            }
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .foregroundStyle(ink)
                        .accessibilityLabel("Work example \(index + 1) on \(url.host ?? url.absoluteString), opens in browser")
                    }
                }
            }
            if !profile.featuredAccounts.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Featured accounts").font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                    ForEach(Array(profile.featuredAccounts.enumerated()), id: \.offset) { _, account in
                        Group {
                            if dynamicTypeSize.isAccessibilitySize {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(account.platformName)
                                        .font(.footnote.weight(.semibold)).foregroundStyle(ink)
                                    Text(account.display_handle ?? account.provider_display_name ?? "Featured")
                                        .font(.footnote).foregroundStyle(muted)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            } else {
                                HStack(spacing: 8) {
                                    Text(account.platformName).font(.footnote.weight(.semibold)).foregroundStyle(ink)
                                    Spacer(minLength: 8)
                                    Text(account.display_handle ?? account.provider_display_name ?? "Featured")
                                        .font(.footnote).foregroundStyle(muted)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, minHeight: dynamicTypeSize.isAccessibilitySize ? 44 : 36,
                               alignment: .leading)
                    }
                }
            } else if profile.featuredAccountsUnavailable {
                Text("Featured accounts couldn’t be confirmed.")
                    .font(.caption).foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if experience == nil && niches.isEmpty && signature.isEmpty && interests.isEmpty
                && work.isEmpty && profile.featuredAccounts.isEmpty {
                Text("No additional public details yet.")
                    .font(.footnote).foregroundStyle(muted)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .creatorCommunitySurface(isDark: dark, radius: CosignTheme.cardRadius)
    }

    private func publicFact(_ title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(muted)
            Text(value).font(.footnote).foregroundStyle(ink)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @MainActor private func refresh() async {
        let request = UUID()
        requestID = request
        loading = true
        failed = false
        do {
            guard let loaded = try await PublishedProfileService.load(handle: handle),
                  requestID == request,
                  loaded.identity.id == profileID,
                  loaded.identity.kind == .creator,
                  case .creator = loaded.details else {
                guard requestID == request else { return }
                profile = nil
                failed = true
                loading = false
                return
            }
            profile = loaded
        } catch {
            guard requestID == request else { return }
            profile = nil
            failed = true
        }
        if requestID == request { loading = false }
    }
}

struct CreatorFriendProfileView: View {
    let profileID: UUID

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var profile: CreatorFriendProfile?
    @State private var loading = true
    @State private var failed = false
    @State private var busy = false
    @State private var notice: String?
    @State private var confirmRemove = false
    @State private var confirmBlock = false
    @State private var showReport = false
    @State private var analyticsSharing: CreatorFriendAnalyticsSharing?
    @State private var analyticsSharingFailed = false
    @State private var analyticsShareBusy = false
    @State private var analyticsShareAttempt: CreatorFriendAnalyticsShareAttempt?
    @State private var analyticsShareNotice: String?
    @State private var userID: UUID?
    @State private var pendingFriendAction: CreatorFriendActionAttempt?
    @State private var actionStorageUnavailable = false
    @State private var anotherProfileActionPending = false
    @State private var signedOut = false
    @State private var refreshGeneration = 0

    private var dark: Bool { colorScheme == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var linkAccent: Color { CosignTheme.selectionAccent(isDark: dark) }

    var body: some View {
        ZStack {
            (dark ? CosignTheme.darkCanvas : CosignTheme.canvas).ignoresSafeArea()
            RadialGradient(
                colors: [(dark ? CosignTheme.darkAppearanceAccent : CosignTheme.lavenderWash).opacity(dark ? 0.16 : 0.64), .clear],
                center: .topTrailing,
                startRadius: 12,
                endRadius: 440
            )
            .ignoresSafeArea()
            ScrollView {
                VStack(spacing: 15) {
                    if signedOut {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Sign in to view this Creator profile.")
                                .font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                                .accessibilityAddTraits(.isHeader)
                            Text("Profile details and sharing settings are hidden while you’re signed out.")
                                .font(.footnote).foregroundStyle(muted)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, minHeight: 100, alignment: .leading)
                        .padding(18)
                        .creatorCommunitySurface(isDark: dark, radius: CosignTheme.featuredRadius)
                    } else if loading {
                        ProgressView("Loading Creator profile…")
                            .font(.subheadline).foregroundStyle(muted)
                            .frame(maxWidth: .infinity, minHeight: 150)
                            .padding(18)
                            .creatorCommunitySurface(isDark: dark, radius: CosignTheme.featuredRadius)
                    } else if failed || profile == nil {
                        VStack(alignment: .leading, spacing: 12) {
                            Label("This Creator profile could not load.", systemImage: "exclamationmark.triangle.fill")
                                .font(.subheadline.weight(.medium)).foregroundStyle(muted)
                                .fixedSize(horizontal: false, vertical: true)
                            Button("Try again") { Task { await refresh() } }
                                .buttonStyle(.borderedProminent)
                                .tint(dark ? CosignTheme.darkAppearanceAccent : CosignTheme.purple)
                                .frame(minHeight: 44)
                        }
                            .frame(maxWidth: .infinity, minHeight: 120, alignment: .leading)
                            .padding(18)
                            .creatorCommunitySurface(isDark: dark, radius: CosignTheme.featuredRadius)
                    } else if let profile {
                        profileIdentity(profile)
                        CreatorFriendPublicDetailsView(
                            profileID: profile.profile_id,
                            handle: profile.handle
                        )
                        actionPanel(profile)
                        if profile.friendship_state == "friends" {
                            analyticsSharingPanel(profile)
                        }
                    }
                    if let pendingFriendAction {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(pendingFriendAction.retryLabel)
                                .font(.footnote).foregroundStyle(muted)
                            Button("Retry saved action") {
                                Task { _ = await performFriendAction(pendingFriendAction) }
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(dark ? CosignTheme.darkAppearanceAccent : CosignTheme.purple)
                            .frame(minHeight: 44)
                            .disabled(busy)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(CosignTheme.cardPadding)
                        .creatorCommunityInsetSurface(isDark: dark, radius: CosignTheme.cardRadius)
                    } else if anotherProfileActionPending {
                        Text("A saved action for another Creator needs resolving in Community first.")
                            .font(.footnote).foregroundStyle(muted)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(CosignTheme.cardPadding)
                            .creatorCommunityInsetSurface(isDark: dark, radius: CosignTheme.cardRadius)
                    } else if actionStorageUnavailable {
                        Text("A saved friend action could not be checked. Refresh before sending another action.")
                            .font(.footnote).foregroundStyle(muted)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(CosignTheme.cardPadding)
                            .creatorCommunityInsetSurface(isDark: dark, radius: CosignTheme.cardRadius)
                    }
                    if let notice {
                        Label(notice, systemImage: "info.circle.fill")
                            .font(.footnote).foregroundStyle(muted)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(CosignTheme.cardPadding)
                            .creatorCommunitySurface(isDark: dark, radius: CosignTheme.cardRadius)
                            .accessibilityAddTraits(.updatesFrequently)
                    }
                }
                .frame(maxWidth: 560).frame(maxWidth: .infinity)
                .padding(18).padding(.bottom, 25)
            }
        }
        .navigationTitle("Creator profile")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .onAppear {
            guard let analyticsOwnerID = ProductAnalyticsService.currentAuthenticatedActorID else { return }
            Task { await ProductAnalyticsService.recordPageView(.creatorFriendProfile, expectedActorID: analyticsOwnerID) }
        }
        .task { await watchAuthChanges() }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active {
                hidePrivateProfileWhileInactive()
            } else if !signedOut, userID != nil {
                Task { await refresh() }
            }
        }
        .confirmationDialog("Remove this friend?", isPresented: $confirmRemove, titleVisibility: .visible) {
            Button("Remove friend", role: .destructive) { Task { await runProfileAction("remove") } }
        } message: { Text("Their private conversation will be unavailable until you reconnect.") }
        .confirmationDialog("Block this Creator?", isPresented: $confirmBlock, titleVisibility: .visible) {
            Button("Block Creator", role: .destructive) { Task { await block() } }
        } message: { Text("Blocking also removes the friend connection and closes the conversation.") }
        .sheet(isPresented: $showReport) {
            CreatorFriendReportSheet(profileID: profileID, expectedOwnerID: userID)
                .presentationDetents([.medium, .large])
        }
    }

    private func profileIdentity(_ profile: CreatorFriendProfile) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 14) {
                    CreatorFriendAvatar(
                        name: profile.display_name, profileID: profile.profile_id,
                        avatarPath: profile.avatar_path, size: 72
                    )
                    profileIdentityText(profile, alignment: .leading)
                }
                VStack(alignment: .center, spacing: 11) {
                    CreatorFriendAvatar(
                        name: profile.display_name, profileID: profile.profile_id,
                        avatarPath: profile.avatar_path, size: 82
                    )
                    profileIdentityText(profile, alignment: .center)
                }
            }
            if let bio = profile.bio?.trimmingCharacters(in: .whitespacesAndNewlines), !bio.isEmpty {
                Text(bio)
                    .font(.subheadline).foregroundStyle(ink)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(18).frame(maxWidth: .infinity, alignment: .leading)
        .creatorCommunitySurface(isDark: dark, radius: CosignTheme.featuredRadius)
    }

    private func profileIdentityText(
        _ profile: CreatorFriendProfile, alignment: HorizontalAlignment
    ) -> some View {
        VStack(alignment: alignment, spacing: 5) {
            Text(profile.display_name).font(.title2.weight(.bold)).foregroundStyle(ink)
                .multilineTextAlignment(alignment == .center ? .center : .leading)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Text("@\(profile.handle)").font(.footnote).foregroundStyle(muted)
                .multilineTextAlignment(alignment == .center ? .center : .leading)
            Label(
                friendshipLabel(profile.friendship_state),
                systemImage: profile.friendship_state == "friends" ? "checkmark.circle.fill" : "person.crop.circle"
            )
            .font(.caption.weight(.semibold))
            .foregroundStyle(profile.friendship_state == "friends"
                ? (dark ? CosignTheme.darkSuccessInk : CosignTheme.successInk)
                : linkAccent)
            .padding(.top, 2)
        }
        .frame(maxWidth: .infinity, alignment: alignment == .center ? .center : .leading)
    }

    private func friendshipLabel(_ state: String) -> String {
        switch state {
        case "friends": "Connected"
        case "incoming_pending": "Request received"
        case "outgoing_pending": "Request sent"
        default: "Not connected"
        }
    }

    @ViewBuilder private func actionPanel(_ profile: CreatorFriendProfile) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            switch profile.friendship_state {
            case "none":
                if dynamicTypeSize.isAccessibilitySize {
                    VStack(alignment: .trailing, spacing: 8) {
                        addFriendButton(profile)
                        profileSafetyMenu(profile)
                    }
                } else {
                    HStack(spacing: 9) {
                        addFriendButton(profile)
                        profileSafetyMenu(profile)
                    }
                }
            case "incoming_pending":
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 9) {
                        Button("Accept request") { Task { await runProfileAction("accept") } }
                            .buttonStyle(.borderedProminent)
                            .tint(dark ? CosignTheme.darkAppearanceAccent : CosignTheme.purple)
                            .frame(maxWidth: .infinity, minHeight: 48)
                        Button("Decline") { Task { await runProfileAction("decline") } }
                            .buttonStyle(.bordered).frame(maxWidth: .infinity, minHeight: 48)
                    }
                    VStack(spacing: 8) {
                        Button("Accept request") { Task { await runProfileAction("accept") } }
                            .buttonStyle(.borderedProminent)
                            .tint(dark ? CosignTheme.darkAppearanceAccent : CosignTheme.purple)
                            .frame(maxWidth: .infinity, minHeight: 48)
                        Button("Decline") { Task { await runProfileAction("decline") } }
                            .buttonStyle(.bordered).frame(maxWidth: .infinity, minHeight: 48)
                    }
                }
                HStack { Spacer(); profileSafetyMenu(profile) }
            case "outgoing_pending":
                if dynamicTypeSize.isAccessibilitySize {
                    VStack(alignment: .trailing, spacing: 8) {
                        cancelFriendRequestButton(profile)
                        profileSafetyMenu(profile)
                    }
                } else {
                    HStack(spacing: 9) {
                        cancelFriendRequestButton(profile)
                        profileSafetyMenu(profile)
                    }
                }
            case "friends":
                HStack(spacing: 9) {
                    NavigationLink {
                        CreatorFriendConversationView(profileID: profile.profile_id)
                    } label: {
                        Label("Message", systemImage: "bubble.left.and.bubble.right")
                            .font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 48)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(dark ? CosignTheme.darkAppearanceAccent : CosignTheme.purple)
                    .accessibilityHint("Message \(profile.display_name)")
                    profileSafetyMenu(profile)
                }
            default:
                EmptyView()
            }
        }
        .disabled(busy || pendingFriendAction != nil || actionStorageUnavailable || anotherProfileActionPending)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func addFriendButton(_ profile: CreatorFriendProfile) -> some View {
        Button("Add friend") { Task { await runProfileAction("send") } }
            .buttonStyle(.borderedProminent)
            .tint(dark ? CosignTheme.darkAppearanceAccent : CosignTheme.purple)
            .frame(maxWidth: .infinity, minHeight: 48)
            .accessibilityLabel("Add \(profile.display_name) as a friend")
            .accessibilityHint("Sends a friend request to \(profile.display_name)")
            .accessibilityIdentifier("creator.friend-profile.add-friend")
    }

    private func cancelFriendRequestButton(_ profile: CreatorFriendProfile) -> some View {
        Button("Cancel request") { Task { await runProfileAction("cancel") } }
            .buttonStyle(.bordered)
            .frame(maxWidth: .infinity, minHeight: 48)
            .accessibilityLabel("Cancel friend request to \(profile.display_name)")
            .accessibilityHint("Cancels your pending friend request to \(profile.display_name)")
            .accessibilityIdentifier("creator.friend-profile.cancel-request")
    }

    private func profileSafetyMenu(_ profile: CreatorFriendProfile) -> some View {
        Menu {
            Button("Report Creator", systemImage: "exclamationmark.bubble") { showReport = true }
            if profile.friendship_state == "friends" {
                Button("Remove friend", systemImage: "person.crop.circle.badge.minus", role: .destructive) {
                    confirmRemove = true
                }
            }
            Button("Block Creator", systemImage: "hand.raised", role: .destructive) {
                confirmBlock = true
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.headline.weight(.semibold))
                .frame(width: 48, height: 48)
                .background(CosignTheme.selectionSurface(isDark: dark), in: Circle())
                .overlay(Circle().strokeBorder(dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder, lineWidth: 1))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(profile.friendship_state == "friends" ? "Friendship and safety options" : "Safety options")
    }

    @ViewBuilder private func analyticsSharingPanel(_ profile: CreatorFriendProfile) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 9) {
                Image(systemName: "arrow.left.arrow.right")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(linkAccent)
                    .frame(width: 32, height: 32)
                    .background(CosignTheme.selectionSurface(isDark: dark), in: Circle())
                    .accessibilityHidden(true)
                Text("Analytics sharing")
                    .font(.headline).foregroundStyle(ink)
                    .accessibilityAddTraits(.isHeader)
            }
            if analyticsSharingFailed {
                Text("Sharing settings couldn’t be confirmed.")
                    .font(.footnote).foregroundStyle(muted)
                Button("Refresh sharing settings") { Task { await refresh() } }
                    .font(.footnote.weight(.semibold)).frame(minHeight: 44)
            } else if let analyticsSharing {
                Toggle("Let \(profile.display_name) view your analytics", isOn: Binding(
                    get: { analyticsSharing.shared_by_me },
                    set: { requested in Task { await setAnalyticsSharing(requested) } }
                ))
                .disabled(analyticsShareBusy || analyticsShareAttempt != nil)
                .font(.subheadline.weight(.semibold))
                .tint(dark ? CosignTheme.darkAppearanceAccent : CosignTheme.purple)
                .accessibilityHint("Controls your sharing only. \(profile.display_name) must share too for you to view their analytics.")
                CreatorFriendAnalyticsAccessMap(
                    friendName: profile.display_name,
                    sharing: analyticsSharing,
                    accessibilitySummary: analyticsShareSummary(analyticsSharing, friendName: profile.display_name),
                    isDark: dark
                )
                NavigationLink {
                    CreatorFriendSharedAnalyticsView(profileID: profile.profile_id)
                } label: {
                    HStack(spacing: 9) {
                        Image(systemName: "chart.bar.xaxis")
                            .font(.subheadline.weight(.semibold))
                        Text("View shared analytics")
                            .font(.footnote.weight(.semibold))
                        Spacer(minLength: 8)
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.bold))
                            .accessibilityHidden(true)
                    }
                    .foregroundStyle(linkAccent)
                    .padding(.horizontal, 13)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .background(CosignTheme.selectionSurface(isDark: dark).opacity(dark ? 0.72 : 0.82), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityHint("Only analytics this Creator shares with you appear here.")
            } else {
                ProgressView("Checking sharing settings…")
                    .font(.footnote).foregroundStyle(muted)
            }
            if analyticsShareBusy, analyticsShareAttempt == nil {
                ProgressView("Checking account…")
                    .font(.footnote).foregroundStyle(muted)
                    .accessibilityAddTraits(.updatesFrequently)
            }
            if let analyticsShareAttempt {
                Button(analyticsShareBusy ? "Checking…" : "Retry same setting") {
                    Task { await submitAnalyticsShare(analyticsShareAttempt) }
                }
                .buttonStyle(.borderedProminent)
                .tint(dark ? CosignTheme.darkAppearanceAccent : CosignTheme.purple)
                .frame(minHeight: 44).disabled(analyticsShareBusy)
            }
            if let analyticsShareNotice {
                Text(analyticsShareNotice).font(.footnote).foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.updatesFrequently)
            }
        }
        .padding(.top, 16).frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .top) {
            Rectangle().fill(CosignTheme.controlBorder(isDark: dark)).frame(height: 1)
        }
    }

    private func analyticsShareSummary(
        _ sharing: CreatorFriendAnalyticsSharing, friendName: String
    ) -> String {
        switch (sharing.shared_by_me, sharing.shared_with_me) {
        case (true, true): "You and \(friendName) share analytics with each other."
        case (true, false): "You share with \(friendName); they don’t share with you."
        case (false, true): "\(friendName) shares with you; you don’t share with them."
        case (false, false): "Neither of you shares analytics."
        }
    }

    @MainActor private func runProfileAction(_ action: String) async {
        guard let profile else { return }
        let attempt: CreatorFriendActionAttempt
        if action == "send" {
            attempt = .request(profileID: profileID)
        } else if let id = profile.connection_id, let version = profile.connection_version {
            attempt = .transition(
                profileID: profileID, connectionID: id, action: action, version: version
            )
        } else {
            return
        }
        _ = await performFriendAction(attempt)
    }

    @MainActor private func block() async {
        let attempt = CreatorFriendActionAttempt.safety("block", profileID: profileID)
        if await performFriendAction(attempt) { dismiss() }
    }

    @MainActor private func performFriendAction(
        _ attempt: CreatorFriendActionAttempt
    ) async -> Bool {
        guard !busy, !signedOut, !actionStorageUnavailable, !anotherProfileActionPending,
              pendingFriendAction == nil || pendingFriendAction == attempt,
              let expectedOwnerID = userID else { return false }
        let requestGeneration = refreshGeneration
        // Reserve the action before awaiting auth so a rapid second tap cannot
        // create another idempotency key for the same visible profile action.
        busy = true
        defer {
            if requestGeneration == refreshGeneration, userID == expectedOwnerID {
                busy = false
            }
        }

        let actorID: UUID
        var savedAttemptForAction = false
        do {
            actorID = try CreatorFriendsService.currentOwnerID()
            guard CreatorFriendActionRequestPolicy.accepts(
                attemptProfileID: attempt.profileID,
                expectedProfileID: profileID,
                authenticatedOwnerID: actorID,
                expectedOwnerID: expectedOwnerID,
                activeOwnerID: userID,
                requestGeneration: requestGeneration,
                activeGeneration: refreshGeneration
            ) else { return false }
            try CreatorFriendActionAttemptStore.save(attempt, userID: actorID)
            savedAttemptForAction = true
        } catch {
            guard requestGeneration == refreshGeneration, userID == expectedOwnerID else { return false }
            pendingFriendAction = try? CreatorFriendActionAttemptStore.load(userID: expectedOwnerID)
            actionStorageUnavailable = pendingFriendAction == nil
            notice = actionStorageUnavailable
                ? "This device could not securely save the retry, so nothing was sent."
                : "Retry the saved friend action before starting another."
            return false
        }
        pendingFriendAction = attempt
        actionStorageUnavailable = false
        notice = nil
        do {
            try await attempt.perform(expectedOwnerID: expectedOwnerID)
            do {
                try CreatorFriendActionAttemptStore.clear(userID: actorID)
            } catch {
                guard await isCurrentFriendActionRequest(
                    attempt, ownerID: expectedOwnerID, generation: requestGeneration
                ) else { return false }
                notice = "Action confirmed. Retry once to clear its saved confirmation."
                pendingFriendAction = attempt
                return false
            }
            guard await isCurrentFriendActionRequest(
                attempt, ownerID: expectedOwnerID, generation: requestGeneration
            ) else { return false }
            pendingFriendAction = nil
            busy = false
            await refresh()
            return true
        } catch {
            guard await isCurrentFriendActionRequest(
                attempt, ownerID: expectedOwnerID, generation: requestGeneration
            ) else { return false }
            if attempt.operation == "block",
               let blocked = try? await CreatorFriendsService.blocked(
                expectedOwnerID: expectedOwnerID),
               blocked.contains(where: { $0.profile_id == attempt.profileID }) {
                guard await isCurrentFriendActionRequest(
                    attempt, ownerID: expectedOwnerID, generation: requestGeneration
                ) else { return false }
                if savedAttemptForAction {
                    do {
                        try CreatorFriendActionAttemptStore.clear(userID: actorID)
                        pendingFriendAction = nil
                    } catch {
                        pendingFriendAction = attempt
                    }
                }
                busy = false
                return true
            }
            guard await isCurrentFriendActionRequest(
                attempt, ownerID: expectedOwnerID, generation: requestGeneration
            ) else { return false }
            notice = "Couldn’t confirm. Retry the same friend action."
            pendingFriendAction = attempt
            busy = false
            await refresh()
            return false
        }
    }

    @MainActor private func isCurrentFriendActionRequest(
        _ attempt: CreatorFriendActionAttempt, ownerID: UUID, generation: Int
    ) async -> Bool {
        let authenticatedOwnerID = try? CreatorFriendsService.currentOwnerID()
        return CreatorFriendActionRequestPolicy.accepts(
            attemptProfileID: attempt.profileID,
            expectedProfileID: profileID,
            authenticatedOwnerID: authenticatedOwnerID,
            expectedOwnerID: ownerID,
            activeOwnerID: userID,
            requestGeneration: generation,
            activeGeneration: refreshGeneration
        )
    }

    @MainActor private func refresh() async {
        refreshGeneration += 1
        let request = refreshGeneration
        guard scenePhase == .active else {
            profile = nil
            analyticsSharing = nil
            loading = !signedOut && userID != nil
            return
        }
        guard let expectedUserID = userID else {
            signedOut = true
            loading = false
            profile = nil
            analyticsSharing = nil
            return
        }
        loading = true
        failed = false
        profile = nil
        pendingFriendAction = nil
        anotherProfileActionPending = false
        actionStorageUnavailable = false
        analyticsSharing = nil
        analyticsShareAttempt = nil
        analyticsSharingFailed = false
        analyticsShareNotice = nil
        do {
            let currentUserID = try CreatorFriendsService.currentOwnerID()
            guard request == refreshGeneration,
                  currentUserID == expectedUserID,
                  userID == expectedUserID else { return }
            do {
                let savedAction = try CreatorFriendActionAttemptStore.load(userID: currentUserID)
                if let savedAction, savedAction.profileID != profileID {
                    anotherProfileActionPending = true
                } else {
                    pendingFriendAction = savedAction
                }
                actionStorageUnavailable = false
            } catch {
                actionStorageUnavailable = true
            }
            let loadedProfile = try await CreatorFriendsService.profile(
                profileID, expectedOwnerID: expectedUserID)
            let responseUserID = try CreatorFriendsService.currentOwnerID()
            guard request == refreshGeneration,
                  responseUserID == expectedUserID,
                  userID == expectedUserID else { return }
            guard let loadedProfile else {
                failed = true
                loading = false
                return
            }

            let savedAttempt: CreatorFriendAnalyticsShareAttempt?
            do {
                savedAttempt = try CreatorFriendAnalyticsShareAttemptStore.load(
                    userID: currentUserID, profileID: profileID
                )
            } catch {
                savedAttempt = nil
                analyticsShareNotice = "The saved analytics retry could not be checked. Refresh before changing this friendship."
            }
            analyticsShareAttempt = savedAttempt
            if loadedProfile.friendship_state == "friends" {
                do {
                    let loadedSharing = try await CreatorFriendsService.analyticsSharing(
                        profileID: profileID, expectedOwnerID: expectedUserID
                    )
                    let responseUserID = try CreatorFriendsService.currentOwnerID()
                    guard request == refreshGeneration,
                          responseUserID == expectedUserID,
                          userID == expectedUserID else { return }
                    analyticsSharing = loadedSharing
                    if analyticsSharing == nil { analyticsSharingFailed = true }
                    if savedAttempt != nil {
                        analyticsShareNotice = "Retry the same setting to confirm whether it reached the server."
                    }
                } catch {
                    guard request == refreshGeneration, userID == expectedUserID,
                          let responseUserID = try? CreatorFriendsService.currentOwnerID(),
                          responseUserID == expectedUserID else { return }
                    analyticsSharingFailed = true
                    if savedAttempt != nil {
                        analyticsShareNotice = "Retry the same setting to confirm whether it reached the server."
                    }
                }
            } else {
                analyticsSharing = nil
                if let savedAttempt {
                    if clearAnalyticsShareAttempt(
                        userID: currentUserID,
                        attempt: savedAttempt
                    ) {
                        analyticsShareNotice = nil
                    } else {
                        notice = analyticsShareNotice
                    }
                }
            }
            guard request == refreshGeneration, userID == expectedUserID else { return }
            profile = loadedProfile
        } catch {
            guard request == refreshGeneration, userID == expectedUserID else { return }
            if profile?.friendship_state == "friends" {
                analyticsSharingFailed = true
            } else if profile != nil {
                notice = "The saved analytics retry could not be checked. Refresh before changing this friendship."
            } else {
                failed = true
            }
        }
        if request == refreshGeneration, userID == expectedUserID {
            loading = false
        }
    }

    @MainActor private func hidePrivateProfileWhileInactive() {
        // Keep durable retry records intact, but remove friend identity and
        // consent state from the rendered view before the app-switcher snapshot.
        refreshGeneration += 1
        profile = nil
        analyticsSharing = nil
        analyticsSharingFailed = false
        analyticsShareAttempt = nil
        analyticsShareNotice = nil
        pendingFriendAction = nil
        anotherProfileActionPending = false
        actionStorageUnavailable = false
        notice = nil
        failed = false
        loading = !signedOut && userID != nil
        busy = false
        analyticsShareBusy = false
        confirmRemove = false
        confirmBlock = false
        showReport = false
    }

    @MainActor private func watchAuthChanges() async {
        guard let client = try? CosignBackend.client else { return }
        for await (event, session) in client.auth.authStateChanges {
            guard !Task.isCancelled else { return }
            let nextUserID = session?.user.id
            if event == .initialSession {
                if userID == nil {
                    userID = nextUserID
                    signedOut = nextUserID == nil
                    if nextUserID != nil {
                        await refresh()
                    } else {
                        loading = false
                    }
                    continue
                }
            }
            guard nextUserID != userID else { continue }

            refreshGeneration += 1
            userID = nextUserID
            signedOut = nextUserID == nil
            profile = nil
            analyticsSharing = nil
            analyticsShareAttempt = nil
            analyticsSharingFailed = false
            analyticsShareNotice = nil
            pendingFriendAction = nil
            actionStorageUnavailable = false
            anotherProfileActionPending = false
            notice = nil
            failed = false
            busy = false
            analyticsShareBusy = false
            confirmRemove = false
            confirmBlock = false
            showReport = false
            loading = nextUserID != nil

            if nextUserID != nil {
                await refresh()
            }
        }
    }

    @MainActor private func clearAnalyticsShareAttempt(
        userID: UUID, attempt: CreatorFriendAnalyticsShareAttempt
    ) -> Bool {
        do {
            try CreatorFriendAnalyticsShareAttemptStore.clear(
                userID: userID, profileID: profileID
            )
            analyticsShareAttempt = nil
            return true
        } catch {
            analyticsShareAttempt = attempt
            analyticsShareNotice = "This device could not clear the saved retry safely. Retry the same setting to reconcile it."
            return false
        }
    }

    @MainActor private func setAnalyticsSharing(_ shared: Bool) async {
        guard !analyticsShareBusy, analyticsShareAttempt == nil,
              let userID, let analyticsSharing else { return }
        let attempt = CreatorFriendAnalyticsShareAttempt(
            profileID: profileID, requestID: UUID(),
            expectedVersion: analyticsSharing.my_version, shared: shared
        )
        await submitAnalyticsShare(attempt, userID: userID)
    }

    @MainActor private func isCurrentAnalyticsShareRequest(
        generation requestGeneration: Int, ownerID: UUID
    ) async -> Bool {
        guard requestGeneration == refreshGeneration, userID == ownerID,
              let authenticatedOwnerID = try? CreatorFriendsService.currentOwnerID() else {
            return false
        }
        return requestGeneration == refreshGeneration
            && userID == ownerID
            && authenticatedOwnerID == ownerID
    }

    @MainActor private func submitAnalyticsShare(
        _ attempt: CreatorFriendAnalyticsShareAttempt, userID suppliedUserID: UUID? = nil
    ) async {
        guard !analyticsShareBusy, let expectedOwnerID = userID,
              suppliedUserID.map({ $0 == expectedOwnerID }) ?? true else { return }
        let requestGeneration = refreshGeneration
        // Reserve the toggle before the first auth lookup suspends. Otherwise
        // two quick taps can both pass this guard and race separate consent
        // request IDs against the same version.
        analyticsShareBusy = true
        defer {
            if requestGeneration == refreshGeneration, userID == expectedOwnerID {
                analyticsShareBusy = false
            }
        }
        let currentUserID: UUID
        do {
            let authenticatedOwnerID = try CreatorFriendsService.currentOwnerID()
            guard CreatorFriendAnalyticsShareRequestPolicy.accepts(
                attemptProfileID: attempt.profileID,
                profileID: profileID,
                authenticatedOwnerID: authenticatedOwnerID,
                activeOwnerID: userID,
                suppliedOwnerID: suppliedUserID,
                requestGeneration: requestGeneration,
                activeGeneration: refreshGeneration
            ) else { return }
            currentUserID = authenticatedOwnerID
            try CreatorFriendAnalyticsShareAttemptStore.save(attempt, userID: currentUserID)
        } catch {
            guard requestGeneration == refreshGeneration,
                  userID == expectedOwnerID else { return }
            analyticsShareNotice = "This device could not securely save the retry details, so nothing was sent. Try again."
            return
        }
        guard await isCurrentAnalyticsShareRequest(
            generation: requestGeneration, ownerID: currentUserID
        ) else { return }
        analyticsShareAttempt = attempt
        analyticsShareNotice = nil
        do {
            let result = try await CreatorFriendsService.setAnalyticsSharing(
                attempt, expectedOwnerID: currentUserID)
            guard await isCurrentAnalyticsShareRequest(
                generation: requestGeneration, ownerID: currentUserID
            ) else { return }
            guard result.shared == attempt.shared else {
                throw CreatorFriendsError.mismatchedResult
            }
            let cleared = clearAnalyticsShareAttempt(
                userID: currentUserID, attempt: attempt
            )
            if cleared {
                analyticsShareNotice = attempt.shared
                    ? "You chose to share analytics with this friend."
                    : "Analytics sharing with this friend is off."
            }
            do {
                let latest = try await CreatorFriendsService.analyticsSharing(
                    profileID: profileID, expectedOwnerID: currentUserID)
                guard await isCurrentAnalyticsShareRequest(
                    generation: requestGeneration, ownerID: currentUserID
                ) else { return }
                analyticsSharing = latest
                analyticsSharingFailed = latest == nil
                if latest == nil, cleared {
                    analyticsShareNotice = "Your choice was saved, but the sharing settings could not refresh yet."
                }
            } catch {
                guard await isCurrentAnalyticsShareRequest(
                    generation: requestGeneration, ownerID: currentUserID
                ) else { return }
                analyticsSharingFailed = true
                if cleared {
                    analyticsShareNotice = "Your choice was saved, but the sharing settings could not refresh yet."
                }
            }
        } catch {
            guard await isCurrentAnalyticsShareRequest(
                generation: requestGeneration, ownerID: currentUserID
            ) else { return }
            do {
                let latest = try await CreatorFriendsService.analyticsSharing(
                    profileID: profileID, expectedOwnerID: currentUserID)
                guard await isCurrentAnalyticsShareRequest(
                    generation: requestGeneration, ownerID: currentUserID
                ) else { return }
                guard let latest else {
                    let cleared = clearAnalyticsShareAttempt(
                        userID: currentUserID, attempt: attempt
                    )
                    analyticsSharingFailed = true
                    if cleared {
                        analyticsShareNotice = "This friendship is no longer available for analytics sharing."
                    }
                    return
                }
                if latest.my_version > attempt.expectedVersion,
                   latest.shared_by_me == attempt.shared {
                    let cleared = clearAnalyticsShareAttempt(
                        userID: currentUserID, attempt: attempt
                    )
                    analyticsSharing = latest
                    analyticsSharingFailed = false
                    if cleared {
                        analyticsShareNotice = "Your sharing preference is confirmed on the server."
                    }
                } else if latest.my_version != attempt.expectedVersion
                            || latest.shared_by_me != (analyticsSharing?.shared_by_me ?? false) {
                    let cleared = clearAnalyticsShareAttempt(
                        userID: currentUserID, attempt: attempt
                    )
                    analyticsSharing = latest
                    analyticsSharingFailed = false
                    if cleared {
                        analyticsShareNotice = "Sharing settings changed on another device. Review the current setting before changing it again."
                    }
                } else {
                    analyticsShareAttempt = attempt
                    analyticsShareNotice = "We couldn’t confirm this change. Retry the same setting or refresh the profile."
                }
            } catch {
                guard await isCurrentAnalyticsShareRequest(
                    generation: requestGeneration, ownerID: currentUserID
                ) else { return }
                analyticsShareAttempt = attempt
                analyticsShareNotice = "We couldn’t confirm this change because the server could not be reached. Retry the same setting."
            }
        }
    }

}

struct CreatorFriendAvatar: View {
    let name: String
    let profileID: UUID
    let avatarPath: String?
    let size: CGFloat

    @Environment(\.colorScheme) private var colorScheme
    @State private var avatarURL: URL?

    private var dark: Bool { colorScheme == .dark }

    var body: some View {
        ZStack {
            Circle().fill(CosignTheme.lavenderWash)
            if let avatarURL {
                AsyncImage(url: avatarURL) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    initials
                }
                .frame(width: size, height: size).clipShape(Circle())
            } else {
                initials
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
        .task(id: profileID) {
            avatarURL = await PublishedProfileService.avatarURL(
                profileID: profileID, kind: .creator, path: avatarPath)
        }
    }

    private var initials: some View {
        let value = name.split(whereSeparator: \.isWhitespace).prefix(2)
            .compactMap(\.first).map(String.init).joined().uppercased()
        return Text(value.isEmpty ? "?" : value)
            .font(.system(size: size * 0.32, weight: .bold))
            .foregroundStyle(dark ? CosignTheme.darkInk : CosignTheme.purple)
    }
}

private struct CreatorFriendReportSheet: View {
    let profileID: UUID
    let expectedOwnerID: UUID?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @State private var category = "harassment"
    @State private var details = ""
    @State private var sending = false
    @State private var checkingSavedAction = true
    @State private var savedAttempt: CreatorFriendActionAttempt?
    @State private var userID: UUID?
    @State private var recoveryBlocked = false
    @State private var error: String?

    private var muted: Color { colorScheme == .dark ? CosignTheme.darkMuted : CosignTheme.muted }

    var body: some View {
        NavigationStack {
            Form {
                Picker("Reason", selection: $category) {
                    Text("Harassment").tag("harassment")
                    Text("Spam").tag("spam")
                    Text("Impersonation").tag("impersonation")
                    Text("Unsafe content").tag("unsafe_content")
                    Text("Other").tag("other")
                }
                .disabled(sending || checkingSavedAction || savedAttempt != nil || recoveryBlocked)
                Section("Details") {
                    TextField("Optional details", text: $details, axis: .vertical)
                        .lineLimit(3...6).accessibilityLabel("Private report details")
                        .disabled(sending || checkingSavedAction || savedAttempt != nil || recoveryBlocked)
                }
                if checkingSavedAction {
                    ProgressView("Checking for an unfinished report…")
                }
                if let error { Text(error).font(.footnote).foregroundStyle(CosignTheme.errorColor(isDark: colorScheme == .dark)) }
                Text("Report details are private, but reports aren’t monitored yet. Don’t include passwords or payment information.")
                    .font(.caption).foregroundStyle(muted)
            }
            .navigationTitle("Report Creator")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.disabled(sending)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(sending ? "Sending…" : savedAttempt == nil ? "Send report" : "Retry report") {
                        Task { await submit() }
                    }
                    .disabled(sending || checkingSavedAction || recoveryBlocked
                        || details.unicodeScalars.count > 2000)
                }
            }
        }
        .task { await restoreSavedAction() }
    }

    @MainActor private func restoreSavedAction() async {
        defer { checkingSavedAction = false }
        do {
            let actorID = try CreatorFriendsService.currentOwnerID()
            guard let expectedOwnerID, actorID == expectedOwnerID else {
                recoveryBlocked = true
                error = "Your account changed. Close and reopen this report."
                return
            }
            userID = expectedOwnerID
            guard let saved = try CreatorFriendActionAttemptStore.load(userID: actorID) else { return }
            guard saved.operation == "report", saved.profileID == profileID,
                  let savedCategory = saved.category, let savedDetails = saved.details else {
                recoveryBlocked = true
                error = "Resolve the saved friend action from Community before sending this report."
                return
            }
            savedAttempt = saved
            category = savedCategory
            details = savedDetails
            error = "Retry the saved report to confirm its status."
        } catch {
            recoveryBlocked = true
            self.error = "The saved action could not be checked. Return to Community and refresh."
        }
    }

    @MainActor private func submit() async {
        guard !sending, !checkingSavedAction, !recoveryBlocked else { return }
        sending = true
        error = nil
        guard let ownerID = expectedOwnerID, userID == expectedOwnerID else {
            recoveryBlocked = true
            error = "Your account changed. Close and reopen this report."
            sending = false
            return
        }
        do {
            let actorID = try CreatorFriendsService.currentOwnerID()
            guard actorID == ownerID else {
                recoveryBlocked = true
                error = "Your account changed. Close and reopen this report."
                sending = false
                return
            }
            let attempt = savedAttempt ?? CreatorFriendActionAttempt.report(
                profileID: profileID, category: category,
                details: details.trimmingCharacters(in: .whitespacesAndNewlines)
            )
            try CreatorFriendActionAttemptStore.save(attempt, userID: ownerID)
            savedAttempt = attempt
            try await attempt.perform(expectedOwnerID: ownerID)
            do {
                try CreatorFriendActionAttemptStore.clear(userID: ownerID)
            } catch {
                self.error = "Report submitted. Retry to clear its saved status."
                sending = false
                return
            }
            savedAttempt = nil
            dismiss()
        } catch {
            if let userID {
                savedAttempt = try? CreatorFriendActionAttemptStore.load(userID: userID)
            }
            recoveryBlocked = savedAttempt != nil
                && (savedAttempt?.operation != "report" || savedAttempt?.profileID != profileID)
            self.error = recoveryBlocked
                ? "Resolve the saved friend action from Community before sending this report."
                : savedAttempt == nil
                    ? "This device could not securely save the report retry, so it was not sent."
                    : "Report not confirmed. Retry the saved report."
        }
        sending = false
    }
}

private struct CreatorFriendSharedAnalyticsView: View {
    let profileID: UUID

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase
    @State private var profile: CreatorFriendProfile?
    @State private var sharing: CreatorFriendAnalyticsSharing?
    @State private var loading = true
    @State private var profileFailed = false
    @State private var sharingFailed = false
    @State private var refreshGeneration = 0
    @State private var userID: UUID?
    @State private var signedOut = false

    private var dark: Bool { colorScheme == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var canvas: Color { dark ? CosignTheme.darkCanvas : CosignTheme.canvas }

    var body: some View {
        ZStack {
            ZStack {
                canvas
                RadialGradient(
                    colors: [(dark ? CosignTheme.darkAppearanceAccent : CosignTheme.lavenderWash).opacity(dark ? 0.16 : 0.64), .clear],
                    center: .topTrailing,
                    startRadius: 12,
                    endRadius: 440
                )
            }
            .ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if signedOut {
                        stateCard(
                            title: "Sign in to view shared analytics.",
                            detail: "Creator metrics are hidden while you’re signed out."
                        )
                    } else if let profile {
                        HStack(spacing: 11) {
                            CreatorFriendAvatar(
                                name: profile.display_name, profileID: profile.profile_id,
                                avatarPath: profile.avatar_path, size: 42
                            )
                            VStack(alignment: .leading, spacing: 2) {
                                Text(profile.display_name).font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                                    .accessibilityAddTraits(.isHeader)
                                Text("@\(profile.handle)").font(.caption).foregroundStyle(muted)
                            }
                            Spacer(minLength: 0)
                        }
                        .accessibilityElement(children: .combine)
                    }
                    if !signedOut {
                        Text("Only metrics this Creator shares can appear here.")
                            .font(.footnote).foregroundStyle(muted)
                        Text("Campaigns, deals, payments, and connected accounts stay private.")
                            .font(.footnote).foregroundStyle(muted)
                    }

                    if loading {
                        ProgressView("Checking sharing permission…")
                            .font(.subheadline).foregroundStyle(muted)
                            .frame(maxWidth: .infinity, minHeight: 90, alignment: .leading)
                            .accessibilityAddTraits(.updatesFrequently)
                    } else if profileFailed {
                        stateCard(
                            title: "Creator profile couldn’t load.",
                            detail: "No metrics are shown."
                        )
                        Button("Try again") { Task { await refresh() } }
                            .buttonStyle(.borderedProminent).tint(dark ? CosignTheme.darkAppearanceAccent : CosignTheme.purple)
                            .frame(minHeight: 44)
                    } else if let profile, profile.friendship_state == "friends" {
                        if sharingFailed {
                            stateCard(
                                title: "Sharing status unavailable.",
                                detail: "No metrics are shown until sharing permission is confirmed."
                            )
                            Button("Try again") { Task { await refresh() } }
                                .buttonStyle(.borderedProminent).tint(dark ? CosignTheme.darkAppearanceAccent : CosignTheme.purple)
                                .frame(minHeight: 44)
                        } else if let sharing, sharing.shared_with_me {
                            verifiedMetricsEmptyState
                        } else {
                            stateCard(
                                title: "Not shared with you",
                                detail: "This Creator hasn’t shared analytics with you."
                            )
                        }
                    } else {
                        stateCard(
                            title: "Analytics unavailable",
                            detail: "Only accepted friends can view this page. No metrics are shown."
                        )
                    }
                }
                .frame(maxWidth: 560, alignment: .leading).frame(maxWidth: .infinity)
                .padding(.horizontal, CosignTheme.mobileContentInset).padding(.top, 22).padding(.bottom, 30)
            }
            .refreshable { await refresh() }
        }
        .navigationTitle("Shared analytics")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            guard let analyticsOwnerID = ProductAnalyticsService.currentAuthenticatedActorID else { return }
            Task { await ProductAnalyticsService.recordPageView(.creatorFriendSharedAnalytics, expectedActorID: analyticsOwnerID) }
        }
        .task { await watchAuthChanges() }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active {
                // Hide friend identity and consent state before the system
                // captures this private screen for the app switcher.
                refreshGeneration += 1
                profile = nil
                sharing = nil
                profileFailed = false
                sharingFailed = false
                loading = !signedOut
            } else if !signedOut, userID != nil {
                Task { await refresh() }
            }
        }
    }

    private func stateCard(title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                .accessibilityAddTraits(.isHeader)
            Text(detail).font(.footnote).foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(16)
        .creatorCommunitySurface(isDark: dark, radius: CosignTheme.cardRadius)
        .accessibilityElement(children: .combine)
    }

    private var verifiedMetricsEmptyState: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 7) {
                Circle()
                    .fill(dark ? CosignTheme.darkSuccessInk : CosignTheme.successInk)
                    .frame(width: 7, height: 7)
                    .accessibilityHidden(true)
                Text("Shared with you")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(dark ? CosignTheme.darkSuccessInk : CosignTheme.successInk)
            }
            Text("No verified metrics yet")
                .font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                .accessibilityAddTraits(.isHeader)
            Text("No verified metrics are available to show yet.")
                .font(.footnote).foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .creatorCommunitySurface(isDark: dark, radius: CosignTheme.cardRadius)
        .accessibilityElement(children: .combine)
    }

    @MainActor private func refresh() async {
        refreshGeneration += 1
        let request = refreshGeneration
        guard let expectedUserID = userID else {
            signedOut = true
            loading = false
            profile = nil
            sharing = nil
            return
        }
        loading = true
        profileFailed = false
        sharingFailed = false
        profile = nil
        sharing = nil

        let loadedProfile: CreatorFriendProfile?
        do {
            let currentUserID = try CreatorFriendsService.currentOwnerID()
            guard request == refreshGeneration,
                  currentUserID == expectedUserID,
                  userID == expectedUserID else { return }
            loadedProfile = try await CreatorFriendsService.profile(
                profileID, expectedOwnerID: expectedUserID)
            let responseUserID = try CreatorFriendsService.currentOwnerID()
            guard request == refreshGeneration,
                  responseUserID == expectedUserID,
                  userID == expectedUserID else { return }
        } catch {
            guard request == refreshGeneration, userID == expectedUserID else { return }
            profileFailed = true
            loading = false
            return
        }
        guard request == refreshGeneration, userID == expectedUserID else { return }

        var loadedSharing: CreatorFriendAnalyticsSharing?
        var loadedSharingFailed = false
        if loadedProfile?.friendship_state == "friends" {
            do {
                loadedSharing = try await CreatorFriendsService.analyticsSharing(
                    profileID: profileID, expectedOwnerID: expectedUserID)
                let responseUserID = try CreatorFriendsService.currentOwnerID()
                guard request == refreshGeneration,
                      responseUserID == expectedUserID,
                      userID == expectedUserID else { return }
                loadedSharingFailed = loadedSharing == nil
            } catch {
                guard request == refreshGeneration, userID == expectedUserID else { return }
                let responseUserID = try? CreatorFriendsService.currentOwnerID()
                guard request == refreshGeneration, userID == expectedUserID else { return }
                guard responseUserID == expectedUserID else {
                    // Permission could not be confirmed for the active owner.
                    // Clear the pending page state and keep all metrics hidden.
                    profile = nil
                    sharing = nil
                    profileFailed = true
                    sharingFailed = false
                    loading = false
                    return
                }
                loadedSharingFailed = true
            }
        }

        guard request == refreshGeneration, userID == expectedUserID else { return }
        profile = loadedProfile
        sharing = loadedSharing
        sharingFailed = loadedSharingFailed
        loading = false
    }

    @MainActor private func watchAuthChanges() async {
        guard let client = try? CosignBackend.client else { return }
        for await (event, session) in client.auth.authStateChanges {
            guard !Task.isCancelled else { return }
            let nextUserID = session?.user.id
            if event == .initialSession {
                if userID == nil {
                    userID = nextUserID
                    signedOut = nextUserID == nil
                    if nextUserID != nil {
                        await refresh()
                    } else {
                        loading = false
                    }
                    continue
                }
            }
            guard nextUserID != userID else { continue }

            refreshGeneration += 1
            userID = nextUserID
            signedOut = nextUserID == nil
            profile = nil
            sharing = nil
            profileFailed = false
            sharingFailed = false
            loading = nextUserID != nil

            if nextUserID != nil {
                await refresh()
            }
        }
    }
}
