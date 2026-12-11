import SwiftUI
import Supabase

private struct CreatorCircleMessageDraftSession {
    let userID: UUID
    let circleID: UUID
    let channelID: UUID
    let scope: String

    func matches(_ other: CreatorCircleMessageDraftSession) -> Bool {
        userID == other.userID && circleID == other.circleID &&
            channelID == other.channelID && scope == other.scope
    }
}

private enum CreatorCirclePanelSheet: Identifiable {
    case create
    case report(circleID: UUID, profileID: UUID?, messageID: UUID?)

    var id: String {
        switch self {
        case .create: "create"
        case let .report(circleID, profileID, messageID):
            "report:\(circleID):\(profileID?.uuidString ?? ""):\(messageID?.uuidString ?? "")"
        }
    }
}

private struct CreatorCircleBlockTarget {
    let ownerID: UUID
    let circleID: UUID
    let channelID: UUID
    let profileID: UUID
    let messageID: UUID
}

private enum CreatorCircleConfirmation {
    case close(UUID)
    case leave(UUID)
    case remove(UUID, UUID)
    case transfer(UUID, UUID)
    case declineJoinRequest(UUID, UUID, expectedVersion: Int?)
    case redact(UUID, UUID)
    case blockCreator(CreatorCircleBlockTarget)
    case updateInvitePolicy(UUID, expected: String, updated: String)

    var title: String {
        switch self {
        case .close: "Close this Circle? Members can read its history, but no one can post."
        case .leave: "Leave this Circle? You will need to meet the access rule to rejoin."
        case .remove: "Remove this member from the Circle?"
        case .transfer: "Transfer ownership of this Circle? You will become a member."
        case .declineJoinRequest: "Decline this request? The Creator can request to join again later."
        case .redact: "Remove this message from the Circle?"
        case .blockCreator: "Block this Creator?"
        case let .updateInvitePolicy(_, _, updated):
            updated == "members"
                ? "Allow every Circle member to invite accepted Cosign friends?"
                : "Limit Circle invitations to the owner and moderators?"
        }
    }

    var buttonTitle: String {
        switch self {
        case .close: "Close Circle"
        case .leave: "Leave Circle"
        case .remove: "Remove member"
        case .transfer: "Transfer ownership"
        case .declineJoinRequest: "Decline request"
        case .redact: "Remove message"
        case .blockCreator: "Block Creator"
        case let .updateInvitePolicy(_, _, updated):
            updated == "members" ? "Allow member invitations" : "Limit invitations"
        }
    }

    var isDestructive: Bool {
        if case .updateInvitePolicy = self { return false }
        return true
    }
}

enum CreatorCircleAccountScopePolicy {
    static func didChangeOwner(previousOwnerID: UUID?, nextOwnerID: UUID?) -> Bool {
        previousOwnerID != nextOwnerID
    }

    static func mayApplyMutationResult(
        expectedOwnerID: UUID,
        displayedOwnerID: UUID?,
        activeSessionOwnerID: UUID?
    ) -> Bool {
        expectedOwnerID == displayedOwnerID && expectedOwnerID == activeSessionOwnerID
    }
}

enum CreatorCircleChannelLimitPolicy {
    static let maximumActiveChannels = 5

    static func canCreate(activeChannelCount: Int) -> Bool {
        activeChannelCount >= 0 && activeChannelCount < maximumActiveChannels
    }
}

enum CreatorCircleInviteRequestPolicy {
    static func mayContinue(
        expectedOwnerID: UUID,
        displayedOwnerID: UUID?,
        activeSessionOwnerID: UUID?,
        expectedCircleID: UUID,
        selectedCircleID: UUID?
    ) -> Bool {
        expectedOwnerID == displayedOwnerID
            && expectedOwnerID == activeSessionOwnerID
            && expectedCircleID == selectedCircleID
    }
}

enum CreatorCircleResumePolicy {
    static func shouldRefresh(
        isSceneActive: Bool,
        isCancelled: Bool,
        ownerID: UUID?,
        accountVerified: Bool,
        isMutating: Bool
    ) -> Bool {
        isSceneActive && !isCancelled && ownerID != nil && accountVerified && !isMutating
    }
}

enum CreatorCircleMessageEchoStatus: Equatable {
    case sending
    case sent
    case unconfirmed

    var label: String {
        switch self {
        case .sending: "Sending…"
        case .sent: "Sent"
        case .unconfirmed: "Not confirmed · retry the same message"
        }
    }
}

struct CreatorCircleMessageEcho: Equatable {
    let ownerID: UUID
    let circleID: UUID
    let channelID: UUID
    let requestID: UUID
    let body: String
    var serverMessageID: UUID?
    var status: CreatorCircleMessageEchoStatus
}

struct CreatorCircleVisibilityScope: Equatable {
    let session: EmailRecoverySessionPolicy.Identity
    let circleID: UUID
}

enum CreatorCircleMessageEchoPolicy {
    static func matchesScope(
        _ echo: CreatorCircleMessageEcho,
        ownerID: UUID?,
        circleID: UUID?,
        channelID: UUID?
    ) -> Bool {
        echo.ownerID == ownerID && echo.circleID == circleID && echo.channelID == channelID
    }

    static func shouldClear(serverMessageID: UUID?, visibleMessageIDs: Set<UUID>) -> Bool {
        guard let serverMessageID else { return false }
        return visibleMessageIDs.contains(serverMessageID)
    }
}

enum CreatorCircleMessageRefreshPolicy {
    static let fallbackRefreshIntervalNanoseconds: UInt64 = 15_000_000_000
    static let realtimeReconnectGraceNanoseconds: UInt64 = 5_000_000_000

    static func shouldRefresh(
        isSceneActive: Bool,
        isCancelled: Bool,
        ownerID: UUID?,
        circleID: UUID?,
        channelID: UUID?
    ) -> Bool {
        isSceneActive && !isCancelled && ownerID != nil && circleID != nil && channelID != nil
    }

    static func shouldReplaceUnsubscribedChannel(
        hasSubscribed: Bool,
        isStillUnsubscribed: Bool,
        isSceneActive: Bool,
        isCancelled: Bool,
        ownerID: UUID?,
        circleID: UUID?,
        channelID: UUID?
    ) -> Bool {
        hasSubscribed && isStillUnsubscribed && shouldRefresh(
            isSceneActive: isSceneActive,
            isCancelled: isCancelled,
            ownerID: ownerID,
            circleID: circleID,
            channelID: channelID
        )
    }

    static func mergeLatestPage<Item: Identifiable>(
        current: [Item], latest: [Item]
    ) -> (messages: [Item], canAdvanceCursor: Bool) where Item.ID: Hashable {
        let latestIDs = Set(latest.map(\.id))
        let retainedOlderMessages = current.filter { !latestIDs.contains($0.id) }
        return (retainedOlderMessages + latest, retainedOlderMessages.isEmpty)
    }
}

enum CreatorCircleMessageRealtimePolicy {
    static let event = "circle_messages_changed"
    static let debounceNanoseconds: UInt64 = 180_000_000

    static func topic(circleID: UUID, channelID: UUID) -> String {
        "circle:\(circleID.uuidString.lowercased()):channel:\(channelID.uuidString.lowercased()):messages"
    }

    static func matchesScope(
        expectedOwnerID: UUID,
        currentOwnerID: UUID?,
        expectedCircleID: UUID,
        currentCircleID: UUID?,
        expectedChannelID: UUID,
        currentChannelID: UUID?
    ) -> Bool {
        currentOwnerID == expectedOwnerID
            && currentCircleID == expectedCircleID
            && currentChannelID == expectedChannelID
    }
}

private struct CreatorCirclePanelSurface: ViewModifier {
    let isDark: Bool
    let inset: Bool
    let radius: CGFloat

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let fill = isDark
            ? (inset ? CosignTheme.darkSoftSurface : CosignTheme.darkSurface)
            : (inset ? CosignTheme.softSurface : CosignTheme.surface)
        return content
            .background {
                if isDark {
                    if #available(iOS 26.0, *), !inset {
                        shape.glassEffect(.regular.tint(CosignTheme.darkAppearanceAccent.opacity(0.12)), in: shape)
                    } else {
                        shape.fill(.ultraThinMaterial)
                            .overlay(shape.fill(fill.opacity(inset ? 0.68 : 0.84)))
                    }
                } else {
                    shape.fill(CosignTheme.contentGlassWash)
                }
            }
            .overlay {
                if isDark {
                    shape.strokeBorder(CosignTheme.darkSoftBorder, lineWidth: 1)
                } else {
                    shape.strokeBorder(CosignTheme.contentGlassBorder, lineWidth: 1)
                }
            }
    }
}

private extension View {
    func creatorCirclePanelSurface(
        isDark: Bool, inset: Bool = false, radius: CGFloat = 15
    ) -> some View {
        modifier(CreatorCirclePanelSurface(isDark: isDark, inset: inset, radius: radius))
    }
}

struct CreatorCirclesPanel: View {
    let isVisible: Bool
    let initialInvitationID: UUID?
    let initialCircleID: UUID?
    let initialChannelID: UUID?
    let initialMessageID: UUID?
    let initialMentionNoticeID: UUID?
    let initialJoinRequestNoticeID: UUID?
    let onInvitationLocated: ((UUID) -> Void)?
    let onMessageLocated: ((UUID) -> Void)?

    init(
        isVisible: Bool,
        initialInvitationID: UUID? = nil,
        initialCircleID: UUID? = nil,
        initialChannelID: UUID? = nil,
        initialMessageID: UUID? = nil,
        initialMentionNoticeID: UUID? = nil,
        initialJoinRequestNoticeID: UUID? = nil,
        onInvitationLocated: ((UUID) -> Void)? = nil,
        onMessageLocated: ((UUID) -> Void)? = nil
    ) {
        self.isVisible = isVisible
        self.initialInvitationID = initialInvitationID
        self.initialCircleID = initialCircleID
        self.initialChannelID = initialChannelID
        self.initialMessageID = initialMessageID
        self.initialMentionNoticeID = initialMentionNoticeID
        self.initialJoinRequestNoticeID = initialJoinRequestNoticeID
        self.onInvitationLocated = onInvitationLocated
        self.onMessageLocated = onMessageLocated
        _initialMessagePendingID = State(initialValue: initialMessageID)
    }

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @FocusState private var circleMessageFocused: Bool
    @AccessibilityFocusState private var focusedInvitationID: UUID?
    @AccessibilityFocusState private var unavailableInvitationFocused: Bool
    @State private var userID: UUID?
    @State private var observedVisibilitySession: EmailRecoverySessionPolicy.Identity?
    @State private var accountVerified = false
    @State private var access: CreatorCircleAccess?
    @State private var circles: [CreatorCircle] = []
    @State private var joinedCircles: [CreatorCircle]?
    @State private var joinedCursor: CreatorJoinedCircleCursor?
    @State private var joinedPagesLoaded = 0
    @State private var joinedLoading = false
    @State private var joinedFailed = false
    @State private var invitations: [CreatorCircleInvitation] = []
    @State private var circleSearchText = ""
    @State private var circleSearchResults: [CreatorCircle]?
    @State private var circleSearchResultQuery: String?
    @State private var circleSearchLoading = false
    @State private var circleSearchFailed = false
    @State private var circleSearchRequestID = UUID()
    @State private var directoryRequestID = UUID()
    @State private var directoryLoading = true
    @State private var directoryFailed = false
    @State private var hasLoadedDirectory = false
    @State private var roomRequestID = UUID()
    @State private var messageRequestID = UUID()
    @State private var selectedCircleID: UUID?
    @State private var room: CreatorCircleRoom?
    @State private var role: CreatorCircleRole?
    @State private var viewerProfileID: UUID?
    @State private var channels: [CreatorCircleChannel] = []
    @State private var members: [CreatorCircleMember] = []
    @State private var joinRequests: [CreatorCircleJoinRequest] = []
    @State private var joinRequestCursor: CreatorCircleJoinRequestCursor?
    @State private var joinRequestsLoading = false
    @State private var joinRequestsFailed = false
    @State private var notifiedJoinRequest: CreatorCircleNotifiedJoinRequest?
    @State private var notifiedJoinRequestFailed = false
    @State private var selectedChannelID: UUID?
    @State private var messages: [CreatorCircleMessage] = []
    @State private var messageEcho: CreatorCircleMessageEcho?
    @State private var messageCursor: CreatorCircleMessageCursor?
    @State private var roomLoading = false
    @State private var roomFailed = false
    @State private var roomUnavailable = false
    @State private var messagesLoading = false
    @State private var messagesRefreshing = false
    @State private var messagesFailed = false
    @State private var loadingOlder = false
    @State private var olderFailed = false
    @State private var busy = false
    @State private var pending: CreatorCircleActionAttempt?
    @State private var notice: String?
    @State private var actionFailed = false
    @State private var activeSheet: CreatorCirclePanelSheet?
    @State private var confirmation: CreatorCircleConfirmation?
    @State private var circleName = ""
    @State private var circlePurpose = ""
    @State private var circleFocus: CreatorCircleFocus = .shop
    @State private var otherFocus = ""
    @State private var visibility: CreatorCircleVisibility = .public
    @State private var invitePolicy = "managers_only"
    @State private var channelName = ""
    @State private var inviteHandle = ""
    @State private var inviteNotice: String?
    @State private var inviteSearching = false
    @State private var inviteSearchRequestID = UUID()
    @State private var messageDraft = ""
    @State private var messageDraftSession: CreatorCircleMessageDraftSession?
    @State private var messageDraftSaveTask: Task<Void, Never>?
    @State private var messageDraftRequestID = UUID()
    @State private var didLocateInitialInvitation = false
    @State private var didAttemptInitialCircleRoute = false
    @State private var didAttemptInitialMessageRoute = false
    @State private var initialMessageRouteUnavailable = false
    @State private var initialMessagePendingID: UUID?
    @State private var locatedInitialMessageID: UUID?
    @State private var mentionedMessage: CreatorCircleMentionMessage?
    @State private var mentionCheckFailed = false
    @State private var inviteExpanded = false
    @State private var channelManagementExpanded = false
    @State private var membershipSettingsExpanded = false
    @State private var membersExpanded = false
    @State private var joinRequestsExpanded = true
    @State private var realtimeMessageRefreshTask: Task<Void, Never>?
    @State private var resumeValidationInProgress = false
    @State private var resumeValidationQueued = false
    @State private var resumeValidationRequestID = UUID()

    private var dark: Bool { colorScheme == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var surface: Color { dark ? CosignTheme.darkSurface : CosignTheme.softSurface }
    private var canvas: Color { dark ? CosignTheme.darkCanvas : CosignTheme.canvas }
    private var accent: Color {
        dark ? Color(red: 181.0 / 255, green: 167.0 / 255, blue: 1) : CosignTheme.purple
    }
    private var canSearchCircles: Bool {
        let query = circleSearchText.trimmingCharacters(in: .whitespacesAndNewlines)
        return (2...48).contains(CreatorCircleTextLimit.count(query))
            && !query.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
    }
    private var selectedChannel: CreatorCircleChannel? {
        channels.first { $0.channel_id == selectedChannelID }
    }
    private var visibleMessageEcho: CreatorCircleMessageEcho? {
        guard let messageEcho,
              CreatorCircleMessageEchoPolicy.matchesScope(
                messageEcho,
                ownerID: userID,
                circleID: selectedCircleID,
                channelID: selectedChannelID
              ) else { return nil }
        return messageEcho
    }
    private var messageRefreshTaskKey: String {
        "\(roomRefreshTaskKey)-\(selectedChannelID?.uuidString ?? "")"
    }
    private var roomRefreshTaskKey: String {
        "\(scenePhase == .active ? "active" : "inactive")-\(userID?.uuidString ?? "")-\(selectedCircleID?.uuidString ?? "")"
    }
    private var visibilityScope: CreatorCircleVisibilityScope? {
        guard isVisible, scenePhase == .active, accountVerified, let circleID = selectedCircleID,
              let session = observedVisibilitySession, session.sessionID != nil, session.ownerID == userID,
              EmailAuthService.activeRecoveryIdentity == session else { return nil }
        return CreatorCircleVisibilityScope(session: session, circleID: circleID)
    }
    private var pendingCircleIDs: Set<UUID> {
        Set((circleSearchResults ?? circles).filter { $0.my_state == "requested" }.map(\.circle_id))
    }
    private var pendingMembershipRefreshOwnerID: UUID? {
        guard isVisible, scenePhase == .active, selectedCircleID == nil, accountVerified,
              hasLoadedDirectory, !pendingCircleIDs.isEmpty else { return nil }
        return userID
    }
    private var initialRoomRouteKey: String {
        [initialCircleID, initialChannelID, initialMessageID, initialMentionNoticeID, initialJoinRequestNoticeID]
            .map { $0?.uuidString.lowercased() ?? "" }
            .joined(separator: ":")
    }
    private var canManage: Bool { role == .owner || role == .moderator }
    private var activeChannelCount: Int {
        channels.filter { $0.state == "active" }.count
    }
    private var canInvite: Bool {
        canManage || (role != nil && room?.invite_policy == "members")
    }
    private var canPost: Bool {
        room?.state == "active" && selectedChannel?.state == "active"
            && (selectedChannel?.kind != "announcements" || canManage)
            && !resumeValidationInProgress
    }
    private var messageDraftCharacterCount: Int {
        CreatorCircleTextLimit.count(messageDraft)
    }
    private var visibleChannels: [CreatorCircleChannel] {
        channels.filter { $0.state == "active" || canManage }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if selectedCircleID == nil {
                directory.transition(reduceMotion ? .identity : .opacity.combined(with: .move(edge: .leading)))
            } else {
                roomContent.transition(reduceMotion ? .identity : .opacity.combined(with: .move(edge: .trailing)))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: selectedCircleID)
        .task { await watchAuthChanges() }
        .task(id: pendingMembershipRefreshOwnerID) { await refreshDirectoryWhilePending() }
        .task(id: roomRefreshTaskKey) { await refreshRoomWhileActive() }
        .task(id: visibilityScope) {
            guard let scope = visibilityScope else { return }
            await watchCircleVisibility(in: scope)
        }
        .task(id: messageRefreshTaskKey) { await watchCircleMessageInvalidations() }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active {
                flushMessageDraft()
                cancelRealtimeMessageRefresh()
            }
            guard phase == .active else { return }
            Task { await refreshAfterResume() }
        }
        .onChange(of: messageDraft) { _, _ in scheduleMessageDraftSave() }
        .onChange(of: busy) { _, isBusy in
            guard !isBusy, resumeValidationQueued, scenePhase == .active else { return }
            Task { await refreshAfterResume() }
        }
        .onDisappear {
            flushMessageDraft()
            messageDraftSaveTask?.cancel()
            messageDraftSaveTask = nil
            cancelRealtimeMessageRefresh()
        }
        .onChange(of: initialRoomRouteKey) { _, _ in
            didAttemptInitialCircleRoute = false
            clearJoinRequests()
            joinRequestsExpanded = initialJoinRequestNoticeID == nil
            if case .declineJoinRequest? = confirmation { confirmation = nil }
            initialMessagePendingID = initialMessageID
            didAttemptInitialMessageRoute = false
            initialMessageRouteUnavailable = false
            locatedInitialMessageID = nil
            clearMessages()
            guard initialCircleID != nil, accountVerified else { return }
            Task { await openInitialCircleRouteIfReady() }
        }
        .onChange(of: invitations.map(\.invitation_id)) { _, invitationIDs in
            guard !didLocateInitialInvitation,
                  let initialInvitationID,
                  invitationIDs.contains(initialInvitationID) else { return }
            didLocateInitialInvitation = true
            focusedInvitationID = initialInvitationID
            onInvitationLocated?(initialInvitationID)
        }
        .onChange(of: directoryLoading) { _, isLoading in
            guard !isLoading, !directoryFailed,
                  let initialInvitationID,
                  !invitations.contains(where: { $0.invitation_id == initialInvitationID }) else { return }
            unavailableInvitationFocused = true
        }
        .onChange(of: directoryLoading) { _, isLoading in
            guard !isLoading, accountVerified, initialCircleID != nil,
                  !didAttemptInitialCircleRoute,
                  !didAttemptInitialMessageRoute else { return }
            Task { await openInitialCircleRouteIfReady() }
        }
        .onChange(of: selectedChannelID) { oldValue, newValue in
            guard oldValue != newValue, selectedCircleID != nil else { return }
            cancelRealtimeMessageRefresh()
            flushMessageDraft()
            messageDraftSaveTask?.cancel()
            messageDraftSaveTask = nil
            messageDraftRequestID = UUID()
            messageDraftSession = nil
            messageDraft = ""
            // Message pages are channel scoped. Clear them before starting the
            // next fetch so the previous channel's private history cannot be
            // shown or merged into the newly selected channel.
            clearMessages()
            if let newValue, let circleID = selectedCircleID {
                let targetMessageID = circleID == initialCircleID
                    && newValue == initialChannelID ? initialMessagePendingID : nil
                Task {
                    await restoreMessageDraft(circleID: circleID, channelID: newValue)
                    guard selectedCircleID == circleID, selectedChannelID == newValue else { return }
                    await loadMessages(aroundMessageID: targetMessageID)
                }
            }
        }
        .onChange(of: selectedCircleID) { oldValue, newValue in
            guard oldValue != newValue else { return }
            inviteSearchRequestID = UUID()
            inviteSearching = false
            inviteNotice = nil
        }
        .sheet(item: $activeSheet) { item in
            switch item {
            case .create:
                createSheet
            case let .report(circleID, profileID, messageID):
                let retryAvailable = pending?.operation == .report
                    && pending?.circleID == circleID
                    && pending?.profileID == profileID
                    && pending?.messageID == messageID
                CreatorCircleReportSheet(circleID: circleID, profileID: profileID, messageID: messageID,
                    retryAvailable: retryAvailable,
                    blockedByPendingAction: pending != nil && !retryAvailable,
                    savedReport: retryAvailable ? pending : nil,
                    busy: busy,
                    onRetry: { await retryPending() != nil }) {
                    category, details in
                    await submit(.action(.report, circleID: circleID, profileID: profileID,
                        messageID: messageID, category: category, details: details),
                        success: "Report submitted.") != nil
                }
            }
        }
        .confirmationDialog(confirmation?.title ?? "Confirm Circle action",
            isPresented: Binding(
                get: { confirmation != nil },
                set: { if !$0 { confirmation = nil } }
            ), titleVisibility: .visible) {
                if let confirmation {
                    Button(confirmation.buttonTitle,
                        role: confirmation.isDestructive ? .destructive : nil) {
                        Task { await confirm(confirmation) }
                    }
                }
                Button("Cancel", role: .cancel) { confirmation = nil }
            } message: {
                if case .blockCreator? = confirmation {
                    Text("This hides their Circle messages and removes any existing friendship. You can unblock them from Friends.")
                }
            }
    }

    private var directory: some View {
        VStack(alignment: .leading, spacing: 12) {
            if initialMessageRouteUnavailable {
                infoCard(title: "Circle message unavailable.",
                    text: "This message can no longer be opened.")
            }
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Your circles").font(.headline.weight(.semibold)).foregroundStyle(ink)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("creator-circle-directory-heading")
                }
                Spacer()
                if !directoryLoading && !directoryFailed {
                    Button { Task { await loadDirectory() } } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.body.weight(.semibold))
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(accent)
                    .accessibilityLabel("Refresh Circles")
                    .accessibilityHint("Reload your Circle access, invitations, and directory.")
                }
                if access?.create_unlocked == true {
                    Button { activeSheet = .create } label: {
                        Label("Create", systemImage: "plus")
                            .font(.footnote.weight(.bold)).frame(minHeight: 44)
                    }
                    .buttonStyle(.borderedProminent).tint(CosignTheme.purple)
                    .disabled(isActionLocked)
                }
            }
            if let notice { actionNotice(notice) }
            if accountVerified && userID == nil {
                infoCard(
                    title: "Sign in to view Circles.",
                    text: "Memberships, invitations, and messages stay private to your account."
                )
            } else if directoryLoading {
                if hasLoadedDirectory {
                    VStack(alignment: .leading, spacing: 10) {
                        directoryRefreshStatus
                        directoryContent
                    }
                } else {
                    loadingCard("Loading your Circle access…")
                }
            } else if directoryFailed {
                if hasLoadedDirectory {
                    VStack(alignment: .leading, spacing: 10) {
                        directoryRefreshFailure
                        directoryContent
                    }
                } else {
                    errorCard("Circle access and invitations could not load.", retry: {
                        Task { await loadDirectory() }
                    })
                }
            } else {
                directoryContent
            }
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder private var directoryContent: some View {
        if let access { accessCard(access) }
        if let initialInvitationID,
           !invitations.contains(where: { $0.invitation_id == initialInvitationID }) {
            infoCard(title: "This invitation isn’t available right now.",
                text: "It may have changed since you opened it. Check your current invitations below.")
                .accessibilityElement(children: .combine)
                .accessibilityFocused($unavailableInvitationFocused)
                .accessibilityAddTraits(.updatesFrequently)
        }
        if !invitations.isEmpty { invitationsSection }
        publicCircleSearchSection
        if let circleSearchResults {
            if let circleSearchResultQuery {
                Text("Results for “\(circleSearchResultQuery)”")
                    .font(.caption.weight(.medium)).foregroundStyle(muted)
            }
            if circleSearchLoading {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small).tint(accent).accessibilityHidden(true)
                    Text("Searching public Circles…").font(.caption).foregroundStyle(muted)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.updatesFrequently)
            }
            if circleSearchFailed {
                errorCard("Public Circles couldn’t be searched.", retry: {
                    Task { await searchPublicCircles() }
                })
            }
            if circleSearchResults.isEmpty && !circleSearchLoading && !circleSearchFailed {
                infoCard(title: "No public Circles match that name.",
                    text: "Try another name. Private Circles never appear in search.")
            }
            ForEach(circleSearchResults) { circle in
                circleCard(circle)
            }
        } else {
            joinedCircleSection
            let directoryCircles = circles.filter { $0.my_state != "member" }
            if !directoryCircles.isEmpty {
                Text("Browse circles").font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                    .accessibilityAddTraits(.isHeader)
                VStack(spacing: 10) {
                    ForEach(directoryCircles) { circle in
                        circleCard(circle)
                    }
                }
            }
        }
        if !circles.isEmpty || joinedCircles?.isEmpty == false || !invitations.isEmpty || circleSearchResults != nil {
            Text("Only members can read messages. Private Circles are invitation-only; reports go to staff.")
                .font(.caption).foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 2)
        }
    }

    @ViewBuilder private var joinedCircleSection: some View {
        // Keep existing memberships reachable while the paged RPC rolls out.
        let visibleCircles = joinedCircles ?? circles.filter { $0.my_state == "member" }
        if visibleCircles.isEmpty && !joinedLoading && !joinedFailed && hasLoadedDirectory {
            infoCard(title: "You haven’t joined any circles yet.",
                text: "Browse public circles or accept an invitation to get started.")
        }
        ForEach(visibleCircles) { circle in
            circleCard(circle)
        }
        if joinedLoading {
            loadingCard("Loading joined circles…")
        } else if joinedFailed {
            errorCard("Joined circles couldn’t be loaded.", retry: {
                Task { await loadJoinedCircles() }
            })
        } else if joinedCursor != nil {
            Button("Load more joined circles") {
                Task { await loadJoinedCircles() }
            }
            .font(.footnote.weight(.semibold))
            .foregroundStyle(accent)
            .frame(minHeight: 44)
            .disabled(directoryLoading)
            .accessibilityIdentifier("creator.circles.load-more-joined")
        }
    }

    private var publicCircleSearchSection: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("Find a public Circle")
                .font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                .accessibilityAddTraits(.isHeader)
            Group {
                if dynamicTypeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            circleSearchIcon
                            circleSearchField
                        }
                        HStack(spacing: 8) {
                            Spacer(minLength: 0)
                            clearCircleSearchButton
                            searchPublicCirclesButton
                        }
                    }
                } else {
                    HStack(spacing: 8) {
                        circleSearchIcon
                        circleSearchField
                        clearCircleSearchButton
                        searchPublicCirclesButton
                    }
                }
            }
            .padding(.leading, 12).padding(.trailing, 6)
            .creatorCirclePanelSurface(isDark: dark, inset: true, radius: 14)
            Text("Search names with 2–48 characters. Public Circles require approval to join; private Circles stay invitation-only.")
                .font(.caption).foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
            if !circleSearchText.isEmpty && !canSearchCircles {
                Text("Use 2–48 characters to search.")
                    .font(.footnote).foregroundStyle(muted)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var circleSearchIcon: some View {
        Image(systemName: "magnifyingglass")
            .foregroundStyle(muted).accessibilityHidden(true)
    }

    private var circleSearchField: some View {
        TextField("Circle name", text: $circleSearchText)
            .textInputAutocapitalization(.words)
            .autocorrectionDisabled()
            .submitLabel(.search)
            .accessibilityLabel("Search public Circles by name")
            .accessibilityHint("Searches public Circles only. Private Circles are never listed.")
            .onSubmit { Task { await searchPublicCircles() } }
    }

    @ViewBuilder
    private var clearCircleSearchButton: some View {
        if circleSearchResults != nil {
            Button {
                clearCircleSearch()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .frame(width: 40, height: 44)
            }
            .buttonStyle(.plain).foregroundStyle(muted)
            .accessibilityLabel("Clear Circle search")
        }
    }

    private var searchPublicCirclesButton: some View {
        Button {
            Task { await searchPublicCircles() }
        } label: {
            if circleSearchLoading {
                ProgressView().tint(.white).frame(width: 44, height: 44)
            } else {
                Image(systemName: "arrow.right")
                    .font(.body.weight(.semibold)).frame(width: 44, height: 44)
            }
        }
        .buttonStyle(.borderedProminent).tint(CosignTheme.purple)
        .disabled(!canSearchCircles || circleSearchLoading || userID == nil)
        .accessibilityLabel("Search public Circles")
    }

    @MainActor private func clearCircleSearch() {
        circleSearchRequestID = UUID()
        circleSearchText = ""
        circleSearchResults = nil
        circleSearchResultQuery = nil
        circleSearchLoading = false
        circleSearchFailed = false
    }

    @MainActor private func searchPublicCircles() async {
        guard canSearchCircles, let expectedOwnerID = userID else { return }
        let query = circleSearchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let requestID = UUID()
        circleSearchRequestID = requestID
        circleSearchLoading = true
        circleSearchFailed = false
        defer {
            if circleSearchRequestID == requestID {
                circleSearchLoading = false
            }
        }
        guard await isCurrentOwner(expectedOwnerID) else {
            clearAccountScopedDataAfterOwnerCheckFailure(expectedOwnerID: expectedOwnerID)
            return
        }
        do {
            let results = try await CreatorCirclesService.searchPublic(
                query, expectedOwnerID: expectedOwnerID
            )
            guard circleSearchRequestID == requestID, userID == expectedOwnerID else { return }
            circleSearchResults = results
            circleSearchResultQuery = query
            circleSearchFailed = false
        } catch {
            guard circleSearchRequestID == requestID, userID == expectedOwnerID else { return }
            guard await isCurrentOwner(expectedOwnerID) else {
                clearAccountScopedDataAfterOwnerCheckFailure(expectedOwnerID: expectedOwnerID)
                return
            }
            circleSearchFailed = true
        }
    }

    private var directoryRefreshStatus: some View {
        HStack(spacing: 8) {
            ProgressView().tint(accent).accessibilityHidden(true)
            Text("Refreshing circles…").font(.caption).foregroundStyle(muted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.updatesFrequently)
    }

    private var directoryRefreshFailure: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 6) {
                    directoryRefreshFailureMessage
                    directoryRefreshRetryButton
                }
            } else {
                HStack(alignment: .center, spacing: 10) {
                    directoryRefreshFailureMessage
                    Spacer(minLength: 4)
                    directoryRefreshRetryButton
                }
            }
        }
        .padding(.horizontal, 12).frame(maxWidth: .infinity, alignment: .leading)
        .creatorCirclePanelSurface(isDark: dark, inset: true, radius: 14)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.updatesFrequently)
    }

    private var directoryRefreshFailureMessage: some View {
        Label("Couldn’t refresh. Showing previous results.", systemImage: "exclamationmark.triangle.fill")
            .font(.caption).foregroundStyle(dark ? CosignTheme.darkWarningInk : CosignTheme.warningInk)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var directoryRefreshRetryButton: some View {
        Button("Retry") { Task { await loadDirectory() } }
            .font(.footnote.weight(.semibold)).frame(minHeight: 44)
    }

    private var invitationsSection: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                Image(systemName: "envelope.fill").foregroundStyle(accent).accessibilityHidden(true)
                Text("Invitations").font(.headline).foregroundStyle(ink)
            }
            .accessibilityAddTraits(.isHeader)
            ForEach(invitations) { invitation in
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .top, spacing: 11) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(invitation.circle_name).font(.headline).foregroundStyle(ink)
                                .accessibilityFocused(
                                    $focusedInvitationID, equals: invitation.invitation_id
                                )
                            Text("\(focusTitle(invitation.focus, other: invitation.other_focus)) · @\(invitation.inviter_handle)")
                                .font(.caption).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                    }
                    Text(invitation.purpose).font(.footnote).foregroundStyle(ink)
                        .fixedSize(horizontal: false, vertical: true)
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 9) {
                            acceptInvitationButton(invitation)
                            declineInvitationButton(invitation)
                        }
                        VStack(spacing: 7) {
                            acceptInvitationButton(invitation)
                            declineInvitationButton(invitation)
                        }
                    }
                }
                .padding(14)
                .creatorCirclePanelSurface(isDark: dark, inset: true, radius: 16)
                .overlay {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(
                            initialInvitationID == invitation.invitation_id
                                ? accent.opacity(0.9) : (dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder),
                            lineWidth: initialInvitationID == invitation.invitation_id ? 2 : 1
                        )
                }
                .id(invitation.invitation_id)
            }
        }
    }

    private func acceptInvitationButton(_ invitation: CreatorCircleInvitation) -> some View {
        Button {
            Task {
                let result = await submit(.inviteResponse(
                    invitationID: invitation.invitation_id, action: "accept"),
                    success: "You joined the Circle.")
                if let id = result?.circleID { await openCircle(id) }
            }
        } label: {
            Label("Accept", systemImage: "checkmark")
                .font(.footnote.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 46)
        }
        .buttonStyle(.borderedProminent).tint(CosignTheme.purple)
        .disabled(isActionLocked)
    }

    private func declineInvitationButton(_ invitation: CreatorCircleInvitation) -> some View {
        Button(role: .cancel) {
            Task { _ = await submit(.inviteResponse(
                invitationID: invitation.invitation_id, action: "decline"),
                success: "Invitation declined.") }
        } label: {
            Text("Decline").font(.footnote.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 46)
        }
        .buttonStyle(.bordered).disabled(isActionLocked)
    }

    private func circleCard(_ circle: CreatorCircle) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                CircleMark(name: circle.name, tint: circleTint(for: circle.circle_id), size: 46)
                VStack(alignment: .leading, spacing: 5) {
                    Text(circle.name).font(.headline).foregroundStyle(ink)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 6) {
                        Text(focusTitle(circle.focus, other: circle.other_focus))
                        Label(circle.visibility == .private ? "Private" : "Public",
                              systemImage: circle.visibility == .private ? "lock.fill" : "globe")
                    }
                    .font(.caption.weight(.medium)).foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            Text(circle.purpose).font(.subheadline).foregroundStyle(ink)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 3)
                .fixedSize(horizontal: false, vertical: true)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    circleMembershipSummary(circle)
                    Spacer(minLength: 4)
                    circleAction(circle)
                }
                VStack(alignment: .leading, spacing: 8) {
                    circleMembershipSummary(circle)
                    circleAction(circle).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .padding(15)
        .creatorCirclePanelSurface(isDark: dark, radius: 18)
    }

    private func circleMembershipSummary(_ circle: CreatorCircle) -> some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 8) {
                    Label("\(circle.member_count) members", systemImage: "person.2.fill")
                        .font(.caption.weight(.medium).monospacedDigit()).foregroundStyle(muted)
                        .fixedSize(horizontal: false, vertical: true)
                    if let role = circle.my_role {
                        circleRoleBadge(role)
                    }
                }
            } else {
                HStack(spacing: 8) {
                    Label("\(circle.member_count) members", systemImage: "person.2.fill")
                        .font(.caption.weight(.medium).monospacedDigit()).foregroundStyle(muted)
                        .fixedSize(horizontal: true, vertical: false)
                    if let role = circle.my_role {
                        circleRoleBadge(role)
                    }
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(circle.member_count) members\(circle.my_role.map { ", \($0.rawValue)" } ?? "")")
    }

    private func circleRoleBadge(_ role: CreatorCircleRole) -> some View {
        Text(role.rawValue.capitalized)
            .font(.caption2.weight(.semibold)).foregroundStyle(accent)
            .padding(.horizontal, 9).frame(minHeight: 28)
            .background(CosignTheme.selectionSurface(isDark: dark), in: Capsule())
    }

    @ViewBuilder private func circleAction(_ circle: CreatorCircle) -> some View {
        if circle.my_state == "member" {
            Button { Task { await openCircle(circle.circle_id) } } label: {
                Text(circle.state == "closed" ? "Open read-only Circle" : "Open Circle")
                    .font(.footnote.weight(.semibold)).frame(minWidth: 132, minHeight: 44)
            }
            .buttonStyle(.borderedProminent).tint(CosignTheme.purple)
        } else if circle.my_state == "requested" {
            Label("Request sent · awaiting approval", systemImage: "clock")
                .font(.footnote.weight(.semibold)).foregroundStyle(muted)
                .frame(minHeight: 44)
        } else if circle.my_state == "invited" {
            Label("Invitation pending", systemImage: "envelope")
                .font(.footnote.weight(.semibold)).foregroundStyle(muted)
                .frame(minHeight: 44)
        } else if circle.can_join {
            Button {
                Task {
                    let result = await submit(.circle(.join, circleID: circle.circle_id),
                        success: "Join request sent to Circle moderators.")
                    if result?.membershipState == "member", let id = result?.circleID {
                        notice = "You’re already a member of this Circle."
                        await openCircle(id)
                    }
                }
            } label: {
                Text("Request to join")
                    .font(.footnote.weight(.semibold)).frame(minWidth: 132, minHeight: 44)
            }
            .buttonStyle(.borderedProminent).tint(CosignTheme.purple)
            .disabled(isActionLocked)
        } else if circle.visibility == .public {
            Label("Join unlocks at 25%", systemImage: "lock.fill")
                .font(.footnote.weight(.semibold)).foregroundStyle(muted)
                .frame(minHeight: 44)
        }
    }

    private var roomContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Button { closeCircleRoom() } label: {
                    Label("All circles", systemImage: "chevron.left")
                        .font(.footnote.weight(.semibold))
                }
                .buttonStyle(.plain).foregroundStyle(accent).frame(minHeight: 44, alignment: .leading)
                Spacer()
                if room != nil && !roomLoading && !roomFailed, let selectedCircleID {
                    Button { Task { await loadRoom(selectedCircleID) } } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.body.weight(.semibold))
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).foregroundStyle(accent)
                    .accessibilityLabel("Refresh Circle room")
                    .accessibilityHint("Reload messages, members, and Circle details.")
                }
            }
            if resumeValidationInProgress {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small).tint(accent).accessibilityHidden(true)
                    Text("Checking Circle access…").font(.caption).foregroundStyle(muted)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.updatesFrequently)
            }
            if roomLoading {
                loadingCard("Loading Circle room…")
            } else if roomUnavailable {
                infoCard(title: "This Circle isn’t available.",
                    text: "Only current Circle members can open the room.")
            } else if roomFailed || room == nil {
                errorCard("This Circle room could not load.", retry: {
                    if let selectedCircleID { Task { await loadRoom(selectedCircleID) } }
                })
            } else if let room {
                if initialMessageRouteUnavailable {
                    infoCard(title: "Circle message unavailable.",
                        text: "This message can no longer be opened.")
                }
                circleRoomHeader(room)
                if room.state == "closed" {
                    HStack(alignment: .top, spacing: 9) {
                        Image(systemName: "lock.fill").foregroundStyle(muted).accessibilityHidden(true)
                        Text("Closed Circle · history is read-only.")
                            .font(.footnote).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                    .creatorCirclePanelSurface(isDark: dark, inset: true, radius: 14)
                }
                if let notice { actionNotice(notice) }
                if room.circle_id == initialCircleID, initialJoinRequestNoticeID != nil,
                   scenePhase == .active, !resumeValidationInProgress {
                    notifiedJoinRequestCard(room)
                }
                if visibleChannels.isEmpty {
                    infoCard(title: "No active channels.",
                        text: "This Circle has no channels available to open.")
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(visibleChannels) { channel in
                                Button {
                                    selectedChannelID = channel.channel_id
                                } label: {
                                    HStack(spacing: 6) {
                                        if channel.kind == "announcements" {
                                            Image(systemName: "megaphone.fill").accessibilityHidden(true)
                                        }
                                        Text(channel.title).lineLimit(1)
                                        if channel.state == "archived" {
                                            Text("Archived")
                                                .font(.caption2.weight(.medium))
                                                .foregroundStyle(selectedChannelID == channel.channel_id ? .white.opacity(0.82) : muted)
                                        }
                                    }
                                    .font(.footnote.weight(.semibold))
                                    .foregroundStyle(selectedChannelID == channel.channel_id ? .white : ink)
                                    .padding(.horizontal, 14).frame(minHeight: 44)
                                    .background(selectedChannelID == channel.channel_id
                                        ? accent : surface,
                                        in: Capsule())
                                    .overlay(Capsule().strokeBorder(
                                        selectedChannelID == channel.channel_id
                                            ? accent : (dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder),
                                        lineWidth: 1
                                    ))
                                }
                                .buttonStyle(.plain)
                                    .accessibilityAddTraits(selectedChannelID == channel.channel_id ? .isSelected : [])
                            }
                        }
                        .padding(.vertical, 2)
                    }
                    messagePanel(room)
                }
                if canManage && room.state == "active" {
                    DisclosureGroup(isExpanded: $channelManagementExpanded) {
                        channelControls(room)
                    } label: {
                        Label("Manage channels", systemImage: "slider.horizontal.3")
                            .font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                    }
                    .tint(accent).padding(14)
                    .creatorCirclePanelSurface(isDark: dark, inset: true, radius: 16)
                }
                if role == .owner && room.state == "active" {
                    DisclosureGroup(isExpanded: $membershipSettingsExpanded) {
                        VStack(alignment: .leading, spacing: 10) {
                            Label(
                                room.invite_policy == "members"
                                    ? "Any member can invite accepted Cosign friends."
                                    : "Only the owner and moderators can invite accepted Cosign friends.",
                                systemImage: "person.badge.plus"
                            )
                            .font(.footnote).foregroundStyle(muted)
                            .fixedSize(horizontal: false, vertical: true)
                            Button(room.invite_policy == "members"
                                ? "Limit invitations to managers"
                                : "Allow all members to invite") {
                                confirmation = .updateInvitePolicy(
                                    room.circle_id,
                                    expected: room.invite_policy,
                                    updated: room.invite_policy == "members"
                                        ? "managers_only" : "members"
                                )
                            }
                            .font(.footnote.weight(.semibold))
                            .frame(minHeight: 44)
                            .disabled(isActionLocked)
                            .accessibilityIdentifier("creator-circle-invite-policy-update")
                            .accessibilityHint("Changes who may invite accepted Cosign friends to this Circle.")
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    } label: {
                        Label("Membership settings", systemImage: "person.2.badge.gearshape")
                            .font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                    }
                    .tint(accent).padding(14)
                    .creatorCirclePanelSurface(isDark: dark, inset: true, radius: 16)
                }
                if canInvite && room.state == "active" {
                    DisclosureGroup(isExpanded: $inviteExpanded) {
                        inviteControl(room)
                    } label: {
                        Label("Invite a friend", systemImage: "person.badge.plus")
                            .font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                    }
                    .tint(accent).padding(14)
                    .creatorCirclePanelSurface(isDark: dark, inset: true, radius: 16)
                }
                if canManage && room.state == "active" && room.visibility == .public {
                    DisclosureGroup(isExpanded: $joinRequestsExpanded) {
                        joinRequestsPanel(room)
                    } label: {
                        HStack {
                            Label("Join requests", systemImage: "person.crop.circle.badge.questionmark")
                                .font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                            Spacer()
                            if !joinRequests.isEmpty {
                                Text(joinRequestCursor == nil ? "\(joinRequests.count)" : "\(joinRequests.count) loaded")
                                    .font(.caption.weight(.semibold).monospacedDigit()).foregroundStyle(muted)
                            }
                        }
                    }
                    .tint(accent).padding(14)
                    .creatorCirclePanelSurface(isDark: dark, inset: true, radius: 16)
                    .onChange(of: joinRequestsExpanded) { _, expanded in
                        guard expanded, room.circle_id == initialCircleID, initialJoinRequestNoticeID != nil,
                              !roomLoading, joinRequests.isEmpty, !joinRequestsFailed,
                              let expectedOwnerID = userID else { return }
                        let requestID = roomRequestID
                        Task { await loadJoinRequests(room.circle_id, requestID: requestID,
                                                      expectedOwnerID: expectedOwnerID) }
                    }
                }
                DisclosureGroup(isExpanded: $membersExpanded) {
                    membersPanel(room)
                } label: {
                    HStack {
                        Label("Members", systemImage: "person.2.fill")
                            .font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                        Spacer()
                        Text("\(room.member_count)")
                            .font(.caption.weight(.semibold).monospacedDigit()).foregroundStyle(muted)
                    }
                }
                .tint(accent).padding(14)
                .creatorCirclePanelSurface(isDark: dark, inset: true, radius: 16)
                if role == .owner && room.state == "active" {
                    Button("Close circle", role: .destructive) {
                        confirmation = .close(room.circle_id)
                    }.disabled(isActionLocked)
                } else if role != nil && role != .owner && room.state == "active" {
                    Button("Leave circle", role: .destructive) {
                        confirmation = .leave(room.circle_id)
                    }.disabled(isActionLocked)
                }
            }
        }
        .padding(.vertical, 4)
    }

    private func circleRoomHeader(_ room: CreatorCircleRoom) -> some View {
        HStack(alignment: .top, spacing: 13) {
            CircleMark(name: room.name, tint: circleTint(for: room.circle_id), size: 56)
            VStack(alignment: .leading, spacing: 8) {
                Text(room.name).font(.title3.weight(.bold)).foregroundStyle(ink)
                    .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 7) {
                        Text(focusTitle(room.focus, other: room.other_focus))
                        Label(room.visibility == .private ? "Private" : "Public",
                          systemImage: room.visibility == .private ? "lock.fill" : "globe")
                }
                .font(.caption.weight(.medium)).foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
                Text(room.purpose).font(.footnote).foregroundStyle(ink)
                    .fixedSize(horizontal: false, vertical: true)
                Label("Only Circle members can read messages.", systemImage: "lock.fill")
                    .font(.caption).foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 2).padding(.vertical, 5)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func messagePanel(_ room: CreatorCircleRoom) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if let selectedChannel, selectedChannel.kind == "announcements", !canManage {
                Label("Only Circle managers can post announcements.", systemImage: "megaphone.fill")
                    .font(.caption).foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if mentionCheckFailed {
                errorCard("Couldn’t check the mentioned message.", retry: { Task { await retryMessageLoad() } })
            }
            if scenePhase == .active, let mentionedMessage,
               !messages.contains(where: { $0.message_id == mentionedMessage.message_id }) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Mentioned message").font(.subheadline.weight(.semibold))
                        .accessibilityAddTraits(.isHeader)
                    Text(mentionedMessage.display_name).font(.caption.weight(.semibold)).foregroundStyle(muted)
                    Text(verbatim: mentionedMessage.body).font(.body).foregroundStyle(ink)
                        .textSelection(.enabled)
                    Text(Self.timestamp(mentionedMessage.sent_at)).font(.caption2).foregroundStyle(muted)
                }
                .fixedSize(horizontal: false, vertical: true)
                .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                .creatorCirclePanelSurface(isDark: dark, inset: true, radius: 14)
                .id(mentionedMessage.message_id)
            }
            if messagesLoading && messages.isEmpty {
                loadingCard("Loading messages…")
            } else if messagesFailed && messages.isEmpty {
                errorCard("Messages could not load.", retry: { Task { await retryMessageLoad() } })
            } else {
                if messagesRefreshing {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small).tint(accent).accessibilityHidden(true)
                        Text("Checking for new messages…").font(.caption).foregroundStyle(muted)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.updatesFrequently)
                }
                if messagesFailed {
                    HStack(alignment: .center, spacing: 9) {
                        Label("Couldn’t refresh messages. Showing previous messages.", systemImage: "exclamationmark.triangle.fill")
                            .font(.caption).foregroundStyle(dark ? CosignTheme.darkWarningInk : CosignTheme.warningInk)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 4)
                        Button("Retry") { Task { await retryMessageLoad() } }
                            .font(.footnote.weight(.semibold)).frame(minHeight: 44)
                    }
                    .padding(.horizontal, 12)
                    .creatorCirclePanelSurface(isDark: dark, inset: true, radius: 14)
                    .accessibilityElement(children: .contain)
                    .accessibilityAddTraits(.updatesFrequently)
                }
                if messages.isEmpty && visibleMessageEcho == nil {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("No messages yet")
                            .font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                            .accessibilityAddTraits(.isHeader)
                    }
                    .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
                    .padding(.vertical, 8)
                } else {
                if messageCursor != nil {
                    Button(loadingOlder ? "Loading older messages…" : olderFailed ? "Try loading older messages" : "Load older messages") {
                        Task { await loadOlderMessages() }
                    }
                    .font(.footnote.weight(.semibold)).disabled(loadingOlder || isActionLocked)
                }
                ForEach(messages) { message in
                    messageCard(message, circle: room)
                        .id(message.message_id)
                }
                if let echo = visibleMessageEcho {
                    messageEchoCard(echo)
                }
                }
            }
            if canPost, selectedChannel != nil {
                HStack(alignment: .bottom, spacing: 8) {
                    circleMessageField(room)
                    sendCircleMessageButton(room)
                }
                .padding(.top, 4)
                if !messageDraft.isEmpty {
                    Text("\(messageDraftCharacterCount)/1,200")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(messageDraftCharacterCount > 1_100
                            ? (dark ? CosignTheme.darkWarningInk : CosignTheme.warningInk) : muted)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        .accessibilityLabel("\(messageDraftCharacterCount) of 1,200 characters")
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 3)
    }

    private func circleMessageField(_ room: CreatorCircleRoom) -> some View {
        TextField("Write to the Circle", text: $messageDraft, axis: .vertical)
            .lineLimit(1...4).padding(.horizontal, 13).padding(.vertical, 11)
            .background(surface, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 15, style: .continuous)
                .strokeBorder(dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder, lineWidth: 1))
            .disabled(isActionLocked)
            .focused($circleMessageFocused)
            .submitLabel(.send)
            .onSubmit { sendCircleMessage(room) }
            .accessibilityLabel("Circle message")
            .accessibilityHint("Visible to Circle members. Up to 1,200 characters.")
    }

    private func sendCircleMessageButton(_ room: CreatorCircleRoom) -> some View {
        Button {
            sendCircleMessage(room)
        } label: {
            HStack(spacing: 7) {
                if busy && pending?.operation == .sendMessage {
                    ProgressView().tint(dark ? CosignTheme.darkCanvas : .white).accessibilityHidden(true)
                } else {
                    Image(systemName: "arrow.up").accessibilityHidden(true)
                }
                Text(busy && pending?.operation == .sendMessage ? "Sending" : "Send")
                    .font(.footnote.weight(.semibold))
            }
            .padding(.horizontal, 16).frame(minHeight: 46)
        }
        .buttonStyle(.borderedProminent).tint(CosignTheme.purple)
        .disabled(isActionLocked || messageDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || messageDraftCharacterCount > 1_200)
        .accessibilityLabel(busy && pending?.operation == .sendMessage ? "Sending message" : "Send Circle message")
        .accessibilityHint("Visible to Circle members")
    }

    private func sendCircleMessage(_ room: CreatorCircleRoom) {
        let body = messageDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !isActionLocked, let channel = selectedChannelID, !body.isEmpty else { return }
        guard CreatorCircleTextLimit.count(body) <= 1_200 else {
            notice = "Messages are limited to 1,200 characters."
            actionFailed = false
            return
        }
        Task {
            let attempt = CreatorCircleActionAttempt.message(
                circleID: room.circle_id, channelID: channel, body: body
            )
            _ = await submit(attempt, success: "Message sent.")
        }
    }

    private func makeMessageDraftSession(
        userID: UUID, circleID: UUID, channelID: UUID
    ) -> CreatorCircleMessageDraftSession {
        let scope = "creator-circle:\(circleID.uuidString.lowercased()):" +
            "channel:\(channelID.uuidString.lowercased())"
        return CreatorCircleMessageDraftSession(
            userID: userID, circleID: circleID, channelID: channelID, scope: scope
        )
    }

    private func isCurrentMessageDraftSession(
        _ session: CreatorCircleMessageDraftSession
    ) -> Bool {
        messageDraftSession?.matches(session) == true &&
            accountVerified && userID == session.userID &&
            selectedCircleID == session.circleID && selectedChannelID == session.channelID &&
            canPost && pending == nil
    }

    @MainActor private func restoreMessageDraft(circleID: UUID, channelID: UUID) async {
        guard let ownerID = userID, accountVerified,
              selectedCircleID == circleID, selectedChannelID == channelID,
              canPost, pending == nil else { return }
        let session = makeMessageDraftSession(
            userID: ownerID, circleID: circleID, channelID: channelID
        )
        if messageDraftSession?.matches(session) == true { return }
        let requestID = UUID()
        messageDraftRequestID = requestID
        guard await isCurrentOwner(ownerID) else {
            clearAccountScopedDataAfterOwnerCheckFailure(expectedOwnerID: ownerID)
            return
        }
        guard requestID == messageDraftRequestID,
              accountVerified, userID == ownerID,
              selectedCircleID == circleID, selectedChannelID == channelID,
              canPost, pending == nil else { return }

        messageDraftSession = session
        // If the Creator started typing before the Keychain read completed,
        // preserve that newer input and save it into this exact conversation.
        if !messageDraft.isEmpty {
            scheduleMessageDraftSave()
            return
        }
        do {
            guard let saved = try ConversationDraftStore.load(
                userID: ownerID, scope: session.scope
            ) else { return }
            guard requestID == messageDraftRequestID,
                  isCurrentMessageDraftSession(session) else { return }
            guard CreatorCircleTextLimit.count(saved) <= 1_200 else {
                try ConversationDraftStore.clear(userID: ownerID, scope: session.scope)
                notice = "An older draft exceeded this channel’s message limit and was cleared."
                return
            }
            messageDraft = saved
        } catch {
            notice = "Your saved Circle draft couldn’t be restored from this device."
        }
    }

    @MainActor private func scheduleMessageDraftSave() {
        guard let session = messageDraftSession,
              pending == nil, messageDraftCharacterCount <= 1_200,
              isCurrentMessageDraftSession(session) else { return }
        let value = messageDraft
        messageDraftSaveTask?.cancel()
        messageDraftSaveTask = Task { @MainActor in
            do {
                try await Task.sleep(nanoseconds: 400_000_000)
            } catch {
                return
            }
            guard !Task.isCancelled, messageDraft == value,
                  isCurrentMessageDraftSession(session) else { return }
            guard await isCurrentOwner(session.userID) else {
                clearAccountScopedDataAfterOwnerCheckFailure(expectedOwnerID: session.userID)
                return
            }
            guard !Task.isCancelled, messageDraft == value,
                  isCurrentMessageDraftSession(session) else { return }
            do {
                if value.isEmpty {
                    try ConversationDraftStore.clear(userID: session.userID, scope: session.scope)
                } else {
                    try ConversationDraftStore.save(value, userID: session.userID, scope: session.scope)
                }
            } catch {
                notice = "Your Circle draft couldn’t be saved securely on this device."
            }
            if messageDraftSession?.matches(session) == true {
                messageDraftSaveTask = nil
            }
        }
    }

    @MainActor private func flushMessageDraft() {
        messageDraftSaveTask?.cancel()
        messageDraftSaveTask = nil
        guard let session = messageDraftSession,
              session.userID == userID, pending == nil,
              messageDraftCharacterCount <= 1_200 else { return }
        do {
            if messageDraft.isEmpty {
                try ConversationDraftStore.clear(userID: session.userID, scope: session.scope)
            } else {
                try ConversationDraftStore.save(messageDraft, userID: session.userID, scope: session.scope)
            }
        } catch {
            notice = "Your Circle draft couldn’t be saved securely on this device."
        }
    }

    @MainActor private func clearMessageDraft(for attempt: CreatorCircleActionAttempt, userID: UUID) {
        guard let circleID = attempt.circleID, let channelID = attempt.channelID else { return }
        let session = makeMessageDraftSession(
            userID: userID, circleID: circleID, channelID: channelID
        )
        do {
            try ConversationDraftStore.clear(userID: userID, scope: session.scope)
        } catch {
            if messageDraftSession?.matches(session) == true {
                notice = "Message sent, but its saved draft couldn’t be cleared. Check the room before sending it again."
            }
            return
        }
        guard messageDraftSession?.matches(session) == true else { return }
        messageDraftSaveTask?.cancel()
        messageDraftSaveTask = nil
        messageDraftRequestID = UUID()
        messageDraftSession = nil
        if messageDraft.trimmingCharacters(in: .whitespacesAndNewlines) == attempt.body {
            messageDraft = ""
        }
    }

    private func messageCard(_ message: CreatorCircleMessage, circle: CreatorCircleRoom) -> some View {
        let isMine = message.profile_id == viewerProfileID
        let isNotificationTarget = locatedInitialMessageID == message.message_id
        return HStack(alignment: .bottom, spacing: 8) {
            if !isMine {
                CreatorFriendAvatar(
                    name: message.display_name, profileID: message.profile_id,
                    avatarPath: message.avatar_path, size: 34
                )
            }
            VStack(alignment: isMine ? .trailing : .leading, spacing: 5) {
                Group {
                    if dynamicTypeSize.isAccessibilitySize {
                        HStack(alignment: .top, spacing: 8) {
                            VStack(alignment: isMine ? .trailing : .leading, spacing: 3) {
                                Text(isMine ? "You" : message.display_name)
                                    .font(.caption.weight(.semibold)).foregroundStyle(muted)
                                    .fixedSize(horizontal: false, vertical: true)
                                Text("@\(message.handle)")
                                    .font(.caption2).foregroundStyle(muted)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .frame(maxWidth: .infinity, alignment: isMine ? .trailing : .leading)
                            messageActionsMenu(message, circle: circle)
                        }
                    } else {
                        HStack(spacing: 6) {
                            Text(isMine ? "You" : message.display_name)
                                .font(.caption.weight(.semibold)).foregroundStyle(muted)
                            Text("@\(message.handle)").font(.caption2).foregroundStyle(muted)
                            messageActionsMenu(message, circle: circle)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: isMine ? .trailing : .leading)
                Text(message.body).font(.body)
                    .foregroundStyle(isMine ? (dark ? CosignTheme.darkInk : Color.white) : ink)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14).padding(.vertical, 11)
                    .background(isMine ? accent.opacity(dark ? 0.34 : 0.92) : surface,
                                in: RoundedRectangle(cornerRadius: 17, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 17, style: .continuous)
                        .strokeBorder(isMine ? accent.opacity(0.42) :
                            (dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder), lineWidth: 1))
                Text(Self.timestamp(message.sent_at)).font(.caption2).foregroundStyle(muted)
                    .frame(maxWidth: .infinity, alignment: isMine ? .trailing : .leading)
            }
            .frame(maxWidth: 500, alignment: isMine ? .trailing : .leading)
            if isMine { Spacer(minLength: 28) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(maxWidth: .infinity, alignment: isMine ? .trailing : .leading)
        .padding(isNotificationTarget ? 7 : 0)
        .background(isNotificationTarget ? accent.opacity(dark ? 0.12 : 0.08) : .clear,
                    in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay {
            if isNotificationTarget {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(accent.opacity(0.48), lineWidth: 1)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityHint(isNotificationTarget ? "Opened from a Circle mention notification." : "")
    }

    @ViewBuilder
    private func messageActionsMenu(
        _ message: CreatorCircleMessage, circle: CreatorCircleRoom
    ) -> some View {
        if !message.is_redacted {
            Menu {
                Button("Report message", systemImage: "flag") {
                    activeSheet = .report(circleID: circle.circle_id, profileID: nil, messageID: message.message_id)
                }
                if let ownerID = userID, let channelID = selectedChannelID,
                   let viewerProfileID, viewerProfileID != message.profile_id {
                    Button("Block Creator", systemImage: "hand.raised", role: .destructive) {
                        confirmation = .blockCreator(CreatorCircleBlockTarget(
                            ownerID: ownerID, circleID: circle.circle_id, channelID: channelID,
                            profileID: message.profile_id, messageID: message.message_id
                        ))
                    }
                    .disabled(isActionLocked || !accountVerified)
                }
                if canManage {
                    Button("Remove message", systemImage: "trash", role: .destructive) {
                        confirmation = .redact(circle.circle_id, message.message_id)
                    }
                }
            } label: {
                Image(systemName: "ellipsis.circle.fill").frame(width: 44, height: 44)
            }
            .accessibilityLabel("Message actions")
        }
    }

    private func messageEchoCard(_ echo: CreatorCircleMessageEcho) -> some View {
        VStack(alignment: .trailing, spacing: 5) {
            Text("You")
                .font(.caption.weight(.semibold)).foregroundStyle(muted)
            Text(echo.body).font(.body)
                .foregroundStyle(dark ? CosignTheme.darkInk : Color.white)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 14).padding(.vertical, 11)
                .background(accent.opacity(dark ? 0.34 : 0.92),
                            in: RoundedRectangle(cornerRadius: 17, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 17, style: .continuous)
                    .strokeBorder(accent.opacity(0.42), lineWidth: 1))
            Text(echo.status.label).font(.caption2).foregroundStyle(muted)
        }
        .frame(maxWidth: 500, alignment: .trailing)
        .frame(maxWidth: .infinity, alignment: .trailing)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Your message. \(echo.body). \(echo.status.label)")
        .accessibilityIdentifier("creator.circle.message-echo")
    }

    private func channelControls(_ room: CreatorCircleRoom) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    channelNameField
                    addChannelButton(room)
                }
                VStack(spacing: 8) {
                    channelNameField
                    addChannelButton(room).frame(maxWidth: .infinity)
                }
            }
            if !CreatorCircleChannelLimitPolicy.canCreate(activeChannelCount: activeChannelCount) {
                Label("This Circle has reached its five-channel limit.", systemImage: "checkmark.circle")
                    .font(.caption)
                    .foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("creator.circle.channel-limit")
            }
            if selectedChannel?.kind == "custom", selectedChannel?.state == "active" {
                Button("Archive channel", role: .destructive) {
                    guard let channelID = selectedChannelID else { return }
                    Task {
                        _ = await submit(.action(.archiveChannel, circleID: room.circle_id,
                            channelID: channelID), success: "Channel archived.")
                    }
                }.disabled(isActionLocked).frame(minHeight: 44)
            }
        }
    }

    private var channelNameField: some View {
        TextField("New channel name", text: $channelName)
            .textFieldStyle(.roundedBorder).textInputAutocapitalization(.words)
            .accessibilityLabel("New channel name")
    }

    private func addChannelButton(_ room: CreatorCircleRoom) -> some View {
        Button {
            let name = channelName.trimmingCharacters(in: .whitespacesAndNewlines)
            guard (2...32).contains(CreatorCircleTextLimit.count(name)) else { return }
            Task {
                if await submit(.channel(circleID: room.circle_id, name: name), success: "Channel created.") != nil {
                    channelName = ""
                        }
                    }
        } label: {
            Label("Add channel", systemImage: "plus")
                .font(.footnote.weight(.semibold)).frame(minWidth: 120, minHeight: 44)
        }
        .buttonStyle(.bordered)
        .disabled(isActionLocked || !CreatorCircleChannelLimitPolicy.canCreate(activeChannelCount: activeChannelCount)
            || CreatorCircleTextLimit.count(channelName.trimmingCharacters(in: .whitespacesAndNewlines)) < 2)
    }

    private func inviteControl(_ room: CreatorCircleRoom) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    inviteHandleField
                    inviteFriendButton(room)
                }
                VStack(spacing: 8) {
                    inviteHandleField
                    inviteFriendButton(room).frame(maxWidth: .infinity)
                }
            }
            if let inviteNotice { Text(inviteNotice).font(.caption).foregroundStyle(muted).accessibilityAddTraits(.updatesFrequently) }
        }
    }

    private var inviteHandleField: some View {
        TextField("Friend’s @username", text: $inviteHandle)
            .textInputAutocapitalization(.never).autocorrectionDisabled()
            .textFieldStyle(.roundedBorder).accessibilityLabel("Friend’s Cosign username")
            .disabled(isActionLocked || inviteSearching)
    }

    private func inviteFriendButton(_ room: CreatorCircleRoom) -> some View {
        Button { Task { await inviteFriend(room) } } label: {
            Label(inviteSearching ? "Checking friend…" : "Invite",
                  systemImage: inviteSearching ? "hourglass" : "paperplane")
                .font(.footnote.weight(.semibold)).frame(minWidth: 110, minHeight: 44)
        }
        .buttonStyle(.bordered)
        .disabled(isActionLocked || inviteSearching || inviteHandle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    private func membersPanel(_ room: CreatorCircleRoom) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            if members.isEmpty {
                Text("No member details are available.")
                    .font(.footnote).foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(members) { member in
                    memberRow(member, room: room)
                    .padding(.vertical, 5)
                    if member.id != members.last?.id {
                        Rectangle().fill(dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder)
                            .frame(height: 1).accessibilityHidden(true)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func memberRow(_ member: CreatorCircleMember, room: CreatorCircleRoom) -> some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 10) {
                        memberAvatar(member)
                        memberIdentity(member)
                    }
                    HStack(spacing: 8) {
                        memberRoleBadge(member)
                        Spacer(minLength: 8)
                        memberMenu(member, room: room)
                    }
                }
            } else {
                HStack(spacing: 10) {
                    memberAvatar(member)
                    memberIdentity(member)
                    Spacer(minLength: 6)
                    memberRoleBadge(member)
                    memberMenu(member, room: room)
                }
            }
        }
    }

    private func memberAvatar(_ member: CreatorCircleMember) -> some View {
        CreatorFriendAvatar(
            name: member.display_name, profileID: member.profile_id,
            avatarPath: member.avatar_path, size: 42
        )
    }

    private func memberIdentity(_ member: CreatorCircleMember) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(member.display_name)
                .font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                .fixedSize(horizontal: false, vertical: true)
            Text("@\(member.handle)")
                .font(.caption).foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func memberRoleBadge(_ member: CreatorCircleMember) -> some View {
        Text(member.role.rawValue.capitalized)
            .font(.caption2.weight(.semibold)).foregroundStyle(accent)
            .padding(.horizontal, 9).frame(minHeight: 27)
            .background(CosignTheme.selectionSurface(isDark: dark), in: Capsule())
    }

    @ViewBuilder private func joinRequestsPanel(_ room: CreatorCircleRoom) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if joinRequests.isEmpty && !joinRequestsLoading && !joinRequestsFailed {
                Text("No requests to review.")
                    .font(.footnote).foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(joinRequests) { request in
                VStack(alignment: .leading, spacing: 10) {
                    joinRequestProfileLink(request)
                    joinRequestMetadata(request)
                    joinRequestActions(circleID: room.circle_id, profileID: request.profile_id,
                                       expectedVersion: request.membership_version)
                }
                .padding(.vertical, 4)
                if request.id != joinRequests.last?.id {
                    Rectangle().fill(dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder)
                        .frame(height: 1).accessibilityHidden(true)
                }
            }
            if joinRequestsLoading {
                ProgressView("Loading join requests…")
                    .font(.footnote)
            } else if joinRequestsFailed || joinRequestCursor != nil {
                if joinRequestsFailed {
                    Text("Join requests couldn’t load.")
                        .font(.footnote).foregroundStyle(muted)
                }
                Button(joinRequestsFailed ? "Retry" : "Load more requests") {
                    Task {
                        if joinRequestsFailed && joinRequestCursor == nil {
                            await loadRoom(room.circle_id)
                        } else if let expectedOwnerID = userID {
                            await loadJoinRequests(room.circle_id, requestID: roomRequestID,
                                                   expectedOwnerID: expectedOwnerID)
                        }
                    }
                }
                .buttonStyle(.bordered).frame(minHeight: 44)
                .disabled(isActionLocked || roomLoading)
            }
        }
    }

    @ViewBuilder private func notifiedJoinRequestCard(_ room: CreatorCircleRoom) -> some View {
        if canManage, let request = notifiedJoinRequest {
            VStack(alignment: .leading, spacing: 10) {
                Label("Join request from notification", systemImage: "person.crop.circle.badge.questionmark")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                    .accessibilityAddTraits(.isHeader)
                    .fixedSize(horizontal: false, vertical: true)
                NavigationLink {
                    CreatorFriendProfileView(profileID: request.profile_id)
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(request.display_name).font(.subheadline.weight(.semibold))
                        Text("@\(request.handle)").font(.caption).foregroundStyle(muted)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                joinRequestActions(circleID: room.circle_id, profileID: request.profile_id,
                                   expectedVersion: request.membership_version)
            }
            .padding(14)
            .creatorCirclePanelSurface(isDark: dark, inset: true, radius: 16)
            .accessibilityIdentifier("creator-circle-notified-join-request")
        } else if notifiedJoinRequestFailed {
            errorCard("The notified join request couldn’t load.", retry: {
                Task { await loadRoom(room.circle_id) }
            })
        } else {
            infoCard(title: "Join request unavailable.",
                text: "This notification no longer opens a pending request.")
        }
    }

    @ViewBuilder
    private func joinRequestProfileLink(_ request: CreatorCircleJoinRequest) -> some View {
        NavigationLink {
            CreatorFriendProfileView(profileID: request.profile_id)
        } label: {
            Group {
                if dynamicTypeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            CreatorFriendAvatar(
                                name: request.display_name,
                                profileID: request.profile_id,
                                avatarPath: request.avatar_path,
                                size: 42
                            )
                            Spacer(minLength: 8)
                            Image(systemName: "arrow.up.right")
                                .font(.caption.weight(.semibold)).foregroundStyle(accent)
                                .accessibilityHidden(true)
                        }
                        joinRequestIdentity(request)
                    }
                } else {
                    HStack(spacing: 10) {
                        CreatorFriendAvatar(
                            name: request.display_name,
                            profileID: request.profile_id,
                            avatarPath: request.avatar_path,
                            size: 42
                        )
                        joinRequestIdentity(request)
                        Spacer(minLength: 4)
                        Image(systemName: "arrow.up.right")
                            .font(.caption.weight(.semibold)).foregroundStyle(accent)
                            .accessibilityHidden(true)
                    }
                }
            }
            .frame(minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("View \(request.display_name)’s profile")
        .accessibilityHint("Opens the Creator profile before you decide.")
    }

    private func joinRequestIdentity(_ request: CreatorCircleJoinRequest) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(request.display_name)
                .font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                .fixedSize(horizontal: false, vertical: true)
            Text("@\(request.handle)")
                .font(.caption).foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private func joinRequestMetadata(_ request: CreatorCircleJoinRequest) -> some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 5) {
                    Label(request.rank_name, systemImage: "seal")
                    Label("\(request.mutual_friend_count) mutual friends", systemImage: "person.2")
                }
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        Label(request.rank_name, systemImage: "seal")
                        Text("·").accessibilityHidden(true)
                        Label("\(request.mutual_friend_count) mutual friends", systemImage: "person.2")
                    }
                    VStack(alignment: .leading, spacing: 5) {
                        Label(request.rank_name, systemImage: "seal")
                        Label("\(request.mutual_friend_count) mutual friends", systemImage: "person.2")
                    }
                }
            }
        }
        .font(.caption.weight(.medium)).foregroundStyle(muted)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func joinRequestActions(circleID: UUID, profileID: UUID, expectedVersion: Int?) -> some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(spacing: 9) {
                approveJoinRequestButton(circleID: circleID, profileID: profileID, expectedVersion: expectedVersion)
                declineJoinRequestButton(circleID: circleID, profileID: profileID, expectedVersion: expectedVersion)
            }
        } else {
            HStack(spacing: 9) {
                approveJoinRequestButton(circleID: circleID, profileID: profileID, expectedVersion: expectedVersion)
                declineJoinRequestButton(circleID: circleID, profileID: profileID, expectedVersion: expectedVersion)
            }
        }
    }

    private func approveJoinRequestButton(
        circleID: UUID, profileID: UUID, expectedVersion: Int?
    ) -> some View {
        Button {
            Task {
                _ = await submit(.joinRequestResponse(
                    circleID: circleID,
                    profileID: profileID,
                    action: "approve",
                    expectedVersion: expectedVersion
                ), success: "Creator joined the Circle.")
            }
        } label: {
            Label("Approve", systemImage: "checkmark")
                .font(.footnote.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.borderedProminent).tint(CosignTheme.purple)
        .disabled(isActionLocked || roomLoading)
    }

    private func declineJoinRequestButton(
        circleID: UUID, profileID: UUID, expectedVersion: Int?
    ) -> some View {
        Button(role: .destructive) {
            confirmation = .declineJoinRequest(
                circleID, profileID, expectedVersion: expectedVersion
            )
        } label: {
            Text("Decline")
                .font(.footnote.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.bordered)
        .disabled(isActionLocked || roomLoading)
    }

    private func memberMenu(_ member: CreatorCircleMember, room: CreatorCircleRoom) -> some View {
        Menu {
            Button("Report member", systemImage: "flag") {
                activeSheet = .report(circleID: room.circle_id, profileID: member.profile_id, messageID: nil)
            }
            if room.state == "active", role == .owner, member.role != .owner {
                Button(member.role == .moderator ? "Remove moderator" : "Make moderator") {
                    Task {
                        _ = await submit(.moderator(circleID: room.circle_id,
                            profileID: member.profile_id, makeModerator: member.role != .moderator),
                            success: member.role == .moderator ? "Moderator access removed." : "Moderator added.")
                    }
                }
                Button("Transfer ownership", role: .destructive) {
                    confirmation = .transfer(room.circle_id, member.profile_id)
                }
                Button("Remove member", role: .destructive) {
                    confirmation = .remove(room.circle_id, member.profile_id)
                }
            } else if room.state == "active", role == .moderator, member.role == .member {
                Button("Remove member", role: .destructive) {
                    confirmation = .remove(room.circle_id, member.profile_id)
                }
            }
        } label: {
            Image(systemName: "ellipsis.circle").font(.title3).frame(width: 44, height: 44)
        }
        .accessibilityLabel("Actions for @\(member.handle)")
    }

    private var createSheet: some View {
        NavigationStack {
            Form {
                if pending?.operation == .create {
                    Section("Create status") {
                        Text("Creation status is unknown. Retry the saved request.")
                            .font(.footnote).foregroundStyle(.secondary)
                        Button(busy ? "Checking…" : "Retry create") {
                            Task {
                                if let result = await retryPending(), let id = result.circleID {
                                    activeSheet = nil
                                    await openCircle(id)
                                }
                            }
                        }
                        .disabled(busy)
                    }
                } else {
                    Section("Identity") {
                        TextField("Circle name", text: $circleName).textInputAutocapitalization(.words)
                            .accessibilityLabel("Circle name")
                            .accessibilityHint("Use 3 to 48 characters.")
                        Text("3–48 characters.").font(.caption).foregroundStyle(.secondary)
                        Picker("Focus", selection: $circleFocus) {
                            ForEach(CreatorCircleFocus.allCases) { focus in Text(focus.title).tag(focus) }
                        }
                        if circleFocus == .other {
                            TextField("Describe the focus", text: $otherFocus)
                                .textInputAutocapitalization(.sentences)
                                .accessibilityHint("Use 2 to 60 characters.")
                            Text("2–60 characters.").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Section("Purpose") {
                        TextField(
                            "What will members learn or do together?",
                            text: Binding(
                                get: { circlePurpose },
                                set: { circlePurpose = CreatorCircleCreateFormPolicy.sanitizePurposeInput($0) }
                            ),
                            axis: .vertical
                        )
                            .lineLimit(3...6)
                            .accessibilityLabel("Circle purpose")
                            .accessibilityHint("Use 1 to 240 characters. Line breaks become spaces.")
                        Text("1–240 characters. Line breaks become spaces.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Section("Membership") {
                        Picker("Who can join?", selection: $visibility) {
                            Text("Public — eligible Creators can join").tag(CreatorCircleVisibility.public)
                            Text(access?.private_create_unlocked == true
                                ? "Private — invitation only"
                                : "Private — Featured or Icon rank")
                                .tag(CreatorCircleVisibility.private)
                                .disabled(access?.private_create_unlocked != true)
                        }
                        Text("Public Circles appear in the directory. Only members can read messages.")
                            .font(.caption).foregroundStyle(.secondary)
                        Text("Private invite-only Circles are available to Featured and Icon Creators.")
                            .font(.caption).foregroundStyle(.secondary)
                        Picker("Who can invite friends?", selection: $invitePolicy) {
                            Text("Owner and moderators").tag("managers_only")
                            Text("Any Circle member").tag("members")
                        }
                        Text("Invitations can go only to accepted Cosign friends.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("Create a circle")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(pending?.operation == .create ? "Close" : "Cancel") { activeSheet = nil }
                        .disabled(busy)
                        .accessibilityHint(busy
                            ? "Wait for Circle creation to finish before closing."
                            : pending?.operation == .create
                                ? "Closes this form. The saved Circle request remains available to retry."
                                : "Closes the Circle creation form.")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(busy ? "Creating…" : pending?.operation == .create ? "Pending" : "Create") {
                        let name = circleName.trimmingCharacters(in: .whitespacesAndNewlines)
                        let purpose = circlePurpose.trimmingCharacters(in: .whitespacesAndNewlines)
                        let other = otherFocus.trimmingCharacters(in: .whitespacesAndNewlines)
                        Task {
                            let result = await submit(.create(name: name, focus: circleFocus,
                                otherFocus: circleFocus == .other ? other : nil,
                                purpose: purpose, visibility: visibility, invitePolicy: invitePolicy),
                                success: "Circle created.")
                            if let id = result?.circleID {
                                activeSheet = nil
                                await openCircle(id)
                            }
                        }
                    }
                    .disabled(isActionLocked || !CreatorCircleCreateFormPolicy.isValid(
                        name: circleName.trimmingCharacters(in: .whitespacesAndNewlines),
                        focus: circleFocus.rawValue,
                        otherFocus: circleFocus == .other
                            ? otherFocus.trimmingCharacters(in: .whitespacesAndNewlines) : nil,
                        purpose: circlePurpose.trimmingCharacters(in: .whitespacesAndNewlines),
                        visibility: visibility.rawValue,
                        invitePolicy: invitePolicy
                    ) || (visibility == .private && access?.private_create_unlocked != true))
                }
            }
        }
        .presentationDetents([.large])
        .interactiveDismissDisabled(busy)
    }

    private var isActionLocked: Bool { busy || pending != nil || resumeValidationInProgress }

    @MainActor private func refreshAfterResume() async {
        guard scenePhase == .active, accountVerified, userID != nil else { return }
        guard !busy else {
            resumeValidationQueued = true
            return
        }
        guard CreatorCircleResumePolicy.shouldRefresh(
            isSceneActive: scenePhase == .active,
            isCancelled: Task.isCancelled,
            ownerID: userID,
            accountVerified: accountVerified,
            isMutating: busy
        ), let expectedOwnerID = userID else { return }

        resumeValidationQueued = false
        let requestID = UUID()
        resumeValidationRequestID = requestID
        resumeValidationInProgress = true
        defer {
            if resumeValidationRequestID == requestID {
                resumeValidationInProgress = false
            }
        }

        let expectedCircleID = selectedCircleID
        await loadDirectory()
        guard resumeValidationRequestID == requestID,
              !Task.isCancelled,
              scenePhase == .active,
              userID == expectedOwnerID,
              selectedCircleID == expectedCircleID,
              !busy else { return }
        guard await isCurrentOwner(expectedOwnerID) else {
            clearAccountScopedDataAfterOwnerCheckFailure(expectedOwnerID: expectedOwnerID)
            return
        }
        guard resumeValidationRequestID == requestID,
              !Task.isCancelled,
              scenePhase == .active,
              userID == expectedOwnerID,
              selectedCircleID == expectedCircleID,
              !busy else { return }

        if let expectedCircleID {
            // Refreshing the room revalidates membership and channel permissions
            // before controls or the message composer become available again.
            await loadRoom(expectedCircleID)
        }
    }

    private func accessCard(_ value: CreatorCircleAccess) -> some View {
        HStack(alignment: .center, spacing: 14) {
            if value.configuration_available, value.milestones_total > 0 {
                let progress = min(1, max(0, Double(value.milestones_completed) / Double(value.milestones_total)))
                ZStack {
                    Circle().stroke(accent.opacity(0.16), lineWidth: 6)
                    Circle().trim(from: 0, to: progress)
                        .stroke(
                            LinearGradient(colors: [accent, CosignTheme.purple.opacity(dark ? 0.82 : 0.96)],
                                           startPoint: .topLeading, endPoint: .bottomTrailing),
                            style: StrokeStyle(lineWidth: 6, lineCap: .round)
                        )
                        .rotationEffect(.degrees(-90))
                    Text("\(Int((progress * 100).rounded()))%")
                        .font(.footnote.weight(.bold).monospacedDigit()).foregroundStyle(ink)
                }
                .frame(width: 66, height: 66)
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 6) {
                    Text("Rank access").font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                    Text("\(value.milestones_completed) of \(value.milestones_total) milestones")
                        .font(.caption).foregroundStyle(muted)
                    HStack(spacing: 6) {
                        accessMilestone("Join", threshold: "25%", unlocked: value.join_unlocked)
                        accessMilestone("Create", threshold: "50%", unlocked: value.create_unlocked)
                    }
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Rank access. \(value.milestones_completed) of \(value.milestones_total) milestones. Join at 25 percent, \(value.join_unlocked ? "unlocked" : "locked"); create at 50 percent, \(value.create_unlocked ? "unlocked" : "locked").")
            } else {
                Image(systemName: "lock.circle.fill").font(.system(size: 36)).foregroundStyle(muted)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Rank access").font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                    Text("Circle access is unavailable right now.")
                        .font(.footnote).foregroundStyle(muted)
                }
            }
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .creatorCirclePanelSurface(isDark: dark, inset: true, radius: 16)
    }

    private func accessMilestone(_ title: String, threshold: String, unlocked: Bool) -> some View {
        HStack(spacing: 4) {
            Image(systemName: unlocked ? "checkmark.circle.fill" : "circle")
                .font(.caption2.weight(.semibold))
                .accessibilityHidden(true)
            Text("\(title) \(threshold)").font(.caption2.weight(.semibold).monospacedDigit())
        }
        .foregroundStyle(unlocked ? accent : muted)
        .padding(.horizontal, 7).frame(minHeight: 25)
        .background(CosignTheme.selectionSurface(isDark: dark), in: Capsule())
        .accessibilityHidden(true)
    }

    @ViewBuilder private func actionNotice(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(message).font(.footnote).foregroundStyle(actionFailed ? .red : ink)
                .frame(maxWidth: .infinity, alignment: .leading)
            if pending != nil {
                retryActionButton
            }
        }
        .padding(13)
        .creatorCirclePanelSurface(isDark: dark, inset: true, radius: 15)
        .accessibilityElement(children: .contain)
    }

    private var retryActionButton: some View {
        Button(busy ? "Checking…" : retryActionLabel) {
            Task { _ = await retryPending() }
        }
        .buttonStyle(.borderedProminent).tint(CosignTheme.purple).disabled(busy)
        .accessibilityHint("Retries the same saved request.")
    }

    private var retryActionLabel: String {
        guard let pending else { return "Retry saved action" }
        return switch pending.operation {
        case .create: "Retry create"
        case .join: "Retry join"
        case .respondJoinRequest: "Retry join request decision"
        case .invite: "Retry invite"
        case .respondInvitation: "Retry invitation response"
        case .leave: "Retry leave"
        case .transferOwner: "Retry ownership transfer"
        case .moderator: "Retry moderator change"
        case .updateInvitePolicy: "Retry invitation settings"
        case .removeMember: "Retry member removal"
        case .close: "Retry close"
        case .createChannel: "Retry channel creation"
        case .archiveChannel: "Retry archive"
        case .sendMessage: "Retry message"
        case .redactMessage: "Retry message removal"
        case .blockCreator: "Retry Creator block"
        case .report: "Retry report"
        }
    }

    private func loadingCard(_ title: String) -> some View {
        HStack(spacing: 10) {
            ProgressView().tint(accent).accessibilityHidden(true)
            Text(title).font(.subheadline).foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, minHeight: 68, alignment: .leading)
        .padding(14).creatorCirclePanelSurface(isDark: dark, inset: true, radius: 15)
        .accessibilityElement(children: .combine).accessibilityAddTraits(.updatesFrequently)
    }

    private func errorCard(_ title: String, retry: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(title, systemImage: "exclamationmark.triangle.fill")
                .font(.subheadline.weight(.semibold)).foregroundStyle(dark ? CosignTheme.darkWarningInk : CosignTheme.warningInk)
                .fixedSize(horizontal: false, vertical: true)
            Button("Try again", action: retry)
                .font(.footnote.weight(.semibold)).frame(minHeight: 44)
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(14)
        .creatorCirclePanelSurface(isDark: dark, inset: true, radius: 15)
        .accessibilityElement(children: .contain).accessibilityAddTraits(.updatesFrequently)
    }

    private func infoCard(title: String, text: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(ink)
            Text(text).font(.footnote).foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(14)
        .creatorCirclePanelSurface(isDark: dark, inset: true, radius: 15)
    }

    @MainActor private func watchAuthChanges() async {
        guard let client = try? CosignBackend.client else {
            directoryLoading = false
            directoryFailed = true
            return
        }
        for await (event, session) in client.auth.authStateChanges {
            guard !Task.isCancelled else { return }
            observedVisibilitySession = EmailAuthService.activeRecoveryIdentity
            let nextOwnerID = session?.user.id
            if event == .initialSession {
                await updateAccount(to: nextOwnerID)
                continue
            }
            guard CreatorCircleAccountScopePolicy.didChangeOwner(
                previousOwnerID: userID,
                nextOwnerID: nextOwnerID
            ) else { continue }
            await updateAccount(to: nextOwnerID)
        }
    }

    @MainActor private func updateAccount(to nextOwnerID: UUID?) async {
        if CreatorCircleAccountScopePolicy.didChangeOwner(
            previousOwnerID: userID,
            nextOwnerID: nextOwnerID
        ) || !accountVerified {
            clearAccountScopedState()
        }
        userID = nextOwnerID
        accountVerified = true
        directoryLoading = nextOwnerID != nil
        directoryFailed = false

        guard let nextOwnerID else { return }
        do {
            if let saved = try CreatorCircleActionAttemptStore.load(userID: nextOwnerID) {
                pending = saved
                notice = Self.pendingStatus(saved.operation)
                actionFailed = true
            }
            await loadDirectory()
        } catch {
            directoryLoading = false
            directoryFailed = true
        }
    }

    @MainActor private func clearAccountScopedState() {
        flushMessageDraft()
        messageDraftSaveTask?.cancel()
        messageDraftSaveTask = nil
        messageDraftRequestID = UUID()
        messageDraftSession = nil
        cancelRealtimeMessageRefresh()
        directoryRequestID = UUID()
        roomRequestID = UUID()
        access = nil
        circles = []
        joinedCircles = nil
        joinedCursor = nil
        joinedPagesLoaded = 0
        joinedLoading = false
        joinedFailed = false
        invitations = []
        clearCircleSearch()
        hasLoadedDirectory = false
        room = nil
        role = nil
        viewerProfileID = nil
        channels = []
        members = []
        clearJoinRequests()
        selectedCircleID = nil
        selectedChannelID = nil
        clearMessages()
        roomLoading = false
        roomFailed = false
        roomUnavailable = false
        busy = false
        resumeValidationQueued = false
        resumeValidationInProgress = false
        resumeValidationRequestID = UUID()
        pending = nil
        notice = nil
        actionFailed = false
        activeSheet = nil
        confirmation = nil
        circleName = ""
        circlePurpose = ""
        circleFocus = .shop
        otherFocus = ""
        visibility = .public
        invitePolicy = "managers_only"
        channelName = ""
        inviteHandle = ""
        inviteNotice = nil
        inviteSearchRequestID = UUID()
        inviteSearching = false
        messageDraft = ""
        didLocateInitialInvitation = false
        didAttemptInitialCircleRoute = false
        didAttemptInitialMessageRoute = false
        initialMessageRouteUnavailable = false
        initialMessagePendingID = initialMessageID
        locatedInitialMessageID = nil
        unavailableInvitationFocused = false
        inviteExpanded = false
        channelManagementExpanded = false
        membersExpanded = false
    }

    @MainActor private func isCurrentOwner(_ expectedOwnerID: UUID) async -> Bool {
        guard let client = try? CosignBackend.client else { return false }
        return client.auth.currentSession?.user.id == expectedOwnerID
            && userID == expectedOwnerID
    }

    private func loadDirectory() async {
        guard let expectedOwnerID = userID else {
            directoryLoading = false
            directoryFailed = false
            return
        }
        let requestID = UUID()
        directoryRequestID = requestID
        joinedCircles = nil
        joinedCursor = nil
        joinedPagesLoaded = 0
        joinedLoading = false
        joinedFailed = false
        directoryLoading = true
        directoryFailed = false
        defer {
            if requestID == directoryRequestID {
                directoryLoading = false
            }
        }
        do {
            guard requestID == directoryRequestID, userID == expectedOwnerID else { return }
            guard await isCurrentOwner(expectedOwnerID) else {
                clearAccountScopedDataAfterOwnerCheckFailure(
                    requestID: requestID,
                    expectedOwnerID: expectedOwnerID
                )
                return
            }
            guard requestID == directoryRequestID, userID == expectedOwnerID else { return }
            async let nextAccess = CreatorCirclesService.access(expectedOwnerID: expectedOwnerID)
            async let nextCircles = CreatorCirclesService.directory(expectedOwnerID: expectedOwnerID)
            async let nextInvitations = CreatorCirclesService.invitations(expectedOwnerID: expectedOwnerID)
            let (a, c, i) = try await (nextAccess, nextCircles, nextInvitations)
            guard requestID == directoryRequestID, userID == expectedOwnerID else { return }
            guard await isCurrentOwner(expectedOwnerID) else {
                clearAccountScopedDataAfterOwnerCheckFailure(
                    requestID: requestID,
                    expectedOwnerID: expectedOwnerID
                )
                return
            }
            guard requestID == directoryRequestID, userID == expectedOwnerID else { return }
            access = a; circles = c; invitations = i
            hasLoadedDirectory = true
            await loadJoinedCircles()
        } catch {
            guard requestID == directoryRequestID, userID == expectedOwnerID else { return }
            guard await isCurrentOwner(expectedOwnerID) else {
                clearAccountScopedDataAfterOwnerCheckFailure(
                    requestID: requestID,
                    expectedOwnerID: expectedOwnerID
                )
                return
            }
            guard requestID == directoryRequestID, userID == expectedOwnerID else { return }
            directoryFailed = true
        }
    }

    @MainActor private func loadJoinedCircles() async {
        guard !joinedLoading, let expectedOwnerID = userID else { return }
        let requestID = directoryRequestID
        let cursor = joinedCursor
        joinedLoading = true
        joinedFailed = false
        defer {
            if requestID == directoryRequestID { joinedLoading = false }
        }
        do {
            let page = try await CreatorCirclesService.joinedCircles(
                before: cursor, expectedOwnerID: expectedOwnerID
            )
            guard requestID == directoryRequestID, userID == expectedOwnerID,
                  !Task.isCancelled else { return }
            guard await isCurrentOwner(expectedOwnerID) else {
                clearAccountScopedDataAfterOwnerCheckFailure(
                    requestID: requestID, expectedOwnerID: expectedOwnerID
                )
                return
            }
            guard requestID == directoryRequestID, userID == expectedOwnerID else { return }
            let existing = joinedCircles ?? []
            let seenIDs = Set(existing.map(\.circle_id))
            guard page.circles.allSatisfy({ !seenIDs.contains($0.circle_id) }) else {
                throw CreatorCircleServiceError.invalidResult
            }
            joinedCircles = existing + page.circles
            joinedCursor = page.nextCursor
            joinedPagesLoaded += 1
        } catch {
            guard requestID == directoryRequestID, userID == expectedOwnerID,
                  !Task.isCancelled else { return }
            guard await isCurrentOwner(expectedOwnerID) else {
                clearAccountScopedDataAfterOwnerCheckFailure(
                    requestID: requestID, expectedOwnerID: expectedOwnerID
                )
                return
            }
            guard requestID == directoryRequestID, userID == expectedOwnerID else { return }
            joinedFailed = true
        }
    }

    @MainActor private func refreshDirectoryWhilePending() async {
        guard let ownerID = pendingMembershipRefreshOwnerID else { return }
        while !Task.isCancelled, pendingMembershipRefreshOwnerID == ownerID {
            do {
                try await Task.sleep(
                    nanoseconds: CreatorCircleMessageRefreshPolicy.fallbackRefreshIntervalNanoseconds
                )
            } catch {
                return
            }
            await refreshPendingMemberships(expectedOwnerID: ownerID)
        }
    }

    @MainActor private func refreshPendingMemberships(expectedOwnerID: UUID) async {
        guard !Task.isCancelled, pendingMembershipRefreshOwnerID == expectedOwnerID,
              !directoryLoading, !circleSearchLoading, !joinedLoading, !busy,
              let session = EmailAuthService.activeRecoveryIdentity,
              session.ownerID == expectedOwnerID, session.sessionID != nil else { return }

        let directoryID = directoryRequestID
        let searchID = circleSearchRequestID
        let pageCount = joinedPagesLoaded
        do {
            let snapshot = try await CreatorCirclesService.refreshDirectory(
                pendingCircleIDs: pendingCircleIDs, searchQuery: circleSearchResultQuery,
                joinedPageCount: pageCount, expectedSession: session
            )
            guard let snapshot,
                  !Task.isCancelled, pendingMembershipRefreshOwnerID == expectedOwnerID,
                  !directoryLoading, !circleSearchLoading, !joinedLoading, !busy,
                  directoryRequestID == directoryID, circleSearchRequestID == searchID,
                  joinedPagesLoaded == pageCount, EmailAuthService.activeRecoveryIdentity == session
            else { return }
            circles = snapshot.circles
            circleSearchResults = snapshot.searchResults
            joinedCircles = snapshot.joinedCircles
            joinedCursor = snapshot.joinedCursor
            if snapshot.joinedCircles != nil {
                joinedPagesLoaded = max(1, pageCount)
                joinedFailed = false
            }
        } catch {
            // A failed read does not resolve the membership request.
        }
    }

    /// A failed session/owner check is different from a Circle API failure.
    /// Do not leave the last account's directory visible while asking the user
    /// to retry authentication or access.
    private func clearAccountScopedDataAfterOwnerCheckFailure(
        requestID: UUID? = nil,
        expectedOwnerID: UUID
    ) {
        guard userID == expectedOwnerID else { return }
        if let requestID, requestID != directoryRequestID { return }
        clearAccountScopedState()
        directoryLoading = false
        directoryFailed = true
    }

    @MainActor private func openInitialMessageRoute() async {
        guard !didAttemptInitialMessageRoute,
              let circleID = initialCircleID,
              initialChannelID != nil, initialMessagePendingID != nil,
              let expectedOwnerID = userID else { return }
        let routeKey = initialRoomRouteKey
        didAttemptInitialMessageRoute = true
        guard await isCurrentOwner(expectedOwnerID) else {
            clearAccountScopedDataAfterOwnerCheckFailure(expectedOwnerID: expectedOwnerID)
            return
        }
        guard initialRoomRouteKey == routeKey, userID == expectedOwnerID else { return }
        await openCircle(circleID)
    }

    @MainActor private func openInitialCircleRouteIfReady() async {
        guard let circleID = initialCircleID else { return }
        if initialChannelID != nil, initialMessagePendingID != nil {
            await openInitialMessageRoute()
            return
        }
        await openInitialCircleRoute(circleID)
    }

    @MainActor private func openInitialCircleRoute(_ circleID: UUID) async {
        guard !didAttemptInitialCircleRoute,
              let expectedOwnerID = userID else { return }
        let routeKey = initialRoomRouteKey
        didAttemptInitialCircleRoute = true
        guard await isCurrentOwner(expectedOwnerID) else {
            clearAccountScopedDataAfterOwnerCheckFailure(expectedOwnerID: expectedOwnerID)
            return
        }
        guard initialRoomRouteKey == routeKey, userID == expectedOwnerID else { return }
        await openCircle(circleID)
    }

    private func openCircle(_ circleID: UUID) async {
        if selectedCircleID != circleID {
            flushMessageDraft()
            messageDraftSaveTask?.cancel()
            messageDraftSaveTask = nil
            messageDraftRequestID = UUID()
            messageDraftSession = nil
            roomRequestID = UUID()
            room = nil; role = nil; channels = []; members = []
            viewerProfileID = nil
            clearJoinRequests()
            selectedChannelID = nil
            clearMessages()
            messageDraft = ""
            roomLoading = false
            inviteExpanded = false
            channelManagementExpanded = false
            membersExpanded = false
            joinRequestsExpanded = circleID != initialCircleID || initialJoinRequestNoticeID == nil
        }
        selectedCircleID = circleID
        await loadRoom(circleID)
    }

    private func closeCircleRoom() {
        flushMessageDraft()
        messageDraftSaveTask?.cancel()
        messageDraftSaveTask = nil
        messageDraftRequestID = UUID()
        messageDraftSession = nil
        roomRequestID = UUID()
        selectedCircleID = nil
        room = nil
        role = nil
        viewerProfileID = nil
        channels = []
        members = []
        clearJoinRequests()
        selectedChannelID = nil
        clearMessages()
        messageDraft = ""
        roomLoading = false
        roomFailed = false
        roomUnavailable = false
        inviteExpanded = false
        channelManagementExpanded = false
        membersExpanded = false
        joinRequestsExpanded = true
    }

    private func clearMessages() {
        cancelRealtimeMessageRefresh()
        messageRequestID = UUID()
        messages = []
        mentionedMessage = nil
        mentionCheckFailed = false
        locatedInitialMessageID = nil
        messageEcho = nil
        messageCursor = nil
        messagesLoading = false
        messagesRefreshing = false
        messagesFailed = false
        loadingOlder = false
        olderFailed = false
    }

    private func loadRoom(_ circleID: UUID, expectedVisibility: CreatorCircleVisibilityScope? = nil) async {
        guard selectedCircleID == circleID,
              expectedVisibility == nil || visibilityScope == expectedVisibility else { return }
        guard let expectedOwnerID = userID else {
            clearAccountScopedState()
            directoryLoading = false
            directoryFailed = true
            return
        }
        guard await isCurrentOwner(expectedOwnerID) else {
            guard selectedCircleID == circleID else { return }
            clearAccountScopedDataAfterOwnerCheckFailure(expectedOwnerID: expectedOwnerID)
            return
        }
        guard selectedCircleID == circleID,
              expectedVisibility == nil || visibilityScope == expectedVisibility else { return }
        let requestID = UUID()
        roomRequestID = requestID
        clearJoinRequests()
        roomLoading = true; roomFailed = false; roomUnavailable = false
        defer {
            if requestID == roomRequestID, selectedCircleID == circleID { roomLoading = false }
        }
        let previousChannelID = selectedChannelID
        do {
            let nextAccess = try await CreatorCirclesService.roomAccess(
                circleID, expectedOwnerID: expectedOwnerID, expectedSession: expectedVisibility?.session
            )
            guard requestID == roomRequestID, selectedCircleID == circleID,
                  expectedVisibility == nil || visibilityScope == expectedVisibility else { return }
            let nextRoom: CreatorCircleRoom
            let c: [CreatorCircleChannel]
            if let nextAccess {
                nextRoom = nextAccess.room
                c = nextAccess.channels
            } else {
                async let legacyRoom = CreatorCirclesService.room(
                    circleID, expectedOwnerID: expectedOwnerID, expectedSession: expectedVisibility?.session
                )
                async let legacyChannels = CreatorCirclesService.channels(
                    circleID, expectedOwnerID: expectedOwnerID, expectedSession: expectedVisibility?.session
                )
                (nextRoom, c) = try await (legacyRoom, legacyChannels)
            }
            guard requestID == roomRequestID, selectedCircleID == circleID,
                  expectedVisibility == nil || visibilityScope == expectedVisibility else { return }
            async let nextMembers = CreatorCirclesService.members(
                circleID, expectedOwnerID: expectedOwnerID, expectedSession: expectedVisibility?.session
            )
            async let nextProfileID = CreatorCirclesService.creatorProfileID(
                expectedOwnerID: expectedOwnerID, expectedSession: expectedVisibility?.session
            )
            let (m, profileID) = try await (nextMembers, nextProfileID)
            guard requestID == roomRequestID, selectedCircleID == circleID else { return }
            guard userID == expectedOwnerID, await isCurrentOwner(expectedOwnerID) else {
                clearAccountScopedDataAfterOwnerCheckFailure(expectedOwnerID: expectedOwnerID)
                return
            }
            guard requestID == roomRequestID, selectedCircleID == circleID,
                  expectedVisibility == nil || visibilityScope == expectedVisibility else { return }
            guard let viewer = m.first(where: { $0.profile_id == profileID }) else {
                throw CreatorCircleServiceError.invalidResult
            }
            clearCircleVisibilityCacheIfChanged(to: nextRoom.visibility_revision)
            viewerProfileID = profileID
            room = nextRoom; role = viewer.role; channels = c; members = m
            if canManage && nextRoom.state == "active" && nextRoom.visibility == .public {
                if circleID == initialCircleID, let notificationID = initialJoinRequestNoticeID {
                    await loadNotifiedJoinRequest(notificationID, circleID: circleID,
                                                  requestID: requestID, expectedOwnerID: expectedOwnerID)
                    guard requestID == roomRequestID, selectedCircleID == circleID else { return }
                }
                if circleID != initialCircleID || initialJoinRequestNoticeID == nil || joinRequestsExpanded {
                    await loadJoinRequests(circleID, requestID: requestID, expectedOwnerID: expectedOwnerID)
                    guard requestID == roomRequestID, selectedCircleID == circleID else { return }
                }
            }
            let targetChannelID = circleID == initialCircleID && initialMessagePendingID != nil
                ? initialChannelID : nil
            if let targetChannelID {
                initialMessageRouteUnavailable = !c.contains { $0.channel_id == targetChannelID }
            }
            if let initialChannelID = targetChannelID,
               c.contains(where: { $0.channel_id == initialChannelID }) {
                selectedChannelID = initialChannelID
            } else if !c.contains(where: { $0.channel_id == selectedChannelID && $0.state == "active" }) {
                selectedChannelID = c.first(where: { $0.kind == "main" && $0.state == "active" })?.channel_id
                    ?? c.first(where: { $0.state == "active" })?.channel_id
            }
            roomFailed = false
            if selectedChannelID == previousChannelID, selectedChannelID != nil {
                if let channelID = selectedChannelID {
                    await restoreMessageDraft(circleID: circleID, channelID: channelID)
                }
                let targetMessageID = circleID == initialCircleID
                    && selectedChannelID == initialChannelID
                    ? initialMessagePendingID : nil
                await loadMessages(aroundMessageID: targetMessageID)
            }
        } catch {
            guard requestID == roomRequestID, selectedCircleID == circleID else { return }
            guard userID == expectedOwnerID, await isCurrentOwner(expectedOwnerID) else {
                clearAccountScopedDataAfterOwnerCheckFailure(expectedOwnerID: expectedOwnerID)
                return
            }
            guard requestID == roomRequestID, selectedCircleID == circleID,
                  expectedVisibility == nil || visibilityScope == expectedVisibility else { return }
            let accessDenied = (error as? PostgrestError)?.code == "42501"
            clearRoomDataAfterAccessFailure(accessDenied: accessDenied)
        }
    }

    /// A room read also revalidates private membership. If it fails, discard the
    /// cached room payload so a revoked or otherwise unconfirmed membership
    /// cannot leave messages and member details resident behind the retry UI.
    private func clearRoomDataAfterAccessFailure(accessDenied: Bool) {
        flushMessageDraft()
        messageDraftSaveTask?.cancel()
        messageDraftSaveTask = nil
        messageDraftRequestID = UUID()
        messageDraftSession = nil
        messageDraft = ""
        roomRequestID = UUID()
        inviteSearchRequestID = UUID()
        inviteSearching = false
        inviteNotice = nil
        confirmation = nil
        if case .report? = activeSheet { activeSheet = nil }
        room = nil
        role = nil
        viewerProfileID = nil
        channels = []
        members = []
        clearJoinRequests()
        selectedChannelID = nil
        clearMessages()
        roomLoading = false
        roomFailed = true
        roomUnavailable = accessDenied
    }

    @MainActor private func loadJoinRequests(
        _ circleID: UUID, requestID: UUID, expectedOwnerID: UUID
    ) async {
        guard !joinRequestsLoading, requestID == roomRequestID, selectedCircleID == circleID,
              canManage, room?.state == "active", room?.visibility == .public,
              userID == expectedOwnerID else { return }
        let cursor = joinRequestCursor
        joinRequestsLoading = true
        joinRequestsFailed = false
        defer {
            if requestID == roomRequestID { joinRequestsLoading = false }
        }
        let result: Result<CreatorCircleJoinRequestPage, Error>
        do {
            result = .success(try await CreatorCirclesService.joinRequests(
                circleID, after: cursor, expectedOwnerID: expectedOwnerID
            ))
        } catch {
            result = .failure(error)
        }
        guard !Task.isCancelled, requestID == roomRequestID, selectedCircleID == circleID,
              userID == expectedOwnerID else { return }
        guard await isCurrentOwner(expectedOwnerID) else {
            clearAccountScopedDataAfterOwnerCheckFailure(expectedOwnerID: expectedOwnerID)
            return
        }
        guard !Task.isCancelled, requestID == roomRequestID, selectedCircleID == circleID else { return }
        switch result {
        case .success(let page):
            // An applicant can reapply after the earlier page was read.
            let updatedProfiles = Set(page.requests.map(\.profile_id))
            joinRequests = joinRequests.filter { !updatedProfiles.contains($0.profile_id) } + page.requests
            joinRequestCursor = page.nextCursor
        case .failure(let error):
            if (error as? PostgrestError)?.code == "42501" { clearJoinRequests() }
            joinRequestsFailed = true
        }
    }

    @MainActor private func loadNotifiedJoinRequest(
        _ notificationID: UUID, circleID: UUID, requestID: UUID, expectedOwnerID: UUID
    ) async {
        let result: Result<CreatorCircleNotifiedJoinRequest?, Error>
        do {
            result = .success(try await CreatorCirclesService.notifiedJoinRequest(
                notificationID, circleID: circleID, expectedOwnerID: expectedOwnerID
            ))
        } catch {
            result = .failure(error)
        }
        let activeOwnerID = (try? CosignBackend.client.auth.currentSession?.user.id) ?? nil
        guard !Task.isCancelled, requestID == roomRequestID, selectedCircleID == circleID,
              initialJoinRequestNoticeID == notificationID, initialCircleID == circleID,
              userID == expectedOwnerID, activeOwnerID == expectedOwnerID else { return }
        switch result {
        case .success(let request):
            notifiedJoinRequest = request
        case .failure(let error):
            let code = (error as? PostgrestError)?.code
            notifiedJoinRequestFailed = code != "PGRST202" && code != "42501"
        }
    }

    private func clearJoinRequests() {
        joinRequests = []
        joinRequestCursor = nil
        joinRequestsLoading = false
        joinRequestsFailed = false
        notifiedJoinRequest = nil
        notifiedJoinRequestFailed = false
    }

    private func loadMessages(aroundMessageID: UUID? = nil) async {
        guard let circleID = selectedCircleID, let channelID = selectedChannelID else { return }
        guard let expectedOwnerID = userID else {
            clearAccountScopedState()
            directoryLoading = false
            directoryFailed = true
            return
        }
        guard await isCurrentOwner(expectedOwnerID) else {
            clearAccountScopedDataAfterOwnerCheckFailure(expectedOwnerID: expectedOwnerID)
            return
        }
        let requestID = UUID()
        messageRequestID = requestID
        let isRefresh = !messages.isEmpty
        messagesLoading = !isRefresh
        messagesRefreshing = isRefresh
        messagesFailed = false; olderFailed = false
        loadingOlder = false
        do {
            let page = try await CreatorCirclesService.messages(
                circleID: circleID, channelID: channelID, expectedOwnerID: expectedOwnerID
            )
            guard requestID == messageRequestID,
                  selectedCircleID == circleID, selectedChannelID == channelID else { return }
            guard userID == expectedOwnerID, await isCurrentOwner(expectedOwnerID) else {
                clearAccountScopedDataAfterOwnerCheckFailure(expectedOwnerID: expectedOwnerID)
                return
            }
            guard requestID == messageRequestID,
                  selectedCircleID == circleID, selectedChannelID == channelID else { return }
            let latestMessages = Array(page.messages.reversed())
            let merged = CreatorCircleMessageRefreshPolicy.mergeLatestPage(
                current: messages, latest: latestMessages
            )
            messages = merged.messages
            if let echo = messageEcho,
               CreatorCircleMessageEchoPolicy.matchesScope(
                echo,
                ownerID: expectedOwnerID,
                circleID: circleID,
                channelID: channelID
               ),
               CreatorCircleMessageEchoPolicy.shouldClear(
                serverMessageID: echo.serverMessageID,
                visibleMessageIDs: Set(page.messages.map(\.message_id))
               ) {
                messageEcho = nil
            }
            if merged.canAdvanceCursor {
                messageCursor = page.nextCursor
            }
        } catch {
            guard requestID == messageRequestID,
                  selectedCircleID == circleID, selectedChannelID == channelID else { return }
            guard userID == expectedOwnerID, await isCurrentOwner(expectedOwnerID) else {
                clearAccountScopedDataAfterOwnerCheckFailure(expectedOwnerID: expectedOwnerID)
                return
            }
            guard requestID == messageRequestID,
                  selectedCircleID == circleID, selectedChannelID == channelID else { return }
            if (error as? PostgrestError)?.code == "42501" {
                clearRoomDataAfterAccessFailure(accessDenied: true)
                return
            }
            messagesFailed = true
        }
        if circleID == initialCircleID, channelID == initialChannelID, let messageID = initialMessageID {
            await refreshMention(messageID, circleID: circleID, channelID: channelID,
                                 ownerID: expectedOwnerID, requestID: requestID,
                                 focus: aroundMessageID == messageID)
        }
        if requestID == messageRequestID,
           selectedCircleID == circleID, selectedChannelID == channelID {
            messagesLoading = false
            messagesRefreshing = false
        }
    }

    private func refreshMention(_ messageID: UUID, circleID: UUID, channelID: UUID,
                                ownerID: UUID, requestID: UUID, focus: Bool) async {
        let route = initialRoomRouteKey
        let message: CreatorCircleMentionMessage?
        let checkFailed: Bool
        do {
            message = try await CreatorCirclesService.mentionedMessage(
                notificationID: initialMentionNoticeID, circleID: circleID, channelID: channelID,
                messageID: messageID, expectedOwnerID: ownerID
            )
            checkFailed = false
        } catch {
            message = nil
            checkFailed = (error as? PostgrestError)?.code != "42501"
        }
        guard requestID == messageRequestID, initialRoomRouteKey == route, userID == ownerID,
              selectedCircleID == circleID, selectedChannelID == channelID, !Task.isCancelled,
              (try? CosignBackend.client.auth.currentSession?.user.id) == ownerID else { return }
        mentionedMessage = message
        locatedInitialMessageID = message?.message_id
        mentionCheckFailed = checkFailed
        if !checkFailed { initialMessagePendingID = nil }
        initialMessageRouteUnavailable = !checkFailed && message == nil
        if message == nil {
            messages.removeAll { $0.message_id == messageID && !$0.is_redacted }
        } else if focus {
            onMessageLocated?(messageID)
        }
    }

    private func retryMessageLoad() async {
        let targetMessageID = selectedCircleID == initialCircleID
            && selectedChannelID == initialChannelID
            ? initialMessagePendingID : nil
        await loadMessages(aroundMessageID: targetMessageID)
    }

    @MainActor private func refreshRoomWhileActive() async {
        guard let ownerID = userID, let circleID = selectedCircleID else { return }
        while isCurrentRoomRefresh(ownerID: ownerID, circleID: circleID) {
            do {
                try await Task.sleep(
                    nanoseconds: CreatorCircleMessageRefreshPolicy.fallbackRefreshIntervalNanoseconds
                )
            } catch {
                return
            }
            guard isCurrentRoomRefresh(ownerID: ownerID, circleID: circleID) else { return }
            guard room != nil, !roomLoading, !resumeValidationInProgress, !busy else { continue }
            let channelID = selectedChannelID
            let requestID = roomRequestID
            await refreshRoomAccess(ownerID: ownerID, circleID: circleID)
            guard isCurrentRoomRefresh(ownerID: ownerID, circleID: circleID),
                  roomRequestID == requestID, room != nil, !roomLoading,
                  let channelID, channelID == selectedChannelID else { continue }
            guard !isActionLocked, !messagesLoading, !messagesRefreshing, !loadingOlder else { continue }
            await loadMessages()
        }
    }

    private func isCurrentRoomRefresh(ownerID: UUID, circleID: UUID) -> Bool {
        !Task.isCancelled && scenePhase == .active && accountVerified
            && userID == ownerID && selectedCircleID == circleID
    }

    @MainActor private func refreshRoomAccess(ownerID: UUID, circleID: UUID) async {
        let requestID = roomRequestID
        let result: Result<CreatorCircleRoomAccess?, Error>
        do {
            result = .success(try await CreatorCirclesService.roomAccess(circleID, expectedOwnerID: ownerID))
        } catch {
            result = .failure(error)
        }
        guard isCurrentRoomRefresh(ownerID: ownerID, circleID: circleID),
              roomRequestID == requestID else { return }
        guard await isCurrentOwner(ownerID) else {
            clearAccountScopedDataAfterOwnerCheckFailure(expectedOwnerID: ownerID)
            return
        }
        guard isCurrentRoomRefresh(ownerID: ownerID, circleID: circleID),
              roomRequestID == requestID, !busy, let currentRoom = room else { return }

        switch result {
        case .failure(let error):
            if (error as? PostgrestError)?.code == "42501" {
                clearRoomDataAfterAccessFailure(accessDenied: true)
            }
        case .success(nil):
            return
        case .success(let access?):
            let roleChanged = role != access.viewer_role
            let roomStateChanged = currentRoom.state != access.room.state
            let visibilityChanged = clearCircleVisibilityCacheIfChanged(to: access.room.visibility_revision)
            let needsRosterRefresh = visibilityChanged || roleChanged || currentRoom.member_count != access.room.member_count
                || currentRoom.owner_profile_id != access.room.owner_profile_id
            let couldInvite = canInvite
            room = access.room
            role = access.viewer_role
            channels = access.channels
            if roleChanged || roomStateChanged {
                confirmation = nil
                roomRequestID = UUID()
                clearJoinRequests()
            }
            if couldInvite && (!canInvite || roomStateChanged) {
                inviteSearchRequestID = UUID()
                inviteSearching = false
                inviteNotice = nil
            }
            if let channelID = selectedChannelID, !channels.contains(where: { $0.channel_id == channelID }) {
                if circleID == initialCircleID, channelID == initialChannelID {
                    initialMessageRouteUnavailable = true
                }
                if case .report? = activeSheet { activeSheet = nil }
                clearMessages()
                selectedChannelID = channels.first(where: { $0.kind == "main" && $0.state == "active" })?.channel_id
                    ?? channels.first(where: { $0.state == "active" })?.channel_id
            }
            if needsRosterRefresh {
                members = []
                await loadRoom(circleID)
            }
        }
    }

    @discardableResult
    private func clearCircleVisibilityCacheIfChanged(to revision: UUID?) -> Bool {
        guard let room, let revision, room.visibility_revision != revision else { return false }
        clearCircleVisibilityCache()
        return true
    }

    private func clearCircleVisibilityCache() {
        if case .report? = activeSheet { activeSheet = nil }
        switch confirmation {
        case .blockCreator?, .redact?: confirmation = nil
        default: break
        }
        members = []
        clearMessages()
    }

    @MainActor private func watchCircleVisibility(in scope: CreatorCircleVisibilityScope) async {
        while !Task.isCancelled, visibilityScope == scope {
            do {
                let client = try CosignBackend.privateRealtimeClient(expectedOwnerID: scope.session.ownerID)
                let channel = client.channel(InAppNotificationRealtimeContract.topic(for: scope.session.ownerID)) {
                    $0.isPrivate = true
                }
                let changes = channel.broadcastStream(event: InAppNotificationRealtimeContract.circleVisibilityEvent)
                do {
                    try await channel.subscribeWithError()
                    for await _ in changes {
                        guard !Task.isCancelled, visibilityScope == scope else { break }
                        await revalidateCircleVisibility(in: scope)
                    }
                } catch {
                    // The existing foreground room refresh covers a missing socket.
                }
                await client.removeChannel(channel)
            } catch {
                // Retain the regular room refresh while the client is unavailable.
            }
            guard !Task.isCancelled, visibilityScope == scope else { return }
            do {
                try await Task.sleep(nanoseconds: CreatorCircleMessageRefreshPolicy.fallbackRefreshIntervalNanoseconds)
            } catch {
                return
            }
        }
    }

    @MainActor private func revalidateCircleVisibility(in scope: CreatorCircleVisibilityScope) async {
        guard !Task.isCancelled, visibilityScope == scope else { return }
        roomRequestID = UUID()
        clearCircleVisibilityCache()
        clearJoinRequests()
        await loadRoom(scope.circleID, expectedVisibility: scope)
    }

    @MainActor private func watchCircleMessageInvalidations() async {
        guard CreatorCircleMessageRefreshPolicy.shouldRefresh(
            isSceneActive: scenePhase == .active,
            isCancelled: Task.isCancelled,
            ownerID: userID,
            circleID: selectedCircleID,
            channelID: selectedChannelID
        ), let ownerID = userID,
           let circleID = selectedCircleID,
           let channelID = selectedChannelID else { return }

        while CreatorCircleMessageRefreshPolicy.shouldRefresh(
            isSceneActive: scenePhase == .active,
            isCancelled: Task.isCancelled,
            ownerID: userID,
            circleID: selectedCircleID,
            channelID: selectedChannelID
        ) {
            do {
                let client = try CosignBackend.client
                guard await isCurrentMessageRealtimeScope(
                    ownerID: ownerID, circleID: circleID, channelID: channelID
                ) else { return }
                let topic = CreatorCircleMessageRealtimePolicy.topic(
                    circleID: circleID, channelID: channelID
                )
                let channel = client.channel(topic) { config in
                    config.isPrivate = true
                }
                let updates = channel.broadcastStream(
                    event: CreatorCircleMessageRealtimePolicy.event
                )
                let reconnects = channel.statusChange
                let reconnectTask = Task { @MainActor in
                    var hasSubscribed = false
                    for await status in reconnects {
                        guard CreatorCircleMessageRefreshPolicy.shouldRefresh(
                            isSceneActive: scenePhase == .active,
                            isCancelled: Task.isCancelled,
                            ownerID: userID,
                            circleID: selectedCircleID,
                            channelID: selectedChannelID
                        ) else { break }
                        if case .subscribed = status {
                            if hasSubscribed {
                                guard await isCurrentMessageRealtimeScope(
                                    ownerID: ownerID, circleID: circleID, channelID: channelID
                                ) else { break }
                                scheduleRealtimeMessageRefresh(
                                    ownerID: ownerID, circleID: circleID, channelID: channelID
                                )
                            } else {
                                hasSubscribed = true
                            }
                            continue
                        }

                        guard case .unsubscribed = status, hasSubscribed else { continue }
                        do {
                            try await Task.sleep(
                                nanoseconds: CreatorCircleMessageRefreshPolicy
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
                        guard CreatorCircleMessageRefreshPolicy.shouldReplaceUnsubscribedChannel(
                                hasSubscribed: hasSubscribed,
                                isStillUnsubscribed: stillUnsubscribed,
                                isSceneActive: scenePhase == .active,
                                isCancelled: Task.isCancelled,
                                ownerID: userID,
                                circleID: selectedCircleID,
                                channelID: selectedChannelID
                              ),
                              await isCurrentMessageRealtimeScope(
                                ownerID: ownerID, circleID: circleID, channelID: channelID
                              ) else { continue }

                        // Recreate the private topic if automatic socket
                        // recovery leaves this circle channel stale.
                        await client.removeChannel(channel)
                        return
                    }
                }

                do {
                    try await channel.subscribeWithError()
                    guard CreatorCircleMessageRefreshPolicy.shouldRefresh(
                        isSceneActive: scenePhase == .active,
                        isCancelled: Task.isCancelled,
                        ownerID: userID,
                        circleID: selectedCircleID,
                        channelID: selectedChannelID
                    ), await isCurrentMessageRealtimeScope(
                        ownerID: ownerID, circleID: circleID, channelID: channelID
                    ) else {
                        reconnectTask.cancel()
                        await client.removeChannel(channel)
                        return
                    }

                    // Close the gap between loading the current page and joining
                    // the private invalidation topic.
                    scheduleRealtimeMessageRefresh(
                        ownerID: ownerID, circleID: circleID, channelID: channelID
                    )
                    for await _ in updates {
                        guard CreatorCircleMessageRefreshPolicy.shouldRefresh(
                            isSceneActive: scenePhase == .active,
                            isCancelled: Task.isCancelled,
                            ownerID: userID,
                            circleID: selectedCircleID,
                            channelID: selectedChannelID
                        ), await isCurrentMessageRealtimeScope(
                            ownerID: ownerID, circleID: circleID, channelID: channelID
                        ) else { break }
                        scheduleRealtimeMessageRefresh(
                            ownerID: ownerID, circleID: circleID, channelID: channelID
                        )
                    }
                } catch {
                    // The authenticated message RPC and low-frequency fallback
                    // remain available if the private topic is unavailable.
                }
                reconnectTask.cancel()
                await client.removeChannel(channel)
            } catch {
                // Retry the private subscription after the fallback interval.
            }

            guard CreatorCircleMessageRefreshPolicy.shouldRefresh(
                isSceneActive: scenePhase == .active,
                isCancelled: Task.isCancelled,
                ownerID: userID,
                circleID: selectedCircleID,
                channelID: selectedChannelID
            ) else { return }
            do {
                try await Task.sleep(
                    nanoseconds: CreatorCircleMessageRefreshPolicy.fallbackRefreshIntervalNanoseconds
                )
            } catch {
                return
            }
        }
    }

    @MainActor private func isCurrentMessageRealtimeScope(
        ownerID: UUID, circleID: UUID, channelID: UUID
    ) async -> Bool {
        guard CreatorCircleMessageRealtimePolicy.matchesScope(
            expectedOwnerID: ownerID,
            currentOwnerID: userID,
            expectedCircleID: circleID,
            currentCircleID: selectedCircleID,
            expectedChannelID: channelID,
            currentChannelID: selectedChannelID
        ), scenePhase == .active else { return false }
        guard await isCurrentOwner(ownerID) else {
            clearAccountScopedDataAfterOwnerCheckFailure(expectedOwnerID: ownerID)
            return false
        }
        return true
    }

    @MainActor private func scheduleRealtimeMessageRefresh(
        ownerID: UUID, circleID: UUID, channelID: UUID
    ) {
        guard CreatorCircleMessageRealtimePolicy.matchesScope(
            expectedOwnerID: ownerID,
            currentOwnerID: userID,
            expectedCircleID: circleID,
            currentCircleID: selectedCircleID,
            expectedChannelID: channelID,
            currentChannelID: selectedChannelID
        ), scenePhase == .active else { return }

        realtimeMessageRefreshTask?.cancel()
        realtimeMessageRefreshTask = Task { @MainActor in
            do {
                try await Task.sleep(
                    nanoseconds: CreatorCircleMessageRealtimePolicy.debounceNanoseconds
                )
            } catch {
                return
            }

            while !Task.isCancelled {
                guard CreatorCircleMessageRealtimePolicy.matchesScope(
                    expectedOwnerID: ownerID,
                    currentOwnerID: userID,
                    expectedCircleID: circleID,
                    currentCircleID: selectedCircleID,
                    expectedChannelID: channelID,
                    currentChannelID: selectedChannelID
                ), scenePhase == .active else { return }

                if !isActionLocked, !messagesLoading, !messagesRefreshing, !loadingOlder {
                    guard !Task.isCancelled,
                          CreatorCircleMessageRealtimePolicy.matchesScope(
                            expectedOwnerID: ownerID,
                            currentOwnerID: userID,
                            expectedCircleID: circleID,
                            currentCircleID: selectedCircleID,
                            expectedChannelID: channelID,
                            currentChannelID: selectedChannelID
                          ), scenePhase == .active else { return }
                    guard await isCurrentOwner(ownerID) else {
                        clearAccountScopedDataAfterOwnerCheckFailure(expectedOwnerID: ownerID)
                        return
                    }
                    guard !Task.isCancelled,
                          CreatorCircleMessageRealtimePolicy.matchesScope(
                            expectedOwnerID: ownerID,
                            currentOwnerID: userID,
                            expectedCircleID: circleID,
                            currentCircleID: selectedCircleID,
                            expectedChannelID: channelID,
                            currentChannelID: selectedChannelID
                          ), scenePhase == .active else { return }
                    await loadMessages()
                    return
                }

                do {
                    try await Task.sleep(nanoseconds: 120_000_000)
                } catch {
                    return
                }
            }
        }
    }

    @MainActor private func cancelRealtimeMessageRefresh() {
        realtimeMessageRefreshTask?.cancel()
        realtimeMessageRefreshTask = nil
    }

    private func loadOlderMessages() async {
        guard let circleID = selectedCircleID, let channelID = selectedChannelID,
              let cursor = messageCursor, !loadingOlder else { return }
        guard let expectedOwnerID = userID else {
            clearAccountScopedState()
            directoryLoading = false
            directoryFailed = true
            return
        }
        guard await isCurrentOwner(expectedOwnerID) else {
            clearAccountScopedDataAfterOwnerCheckFailure(expectedOwnerID: expectedOwnerID)
            return
        }
        let requestID = messageRequestID
        loadingOlder = true; olderFailed = false
        do {
            let page = try await CreatorCirclesService.messages(
                circleID: circleID, channelID: channelID,
                expectedOwnerID: expectedOwnerID, before: cursor
            )
            guard requestID == messageRequestID,
                  selectedCircleID == circleID, selectedChannelID == channelID else { return }
            guard userID == expectedOwnerID, await isCurrentOwner(expectedOwnerID) else {
                clearAccountScopedDataAfterOwnerCheckFailure(expectedOwnerID: expectedOwnerID)
                return
            }
            guard requestID == messageRequestID,
                  selectedCircleID == circleID, selectedChannelID == channelID else { return }
            let loadedMessageIDs = Set(page.messages.map(\.message_id))
            let visibleMessageIDs = Set(messages.map(\.message_id)).union(loadedMessageIDs)
            if let echo = messageEcho,
               CreatorCircleMessageEchoPolicy.matchesScope(
                echo,
                ownerID: expectedOwnerID,
                circleID: circleID,
                channelID: channelID
               ),
               CreatorCircleMessageEchoPolicy.shouldClear(
                serverMessageID: echo.serverMessageID,
                visibleMessageIDs: visibleMessageIDs
               ) {
                messageEcho = nil
            }
            let known = Set(messages.map(\.message_id))
            messages = page.messages.reversed().filter { !known.contains($0.message_id) } + messages
            messageCursor = page.nextCursor
        } catch {
            guard requestID == messageRequestID,
                  selectedCircleID == circleID, selectedChannelID == channelID else { return }
            guard userID == expectedOwnerID, await isCurrentOwner(expectedOwnerID) else {
                clearAccountScopedDataAfterOwnerCheckFailure(expectedOwnerID: expectedOwnerID)
                return
            }
            guard requestID == messageRequestID,
                  selectedCircleID == circleID, selectedChannelID == channelID else { return }
            if (error as? PostgrestError)?.code == "42501" {
                clearRoomDataAfterAccessFailure(accessDenied: true)
            } else {
                olderFailed = true
            }
        }
        if requestID == messageRequestID,
           selectedCircleID == circleID, selectedChannelID == channelID {
            loadingOlder = false
        }
    }

    private func submit(
        _ newAttempt: CreatorCircleActionAttempt,
        success: String
    ) async -> CreatorCircleActionResult? {
        guard !busy, pending == nil, let userID else { return nil }
        busy = true
        defer { busy = false }
        do {
            try CreatorCircleActionAttemptStore.save(newAttempt, userID: userID)
            pending = newAttempt
            stageMessageEcho(newAttempt, ownerID: userID, status: .sending)
        } catch {
            notice = "Retry details couldn’t be saved. Nothing was sent."
            actionFailed = true
            return nil
        }
        return await dispatch(userID: userID, attempt: newAttempt, success: success)
    }

    private func retryPending() async -> CreatorCircleActionResult? {
        guard !busy, let userID, let pending else { return nil }
        busy = true
        defer { busy = false }
        stageMessageEcho(pending, ownerID: userID, status: .sending)
        return await dispatch(userID: userID, attempt: pending,
            success: confirmedStatus(pending))
    }

    private func stageMessageEcho(
        _ attempt: CreatorCircleActionAttempt,
        ownerID: UUID,
        status: CreatorCircleMessageEchoStatus
    ) {
        guard attempt.operation == .sendMessage,
              let circleID = attempt.circleID,
              let channelID = attempt.channelID,
              let body = attempt.body,
              userID == ownerID,
              selectedCircleID == circleID,
              selectedChannelID == channelID else { return }
        let previousEcho = messageEcho?.requestID == attempt.requestID ? messageEcho : nil
        messageEcho = CreatorCircleMessageEcho(
            ownerID: ownerID,
            circleID: circleID,
            channelID: channelID,
            requestID: attempt.requestID,
            body: body,
            serverMessageID: previousEcho?.serverMessageID,
            status: status
        )
    }

    private func updateMessageEcho(
        _ attempt: CreatorCircleActionAttempt,
        ownerID: UUID,
        status: CreatorCircleMessageEchoStatus,
        serverMessageID: UUID? = nil
    ) {
        guard attempt.operation == .sendMessage,
              userID == ownerID,
              let currentEcho = messageEcho,
              currentEcho.requestID == attempt.requestID,
              currentEcho.ownerID == ownerID else { return }
        var updatedEcho = currentEcho
        updatedEcho.status = status
        if let serverMessageID { updatedEcho.serverMessageID = serverMessageID }
        if CreatorCircleMessageEchoPolicy.shouldClear(
            serverMessageID: updatedEcho.serverMessageID,
            visibleMessageIDs: Set(messages.map(\.message_id))
        ) {
            messageEcho = nil
        } else {
            messageEcho = updatedEcho
        }
    }

    private func clearMessageEcho(for attempt: CreatorCircleActionAttempt) {
        guard attempt.operation == .sendMessage,
              messageEcho?.requestID == attempt.requestID else { return }
        messageEcho = nil
    }

    private func confirmedStatus(_ attempt: CreatorCircleActionAttempt) -> String {
        switch attempt.operation {
        case .create: "Circle created."
        case .join: "Join request sent to Circle moderators."
        case .respondJoinRequest:
            attempt.response == "approve" ? "Creator joined the Circle." : "Join request declined."
        case .invite: "Invitation sent."
        case .respondInvitation:
            attempt.response == "accept" ? "You joined the Circle." : "Invitation declined."
        case .leave: "You left the Circle."
        case .transferOwner: "Circle ownership transferred."
        case .moderator: attempt.makeModerator == true ? "Moderator added." : "Moderator access removed."
        case .updateInvitePolicy:
            attempt.invitePolicy == "members"
                ? "All Circle members can now invite accepted friends."
                : "Only the owner and moderators can now invite accepted friends."
        case .removeMember: "Member removed from this Circle."
        case .close: "Circle closed."
        case .createChannel: "Channel created."
        case .archiveChannel: "Channel archived."
        case .sendMessage: "Message sent."
        case .redactMessage: "Message removed."
        case .blockCreator: "Creator blocked."
        case .report: "Report submitted."
        }
    }

    private func dispatch(
        userID: UUID,
        attempt: CreatorCircleActionAttempt,
        success: String
    ) async -> CreatorCircleActionResult? {
        do {
            guard await isCurrentOwner(userID) else {
                clearAccountScopedDataAfterOwnerCheckFailure(expectedOwnerID: userID)
                return nil
            }
            let result = try await CreatorCirclesService.perform(
                attempt, expectedOwnerID: userID
            )
            let activeSessionOwnerID = (try? CosignBackend.client.auth.currentSession?.user.id) ?? nil
            // The auth listener can trail a completed RPC. Check both its
            // current session and the owner displayed by this panel before a
            // confirmed result updates Circle state.
            guard CreatorCircleAccountScopePolicy.mayApplyMutationResult(
                expectedOwnerID: userID,
                displayedOwnerID: self.userID,
                activeSessionOwnerID: activeSessionOwnerID
            ) else {
                // The server confirmed this request, so only its original
                // owner's retry record may be cleared here.
                try? CreatorCircleActionAttemptStore.clear(userID: userID)
                if self.userID == userID, activeSessionOwnerID != userID {
                    clearAccountScopedDataAfterOwnerCheckFailure(expectedOwnerID: userID)
                }
                return result
            }
            if attempt.operation == .sendMessage {
                updateMessageEcho(
                    attempt,
                    ownerID: userID,
                    status: .sent,
                    serverMessageID: result.resourceID
                )
            }
            if attempt.operation == .sendMessage {
                Task {
                    await ProductAnalyticsService.record(
                        .creatorCircleMessageSent,
                        at: .creatorCommunity,
                        eventID: attempt.requestID,
                        expectedActorID: userID
                    )
                }
            }
            var retryRecordCleared = false
            do {
                try CreatorCircleActionAttemptStore.clear(userID: userID)
                retryRecordCleared = true
                pending = nil; notice = success; actionFailed = false
            } catch {
                pending = attempt
                notice = "Action confirmed. Retry once to clear the saved request."
                actionFailed = true
            }
            if attempt.operation == .sendMessage, retryRecordCleared {
                clearMessageDraft(for: attempt, userID: userID)
            }
            if attempt.operation == .blockCreator, let profileID = attempt.profileID {
                roomRequestID = UUID()
                members.removeAll { $0.profile_id == profileID }
                clearMessages()
            }
            await loadDirectory()
            if attempt.operation == .join, circleSearchResults != nil {
                await searchPublicCircles()
            }
            if let selectedCircleID { await loadRoom(selectedCircleID) }
            return result
        } catch {
            guard self.userID == userID else { return nil }
            if Self.isDefinitivelyRejected(error) {
                clearMessageEcho(for: attempt)
                do {
                    try CreatorCircleActionAttemptStore.clear(userID: userID)
                    pending = nil
                    notice = Self.safeError(error)
                } catch {
                    pending = attempt
                    notice = "The server rejected it, but the saved request could not be cleared. Retry to resolve it."
                }
                actionFailed = true
                if attempt.operation == .respondJoinRequest,
                   let error = error as? PostgrestError,
                   error.code == "40001" || error.code == "42501",
                   let circleID = attempt.circleID, circleID == selectedCircleID {
                    await loadRoom(circleID)
                }
            } else {
                updateMessageEcho(attempt, ownerID: userID, status: .unconfirmed)
                notice = Self.pendingStatus(attempt.operation)
                actionFailed = true
            }
            return nil
        }
    }

    @MainActor private func inviteFriend(_ room: CreatorCircleRoom) async {
        guard !isActionLocked, !inviteSearching,
              selectedCircleID == room.circle_id,
              let expectedOwnerID = userID else { return }
        let requestID = UUID()
        inviteSearchRequestID = requestID
        inviteSearching = true
        defer {
            if inviteSearchRequestID == requestID {
                inviteSearching = false
            }
        }
        guard requestID == inviteSearchRequestID,
              userID == expectedOwnerID, selectedCircleID == room.circle_id else { return }
        guard await isCurrentOwner(expectedOwnerID) else {
            clearAccountScopedDataAfterOwnerCheckFailure(expectedOwnerID: expectedOwnerID)
            return
        }
        let requestedHandle = inviteHandle
        inviteNotice = nil
        do {
            let found = try await CreatorFriendsService.search(
                requestedHandle, expectedOwnerID: expectedOwnerID)
            guard requestID == inviteSearchRequestID else { return }
            let activeSessionOwnerID = (try? CosignBackend.client.auth.currentSession?.user.id) ?? nil
            guard CreatorCircleInviteRequestPolicy.mayContinue(
                expectedOwnerID: expectedOwnerID,
                displayedOwnerID: userID,
                activeSessionOwnerID: activeSessionOwnerID,
                expectedCircleID: room.circle_id,
                selectedCircleID: selectedCircleID
            ) else {
                if userID == expectedOwnerID {
                    if activeSessionOwnerID != expectedOwnerID {
                        clearAccountScopedDataAfterOwnerCheckFailure(expectedOwnerID: expectedOwnerID)
                    } else {
                        inviteNotice = "Circle or account changed while checking the friend. Review it and try again."
                    }
                }
                return
            }
            guard let friend = found.first, friend.friendship_state == "friends" else {
                inviteNotice = "Only accepted friends can be invited. Connect in Friends first."
                return
            }
            if await submit(.relation(.invite, circleID: room.circle_id, profileID: friend.profile_id),
                success: "Invitation sent to @\(friend.handle).") != nil {
                inviteHandle = ""
            }
        } catch {
            guard requestID == inviteSearchRequestID,
                  userID == expectedOwnerID, selectedCircleID == room.circle_id else { return }
            guard await isCurrentOwner(expectedOwnerID) else {
                clearAccountScopedDataAfterOwnerCheckFailure(expectedOwnerID: expectedOwnerID)
                return
            }
            inviteNotice = "Friend status couldn’t be checked. Try again."
        }
    }

    private func confirm(_ action: CreatorCircleConfirmation) async {
        confirmation = nil
        let attempt: CreatorCircleActionAttempt
        let success: String
        switch action {
        case let .close(circleID):
            attempt = .circle(.close, circleID: circleID); success = "Circle closed."
        case let .leave(circleID):
            attempt = .circle(.leave, circleID: circleID); success = "You left the Circle."
        case let .remove(circleID, profileID):
            attempt = .relation(.removeMember, circleID: circleID, profileID: profileID)
            success = "Member removed from this Circle."
        case let .transfer(circleID, profileID):
            attempt = .relation(.transferOwner, circleID: circleID, profileID: profileID)
            success = "Circle ownership transferred."
        case let .declineJoinRequest(circleID, profileID, expectedVersion):
            guard selectedCircleID == circleID, canManage, !roomLoading else { return }
            attempt = .joinRequestResponse(circleID: circleID, profileID: profileID, action: "decline",
                                           expectedVersion: expectedVersion)
            success = "Join request declined."
        case let .redact(circleID, messageID):
            guard selectedCircleID == circleID, canManage,
                  messages.contains(where: { $0.message_id == messageID && !$0.is_redacted }) else { return }
            attempt = .action(.redactMessage, circleID: circleID, messageID: messageID,
                reason: "circle_moderation")
            success = "Message removed."
        case let .blockCreator(target):
            guard scenePhase == .active, accountVerified, userID == target.ownerID,
                  selectedCircleID == target.circleID, selectedChannelID == target.channelID,
                  let viewerProfileID, viewerProfileID != target.profileID,
                  messages.contains(where: {
                      $0.message_id == target.messageID && $0.profile_id == target.profileID && !$0.is_redacted
                  }) else { return }
            attempt = .relation(.blockCreator, circleID: target.circleID, profileID: target.profileID)
            success = "Creator blocked."
        case let .updateInvitePolicy(circleID, expected, updated):
            attempt = .invitePolicy(circleID: circleID, expected: expected, updated: updated)
            success = updated == "members"
                ? "All Circle members can now invite accepted friends."
                : "Only the owner and moderators can now invite accepted friends."
        }
        let result = await submit(attempt, success: success)
        if result != nil {
            switch action {
            case .close, .leave: selectedCircleID = nil; room = nil
            case .remove, .transfer, .declineJoinRequest, .redact, .blockCreator, .updateInvitePolicy: break
            }
        }
    }

    private static func isDefinitivelyRejected(_ error: Error) -> Bool {
        if let error = error as? CreatorCircleServiceError, case .invalidCommand = error { return true }
        guard let error = error as? PostgrestError else { return false }
        return ["22023", "23505", "23514", "40001", "42501", "54000", "55000", "P0001", "28000"]
            .contains(error.code)
    }

    private static func safeError(_ error: Error) -> String {
        guard let error = error as? PostgrestError else {
            return "This action was rejected. Check your access and try again."
        }
        return switch error.code {
        case "42501": "Your rank or Circle membership doesn’t allow this action."
        case "40001":
            error.message == "creator_circle_join_request_changed"
                ? "This join request changed. Review the latest request before deciding."
                : "Circle settings changed elsewhere. Refresh the room and try again."
        case "23505": "A Circle with that detail already exists. Refresh and try again."
        case "22023" where error.message == "creator_circle_message_filtered":
            "This message couldn’t be posted. Edit it to follow the Community Guidelines and send again."
        case "22023", "23514": "Check the Circle details and try again."
        case "55000": "Circle access is unavailable right now."
        case "54000": "This Circle has reached its current limit."
        default: "This action was rejected. Check your access and try again."
        }
    }

    private static func pendingStatus(_ operation: CreatorCircleOperation) -> String {
        switch operation {
        case .create: "Circle creation status is unknown."
        case .join: "Join request status is unknown."
        case .respondJoinRequest: "Join request decision status is unknown."
        case .invite: "Invitation status is unknown."
        case .respondInvitation: "Invitation response status is unknown."
        case .leave: "Leave status is unknown."
        case .transferOwner: "Ownership transfer status is unknown."
        case .moderator: "Moderator change status is unknown."
        case .updateInvitePolicy: "Invitation settings update status is unknown."
        case .removeMember: "Member removal status is unknown."
        case .close: "Circle closure status is unknown."
        case .createChannel: "Channel creation status is unknown."
        case .archiveChannel: "Channel status is unknown."
        case .sendMessage: "Message status is unknown."
        case .redactMessage: "Message removal status is unknown."
        case .blockCreator: "Couldn’t confirm the block. Retry the same request."
        case .report: "Report status is unknown."
        }
    }

    private func focusTitle(_ focus: CreatorCircleFocus, other: String?) -> String {
        focus == .other ? (other ?? "Other") : focus.title
    }

    private func circleTint(for circleID: UUID) -> Color {
        let lightPalette = [
            CosignTheme.purple,
            Color(red: 0.12, green: 0.50, blue: 0.49),
            Color(red: 0.73, green: 0.36, blue: 0.22),
            Color(red: 0.35, green: 0.48, blue: 0.31)
        ]
        let darkPalette = [
            CosignTheme.darkAppearanceAccent,
            Color(red: 0.46, green: 0.78, blue: 0.73),
            Color(red: 1.0, green: 0.67, blue: 0.48),
            Color(red: 0.66, green: 0.84, blue: 0.62)
        ]
        let paletteIndex = circleID.uuidString.utf8.reduce(UInt64(14_695_981_039_346_656_037)) {
            ($0 ^ UInt64($1)) &* 1_099_511_628_211
        } % UInt64(lightPalette.count)
        return (dark ? darkPalette : lightPalette)[Int(paletteIndex)]
    }

    private static func timestamp(_ value: String) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let date = formatter.date(from: value) ?? ISO8601DateFormatter().date(from: value)
        guard let date else { return "" }
        return date.formatted(date: .abbreviated, time: .shortened)
    }
}

private struct CircleMark: View {
    let name: String
    let tint: Color
    var size: CGFloat = 40

    @Environment(\.colorScheme) private var colorScheme

    private var monogram: String {
        let initials = name.split(whereSeparator: \.isWhitespace).prefix(2)
            .compactMap(\.first).map(String.init).joined().uppercased()
        return initials.isEmpty ? "C" : initials
    }

    var body: some View {
        ZStack {
            Circle().strokeBorder(tint.opacity(0.2), lineWidth: max(1, size * 0.025))
            Circle().trim(from: 0.08, to: 0.82)
                .stroke(tint.opacity(0.58), style: StrokeStyle(
                    lineWidth: max(1, size * 0.035), lineCap: .round
                ))
                .rotationEffect(.degrees(-48))
            Circle().fill(tint.opacity(colorScheme == .dark ? 0.22 : 0.1))
                .padding(size * 0.19)
            Text(monogram)
                .font(.system(size: size * 0.27, weight: .bold, design: .rounded))
                .tracking(-0.4)
                .foregroundStyle(tint)
            Circle()
                .fill(tint)
                .frame(width: size * 0.14, height: size * 0.14)
                .overlay(Circle().strokeBorder(
                    colorScheme == .dark ? CosignTheme.darkSurface : CosignTheme.surface,
                    lineWidth: max(1, size * 0.035)
                ))
                .offset(x: size * 0.36, y: -size * 0.28)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

private struct CreatorCircleReportSheet: View {
    let circleID: UUID
    let profileID: UUID?
    let messageID: UUID?
    let retryAvailable: Bool
    let blockedByPendingAction: Bool
    let savedReport: CreatorCircleActionAttempt?
    let busy: Bool
    let onRetry: () async -> Bool
    let onSubmit: (String, String) async -> Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @State private var category = "harassment"
    @State private var details = ""
    @State private var sending = false
    @State private var error: String?

    init(
        circleID: UUID,
        profileID: UUID?,
        messageID: UUID?,
        retryAvailable: Bool,
        blockedByPendingAction: Bool,
        savedReport: CreatorCircleActionAttempt?,
        busy: Bool,
        onRetry: @escaping () async -> Bool,
        onSubmit: @escaping (String, String) async -> Bool
    ) {
        self.circleID = circleID
        self.profileID = profileID
        self.messageID = messageID
        self.retryAvailable = retryAvailable
        self.blockedByPendingAction = blockedByPendingAction
        self.savedReport = savedReport
        self.busy = busy
        self.onRetry = onRetry
        self.onSubmit = onSubmit
        _category = State(initialValue: savedReport?.category ?? "harassment")
        _details = State(initialValue: savedReport?.details ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Reason") {
                    Picker("Category", selection: $category) {
                        Text("Harassment").tag("harassment")
                        Text("Spam").tag("spam")
                        Text("Impersonation").tag("impersonation")
                        Text("Unsafe content").tag("unsafe_content")
                        Text("Other").tag("other")
                    }
                    .disabled(sending || busy || retryAvailable || blockedByPendingAction)
                }
                Section("Details") {
                    TextField("What happened?", text: $details, axis: .vertical)
                        .lineLimit(3...7).accessibilityLabel("Private report details")
                        .disabled(sending || busy || retryAvailable || blockedByPendingAction)
                    Text("Reports aren’t monitored yet. Details are private; don’t include passwords or payment information.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if blockedByPendingAction {
                    Section {
                        Text("Resolve the saved Circle action from Circles before sending this report.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                if retryAvailable {
                    Section {
                        Button(sending ? "Checking…" : "Retry same report") {
                            sending = true
                            Task {
                                let sent = await onRetry()
                                sending = false
                                if sent { dismiss() }
                                else { error = "Cosign still could not confirm the saved report. Retry again when connected." }
                            }
                        }
                        .disabled(sending || busy)
                    } footer: {
                        Text("This retries the original report request with its saved request ID.")
                    }
                }
                if let error { Text(error).font(.footnote).foregroundStyle(CosignTheme.errorColor(isDark: colorScheme == .dark)) }
            }
            .navigationTitle(profileID == nil && messageID == nil ? "Report Circle" : "Report content")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.disabled(sending)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(sending ? "Sending…" : "Send report") {
                        let clean = details.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !clean.isEmpty else { return }
                        sending = true
                        Task {
                            let sent = await onSubmit(category, clean)
                            sending = false
                            if sent { dismiss() }
                            else { error = "Your report could not be confirmed. Retry the saved request from Circles." }
                        }
                    }
                    .disabled(sending || busy || blockedByPendingAction
                        || details.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        || details.unicodeScalars.count > 1200 || retryAvailable)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
