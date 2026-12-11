import SwiftUI
import Supabase

struct DealMessageLink: Equatable {
    let range: NSRange
    let url: URL
}

enum DealMessageLinkPolicy {
    private static let expression = try! NSRegularExpression(
        pattern: #"(?<![A-Za-z0-9_])https://[^\s<>"']+"#,
        options: [.caseInsensitive]
    )
    private static let trailingPunctuation = CharacterSet(charactersIn: ".,!?;:")

    static func safeLinks(in body: String) -> [DealMessageLink] {
        guard !body.isEmpty, body.unicodeScalars.count <= 4_000 else { return [] }
        let source = body as NSString
        return expression.matches(in: body, range: NSRange(location: 0, length: source.length))
            .compactMap { match in
                var linkRange = match.range
                while linkRange.length > 0 {
                    let rawLink = source.substring(with: linkRange)
                    guard let last = rawLink.last else { break }
                    let shouldTrim: Bool
                    switch last {
                    case ")": shouldTrim = rawLink.filter { $0 == ")" }.count > rawLink.filter { $0 == "(" }.count
                    case "]": shouldTrim = rawLink.filter { $0 == "]" }.count > rawLink.filter { $0 == "[" }.count
                    case "}": shouldTrim = rawLink.filter { $0 == "}" }.count > rawLink.filter { $0 == "{" }.count
                    default:
                        shouldTrim = last.unicodeScalars.first.map(trailingPunctuation.contains) ?? false
                    }
                    guard shouldTrim else { break }
                    linkRange.length -= last.utf16.count
                }
                guard linkRange.length > 0 else { return nil }
                let rawLink = source.substring(with: linkRange)
                guard let components = URLComponents(string: rawLink),
                      components.scheme?.lowercased() == "https",
                      let host = components.host, !host.isEmpty,
                      components.user == nil, components.password == nil,
                      let url = components.url else { return nil }
                return DealMessageLink(range: linkRange, url: url)
            }
    }

    static func attributedText(in body: String) -> AttributedString {
        var result = AttributedString()
        var cursor = body.startIndex
        for link in safeLinks(in: body) {
            guard let range = Range(link.range, in: body), cursor <= range.lowerBound else {
                continue
            }
            result.append(AttributedString(body[cursor..<range.lowerBound]))
            var linkedText = AttributedString(body[range])
            linkedText.link = link.url
            result.append(linkedText)
            cursor = range.upperBound
        }
        result.append(AttributedString(body[cursor...]))
        return result
    }
}

enum DealConversationRoutePolicy {
    static func needsReset(activeDealID: UUID?, nextDealID: UUID) -> Bool {
        activeDealID != nextDealID
    }

    static func accepts(
        requestedDealID: UUID,
        activeDealID: UUID?,
        requestGeneration: Int,
        activeGeneration: Int
    ) -> Bool {
        activeDealID == requestedDealID && requestGeneration == activeGeneration
    }

    static func acceptsOwner(expectedOwnerID: UUID, currentOwnerID: UUID?) -> Bool {
        currentOwnerID == expectedOwnerID
    }
}

enum DealConversationCampaignTitlePresentation {
    static func accessibilityDateParts(_ title: String) -> (campaign: String, date: String)? {
        guard let dateRange = title.range(
            of: #"\d{4}-\d{2}-\d{2}$"#,
            options: .regularExpression
        ), dateRange.lowerBound > title.startIndex else {
            return nil
        }

        let separator = title.index(before: dateRange.lowerBound)
        guard title[separator].isWhitespace else { return nil }

        let campaign = title[..<separator]
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let date = String(title[dateRange])
            .replacingOccurrences(of: "-", with: "\u{2011}")
        guard !campaign.isEmpty else { return nil }
        return (campaign: campaign, date: date)
    }

    static func displayTitle(_ title: String) -> String {
        guard let dateRange = title.range(
            of: #"\b\d{4}-\d{2}-\d{2}\b"#,
            options: .regularExpression
        ) else {
            return title
        }

        let dateWithoutBreakOpportunities = String(title[dateRange])
            .replacingOccurrences(of: "-", with: "\u{2011}")
        var displayTitle = title
        displayTitle.replaceSubrange(dateRange, with: dateWithoutBreakOpportunities)
        return displayTitle
    }
}

enum DealConversationComposerPolicy {
    static let maximumMessageUnicodeScalars = 4_000

    static func canEditDraft(
        ownerIsVerified: Bool,
        hasPendingAttempt: Bool,
        isSending: Bool,
        isReadOnly: Bool,
        recoveryBlocked: Bool
    ) -> Bool {
        ownerIsVerified && !hasPendingAttempt && !isSending && !isReadOnly && !recoveryBlocked
    }

    static func canSend(
        ownerIsVerified: Bool,
        hasLoadedConversation: Bool,
        isLoading: Bool,
        failed: Bool,
        isSending: Bool,
        recoveryBlocked: Bool
    ) -> Bool {
        ownerIsVerified && hasLoadedConversation && !isLoading && !failed &&
            !isSending && !recoveryBlocked
    }

    static func canSubmitDraft(conversationCanSend: Bool, draft: String) -> Bool {
        conversationCanSend &&
            draft.unicodeScalars.count <= maximumMessageUnicodeScalars &&
            !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

enum DealMessageRealtimeContract {
    static let event = "deal_messages_changed"

    static func topic(dealID: UUID) -> String {
        "deal:\(dealID.uuidString.lowercased()):messages"
    }
}

enum DealConversationRealtimeRefreshPolicy {
    static let invalidationDebounceNanoseconds: UInt64 = 300_000_000
    // A failed initial join must not leave an open conversation idle for a
    // full minute before it retries its private channel and reconciles history.
    static let reconnectIntervalNanoseconds: UInt64 = 15_000_000_000
    // Realtime is the primary delivery path. A visible, subscribed room still
    // checks periodically so a dropped invalidation cannot leave it stale.
    static let messageRefreshFallbackNanoseconds: UInt64 = 15_000_000_000
    // Give Supabase's socket reconnect a brief opportunity to rejoin before
    // replacing a channel that was already joined but remains unsubscribed.
    static let realtimeReconnectGraceNanoseconds: UInt64 = 5_000_000_000

    static func shouldListen(isSceneActive: Bool, isCancelled: Bool) -> Bool {
        isSceneActive && !isCancelled
    }

    static func shouldRecoverUnsubscribedRealtimeChannel(
        hasSubscribed: Bool,
        isStillUnsubscribed: Bool,
        isSceneActive: Bool,
        isCancelled: Bool
    ) -> Bool {
        hasSubscribed && isStillUnsubscribed &&
            shouldListen(isSceneActive: isSceneActive, isCancelled: isCancelled)
    }

    static func isLoadedOwner(ownerID: UUID, loadedUserID: UUID?) -> Bool {
        ownerID == loadedUserID
    }

    static func matchesScope(
        expectedDealID: UUID,
        activeDealID: UUID?,
        expectedOwnerID: UUID,
        loadedOwnerID: UUID?
    ) -> Bool {
        activeDealID == expectedDealID && loadedOwnerID == expectedOwnerID
    }

    static func shouldRunFallbackRefresh(
        expectedDealID: UUID,
        activeDealID: UUID?,
        expectedOwnerID: UUID,
        loadedOwnerID: UUID?,
        isSceneActive: Bool,
        isCancelled: Bool
    ) -> Bool {
        shouldListen(isSceneActive: isSceneActive, isCancelled: isCancelled) &&
            matchesScope(
                expectedDealID: expectedDealID,
                activeDealID: activeDealID,
                expectedOwnerID: expectedOwnerID,
                loadedOwnerID: loadedOwnerID
            )
    }

    static func canRefresh(
        isSceneActive: Bool,
        isCancelled: Bool,
        isLoading: Bool,
        isLoadingMore: Bool,
        isSending: Bool,
        isRefreshingMessages: Bool = false
    ) -> Bool {
        shouldListen(isSceneActive: isSceneActive, isCancelled: isCancelled) &&
            !isLoading && !isLoadingMore && !isSending && !isRefreshingMessages
    }

    static func shouldFlushPendingRefresh(
        isPending: Bool,
        isSceneActive: Bool,
        isCancelled: Bool,
        isLoading: Bool,
        isLoadingMore: Bool,
        isSending: Bool,
        isRefreshingMessages: Bool = false
    ) -> Bool {
        isPending && canRefresh(
            isSceneActive: isSceneActive,
            isCancelled: isCancelled,
            isLoading: isLoading,
            isLoadingMore: isLoadingMore,
            isSending: isSending,
            isRefreshingMessages: isRefreshingMessages
        )
    }
}

enum DealMessageAttemptPresentationPolicy {
    static func shouldShowLocalEcho(
        pendingMessageID: UUID?, loadedMessageIDs: Set<UUID>
    ) -> Bool {
        guard let pendingMessageID else { return false }
        return !loadedMessageIDs.contains(pendingMessageID)
    }

    static func deliveryStatus(
        isSending: Bool, isConfirmed: Bool, isRejected: Bool
    ) -> String {
        if isConfirmed { return "Sent" }
        if isRejected { return "Not sent" }
        if isSending { return "Sending" }
        return "Not confirmed"
    }
}

enum DealConversationScrollFollowPolicy {
    static let latestMessageBottomThreshold: CGFloat = 88

    static func shouldFollowLatest(
        isInitialLoad: Bool,
        isAccessibilitySize: Bool,
        isNearBottom: Bool
    ) -> Bool {
        if isInitialLoad { return !isAccessibilitySize }
        return isNearBottom
    }
}

private struct DealConversationBottomPositionPreferenceKey: PreferenceKey {
    static let defaultValue: CGFloat = .greatestFiniteMagnitude

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}

enum DealConversationRealtimePresentation: Equatable {
    case connecting
    case live
    case syncing
    case paused

    var title: String {
        switch self {
        case .connecting: "Connecting"
        case .live: "Live"
        case .syncing: "Syncing"
        case .paused: "Paused"
        }
    }

    var accessibilityHint: String {
        switch self {
        case .connecting: "Connecting to live conversation updates."
        case .live: "This conversation is connected to live updates."
        case .syncing: "Live updates are reconnecting. Messages are checked periodically."
        case .paused: "Live updates pause while the app is inactive."
        }
    }
}

struct DealConversationNoticeScope: Hashable {
    let target: DealMessageNoticeTarget
    let ownerID: UUID
    let allowsLegacyFallback: Bool
}

private enum DealConversationNoticeAccessError: Error {
    case unavailable
}

// Both parties use the same canonical private deal thread.
struct DealConversationView: View {
    let dealID: UUID
    let counterpartyName: String
    private let fallbackCampaignTitle: String
    let deliverablesRole: DealDeliverableActorRole?
    let contractWorkspaceID: UUID?
    let contractBrandName: String?
    let forceReadOnly: Bool
    private let noticeScope: DealConversationNoticeScope?

    init(
        dealID: UUID,
        counterpartyName: String,
        campaignTitle: String,
        deliverablesRole: DealDeliverableActorRole?,
        contractWorkspaceID: UUID? = nil,
        contractBrandName: String? = nil,
        forceReadOnly: Bool = false,
        noticeScope: DealConversationNoticeScope? = nil
    ) {
        self.dealID = dealID
        self.counterpartyName = counterpartyName
        self.fallbackCampaignTitle = campaignTitle
        self.deliverablesRole = deliverablesRole
        self.contractWorkspaceID = contractWorkspaceID
        self.contractBrandName = contractBrandName
        self.forceReadOnly = forceReadOnly
        self.noticeScope = noticeScope
    }

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.scenePhase) private var scenePhase
    @FocusState private var composerFocused: Bool
    @State private var messages: [DealMessage] = []
    @State private var cursor: DealMessageCursor?
    @State private var stage: CosignDealStage?
    @State private var withdrawnDealID: UUID?
    @State private var loading = true
    @State private var failed = false
    @State private var accessDenied = false
    @State private var hasLoadedConversation = false
    @State private var refreshNotice: String?
    @State private var loadingMore = false
    @State private var moreFailed = false
    @State private var sending = false
    @State private var draft = ""
    @State private var pending: DealMessageAttempt?
    @State private var messageReport: ContentSafetyReportTarget?
    @State private var notice: String?
    @State private var userID: UUID?
    @State private var recoveryBlocked = false
    @State private var loadedUserID: UUID?
    @State private var activeDealID: UUID?
    @State private var refreshGeneration = 0
    @State private var sendGeneration = 0
    @State private var attemptConfirmed = false
    @State private var attemptRejected = false
    @State private var draftSaveTask: Task<Void, Never>?
    @State private var realtimeConnectionGeneration = 0
    @State private var realtimePresentation: DealConversationRealtimePresentation = .connecting
    @State private var realtimeRefreshPending = false
    @State private var realtimeRefreshInFlight = false
    @State private var realtimeDebounceTask: Task<Void, Never>?
    @State private var conversationIsNearBottom = true
    @State private var messageToFollow: UUID?
    @State private var verifiedNotice: DealMessageNoticeTarget?
    @State private var verifiedNoticeCampaignTitle: String?

    private var realtimeTaskKey: String {
        "\(dealID.uuidString.lowercased())-\(scenePhase == .active ? "active" : "inactive")-\(realtimeConnectionGeneration)"
    }

    private var conversationDraftScope: String {
        "deal:\(dealID.uuidString.lowercased())"
    }

    private var dark: Bool { colorScheme == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var surface: Color { dark ? CosignTheme.darkSurface : CosignTheme.softSurface }
    private var accent: Color { CosignTheme.selectionAccent(isDark: dark) }
    private var realtimePresentationColor: Color {
        switch realtimePresentation {
        case .live:
            dark ? CosignTheme.darkSuccessInk : CosignTheme.successInk
        case .syncing:
            dark ? CosignTheme.darkWarningInk : CosignTheme.warningInk
        case .connecting, .paused:
            muted
        }
    }
    private var avatarInitials: String {
        String(counterpartyName
            .split(whereSeparator: \.isWhitespace)
            .prefix(2)
            .compactMap(\.first))
            .uppercased()
    }
    private var viewerRoleLabel: String? {
        guard let deliverablesRole else { return nil }
        return deliverablesRole == .creator ? "Creator" : "Brand"
    }
    private var stageContextLabel: String? {
        guard let stage else { return nil }
        return switch stage {
        case .acceptedOrOutreach: "Agreement not signed"
        case .contractPending: "Agreement pending"
        case .signedPreStart: "Signed · work not started"
        case .inProgress: "Work in progress"
        case .creatorMarkedComplete: "Submitted for review"
        case .brandDispute: "Completion under review"
        case .approved: "Work approved"
        case .paymentDue, .paymentInProgress: nil // The payment projection below owns this detail.
        case .completed: "Completed"
        case .readOnlyArchive: "Archived"
        }
    }
    private var stageContextSymbol: String {
        switch stage {
        case .some(.acceptedOrOutreach), .some(.contractPending): "doc.text"
        case .some(.signedPreStart): "checkmark.seal"
        case .some(.inProgress): "arrow.trianglehead.2.clockwise.rotate.90"
        case .some(.creatorMarkedComplete): "paperplane"
        case .some(.brandDispute): "eye"
        case .some(.approved): "checkmark.circle"
        case .some(.completed): "checkmark.seal.fill"
        case .some(.readOnlyArchive): "archivebox"
        case .some(.paymentDue), .some(.paymentInProgress), .none:
            "bubble.left.and.bubble.right"
        }
    }
    private var readOnly: Bool {
        confirmedWithdrawal || stage == .completed || stage == .readOnlyArchive
    }
    private var confirmedWithdrawal: Bool {
        forceReadOnly || withdrawnDealID == dealID
    }
    private var ownerIsVerified: Bool {
        activeDealID == dealID && userID != nil && userID == loadedUserID && mayPresentNoticeConversation
    }
    private var mayPresentNoticeConversation: Bool {
        guard let noticeScope else { return true }
        return hasLoadedConversation && !accessDenied && loadedUserID == noticeScope.ownerID &&
            (try? CosignBackend.client.auth.currentSession?.user.id) == noticeScope.ownerID
    }
    private var campaignTitle: String {
        guard ownerIsVerified, verifiedNotice == noticeScope?.target, let verifiedNoticeCampaignTitle
        else { return fallbackCampaignTitle }
        return verifiedNoticeCampaignTitle
    }
    private var canEditDraft: Bool {
        !accessDenied && DealConversationComposerPolicy.canEditDraft(
            ownerIsVerified: ownerIsVerified,
            hasPendingAttempt: pending != nil,
            isSending: sending,
            isReadOnly: readOnly,
            recoveryBlocked: recoveryBlocked
        )
    }
    private var canSendMessage: Bool {
        !confirmedWithdrawal && DealConversationComposerPolicy.canSend(
            ownerIsVerified: ownerIsVerified,
            hasLoadedConversation: hasLoadedConversation,
            isLoading: loading,
            failed: failed,
            isSending: sending,
            recoveryBlocked: recoveryBlocked
        )
    }
    private var canSubmitNewMessage: Bool {
        DealConversationComposerPolicy.canSubmitDraft(
            conversationCanSend: canSendMessage,
            draft: draft
        )
    }
    private var sendMessageAccessibilityHint: String {
        if draftExceedsLimit { return "Message exceeds the 4,000-character limit." }
        if draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "Enter a message to enable sending."
        }
        if !canSendMessage { return "Wait for the conversation to finish loading before sending." }
        return "Sends this message to the deal conversation."
    }
    private var deliverablesReady: Bool {
        guard let deliverablesRole else { return false }
        return DealDeliverablesView.isEnabled(for: deliverablesRole)
    }
    private var draftExceedsLimit: Bool {
        draft.unicodeScalars.count > DealConversationComposerPolicy.maximumMessageUnicodeScalars
    }
    private func isConversationAccessFailure(_ error: Error) -> Bool {
        if error is DealConversationNoticeAccessError { return true }
        guard let error = error as? PostgrestError else { return false }
        return ["28000", "42501", "PGRST116"].contains(error.code)
    }

    @MainActor private func hideDeniedConversation() {
        messageReport = nil
        refreshGeneration += 1
        sendGeneration += 1
        messages = []
        messageToFollow = nil
        cursor = nil
        stage = nil
        hasLoadedConversation = false
        refreshNotice = nil
        notice = nil
        loading = false
        loadingMore = false
        moreFailed = false
        sending = false
        failed = true
        accessDenied = true
        composerFocused = false
    }

    @MainActor private func publishHistory(_ page: DealMessagePage) {
        let latest = page.messages.first?.message_id
        if latest != messages.first?.message_id {
            // Capture the viewport before inserting a message changes its bottom position.
            messageToFollow = DealConversationScrollFollowPolicy.shouldFollowLatest(
                isInitialLoad: messages.isEmpty,
                isAccessibilitySize: dynamicTypeSize.isAccessibilitySize,
                isNearBottom: conversationIsNearBottom
            ) ? latest : nil
        }
        messages = page.messages
        cursor = page.nextCursor
    }

    @MainActor private func authenticatedOwnerMatches(_ expectedOwnerID: UUID) async -> Bool {
        guard activeDealID == dealID,
              userID == expectedOwnerID,
              loadedUserID == expectedOwnerID else { return false }
        if let noticeScope, noticeScope.ownerID != expectedOwnerID { return false }
        let currentOwnerID = try? CosignBackend.client.auth.currentSession?.user.id
        guard DealConversationRoutePolicy.acceptsOwner(
            expectedOwnerID: expectedOwnerID,
            currentOwnerID: currentOwnerID
        ) else { return false }
        return activeDealID == dealID && userID == expectedOwnerID &&
            loadedUserID == expectedOwnerID
    }

    @MainActor private func reloadForCurrentOwner() async {
        resetForIdentityChange()
        realtimeConnectionGeneration += 1
        await refresh()
    }

    private var releaseConversationReady: Bool {
        switch deliverablesRole {
        case .creator: CosignBackend.dealCommunicationEnabled(.creatorConversation)
        case .brand: CosignBackend.dealCommunicationEnabled(.brandInbox) && contractWorkspaceID != nil
        case nil: false
        }
    }

    var body: some View {
        if CosignBackend.isProduction && !releaseConversationReady {
            ContentUnavailableView("Conversation unavailable", systemImage: "bubble.left")
        } else {
            conversationContent
        }
    }

    private var conversationContent: some View {
        VStack(spacing: 0) {
            if !dynamicTypeSize.isAccessibilitySize && !accessDenied && mayPresentNoticeConversation {
                conversationHeader
            }
            GeometryReader { scrollViewport in
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(spacing: 15) {
                            if dynamicTypeSize.isAccessibilitySize && !accessDenied && mayPresentNoticeConversation {
                                conversationHeader
                            }
                            if loading {
                                loadingState
                            } else if failed || !mayPresentNoticeConversation {
                                loadFailure
                            } else {
                                if let refreshNotice {
                                    refreshFailureState(refreshNotice)
                                }
                                brandWithdrawalPreview
                                if !CosignBackend.isProduction, let stage, let role = deliverablesRole,
                                   DealPaymentStatusView.isRelevant(stage) {
                                    DealPaymentStatusView(
                                        dealID: dealID,
                                        role: role,
                                        stage: stage,
                                        brandWorkspaceID: role == .brand ? contractWorkspaceID : nil,
                                        onStageChange: { self.stage = $0 }
                                    )
                                }
                                if !CosignBackend.isProduction, !confirmedWithdrawal, let role = deliverablesRole,
                                   DealReviewView.isEnabled(for: role) {
                                    DealReviewView(
                                        dealID: dealID,
                                        role: role,
                                        completed: stage == .completed || stage == .readOnlyArchive
                                    )
                                }
                                if cursor != nil {
                                    Button {
                                        Task { await loadMore() }
                                    } label: {
                                        HStack(spacing: 8) {
                                            if loadingMore {
                                                ProgressView().controlSize(.small)
                                                    .accessibilityHidden(true)
                                            }
                                            Text(loadingMore ? "Loading earlier messages…" :
                                                 moreFailed ? "Retry earlier messages" : "Earlier messages")
                                        }
                                        .font(.footnote.weight(.semibold))
                                        .foregroundStyle(accent)
                                        .frame(minHeight: 44)
                                        .contentShape(Rectangle())
                                    }
                                    .disabled(loadingMore)
                                    .accessibilityLabel(loadingMore ? "Loading earlier messages" :
                                        moreFailed ? "Retry earlier messages" : "Earlier messages")
                                    .accessibilityHint("Loads earlier messages in this conversation")
                                }
                                if messages.isEmpty, pending == nil, !recoveryBlocked {
                                    emptyState
                                }
                                ForEach(Array(messages.reversed())) { message in
                                    messageBubble(message)
                                        .modifier(MessageSafetyReportAction(
                                            available: !message.sent_by_me && canReportMessages,
                                            open: { openMessageReport(message) }
                                        ))
                                }
                                if let pending,
                                   DealMessageAttemptPresentationPolicy.shouldShowLocalEcho(
                                    pendingMessageID: pending.messageID,
                                    loadedMessageIDs: Set(messages.map(\.message_id))
                                   ) {
                                    pendingMessageBubble(pending)
                                }
                            }
                            GeometryReader { bottomGeometry in
                                Color.clear.preference(
                                    key: DealConversationBottomPositionPreferenceKey.self,
                                    value: bottomGeometry.frame(in: .named("deal-conversation-scroll")).minY
                                )
                            }
                            .frame(height: 1)
                            .id("conversation-bottom")
                        }
                        .frame(maxWidth: CosignTheme.workspaceContentMaxWidth)
                        .frame(maxWidth: .infinity)
                        .padding(.horizontal, CosignTheme.mobileContentInset).padding(.vertical, 18)
                    }
                    .coordinateSpace(name: "deal-conversation-scroll")
                    .scrollDismissesKeyboard(.interactively)
                    .refreshable { await refresh() }
                    .scrollIndicators(.hidden)
                    .background(dark ? CosignTheme.darkCanvas : CosignTheme.canvas)
                    .onPreferenceChange(DealConversationBottomPositionPreferenceKey.self) { bottomY in
                        conversationIsNearBottom = bottomY <=
                            scrollViewport.size.height + DealConversationScrollFollowPolicy.latestMessageBottomThreshold
                    }
                    .onChange(of: messages.first?.message_id) { _, newID in
                        guard let newID, messageToFollow == newID else { return }
                        messageToFollow = nil
                        DispatchQueue.main.async {
                            guard activeDealID == dealID, !accessDenied,
                                  messages.first?.message_id == newID else { return }
                            proxy.scrollTo("conversation-bottom", anchor: .bottom)
                        }
                    }
                    .onChange(of: pending?.messageID) { _, newID in
                        guard newID != nil else { return }
                        DispatchQueue.main.async {
                            proxy.scrollTo("conversation-bottom", anchor: .bottom)
                        }
                    }
                    .onChange(of: composerFocused) { _, focused in
                        guard focused else { return }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                            proxy.scrollTo("conversation-bottom", anchor: .bottom)
                        }
                    }
                }
            }
            if !accessDenied && mayPresentNoticeConversation {
                Divider()
                composer
            }
        }
        .navigationTitle(dynamicTypeSize.isAccessibilitySize ? "" : "Conversation")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            guard let role = deliverablesRole else { return }
            let route = ProductAnalyticsNestedRoutePolicy.dealConversation(
                isCreator: role == .creator
            )
            guard let analyticsOwnerID = ProductAnalyticsService.currentAuthenticatedActorID,
                  noticeScope.map({ $0.ownerID == analyticsOwnerID }) ?? true else { return }
            Task { await ProductAnalyticsService.recordPageView(route, expectedActorID: analyticsOwnerID) }
        }
        .toolbar {
            if dynamicTypeSize.isAccessibilitySize {
                ToolbarItem(placement: .principal) {
                    Text("Conversation")
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .dynamicTypeSize(.xSmall ... .large)
                        .accessibilityAddTraits(.isHeader)
                }
            }
            if mayPresentNoticeConversation, !accessDenied, deliverablesRole == .creator {
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink {
                        CreatorDealWorkspaceView(dealID: dealID)
                    } label: {
                        Image(systemName: "doc.text")
                    }
                    .accessibilityLabel(CosignBackend.isProduction ? "Deal details" : "Agreement and deal details")
                }
            } else if mayPresentNoticeConversation, !CosignBackend.isProduction, !accessDenied, deliverablesRole == .brand,
                      let contractWorkspaceID, let contractBrandName {
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink {
                        BrandContractsView(
                            workspaceID: contractWorkspaceID,
                            brandName: contractBrandName,
                            initialDealID: dealID
                        )
                    } label: {
                        Image(systemName: "doc.text")
                    }
                    .accessibilityLabel("Open agreement")
                }
            }
            if mayPresentNoticeConversation, !CosignBackend.isProduction, !accessDenied,
               !confirmedWithdrawal, deliverablesReady, let role = deliverablesRole {
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink {
                        DealDeliverablesView(dealID: dealID, role: role, standalone: true)
                    } label: {
                        Image(systemName: "checklist")
                    }
                    .accessibilityLabel("Deliverables")
                }
            }
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { composerFocused = false }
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
        .onChange(of: dealID) { _, newDealID in
            resetForDealChange(to: newDealID)
        }
        .sheet(item: $messageReport) { target in
            ContentSafetyReportSheet(target: target)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { messageReport = nil }
            realtimePresentation = phase == .active ? .connecting : .paused
        }
        .task(id: realtimeTaskKey) {
            resetForDealChange(to: dealID)
            realtimePresentation = scenePhase == .active ? .connecting : .paused
            await refreshWhileActive()
        }
        .task { await watchAuthChanges() }
        .onDisappear {
            messageReport = nil
            draftSaveTask?.cancel()
            draftSaveTask = nil
            persistConversationDraft(draft)
            realtimeDebounceTask?.cancel()
            realtimeDebounceTask = nil
            realtimeRefreshPending = false
            realtimeRefreshInFlight = false
        }
    }

    @ViewBuilder private var brandWithdrawalPreview: some View {
        if !CosignBackend.isProduction, deliverablesRole == .brand, ownerIsVerified,
           let actorID = userID, let workspaceID = contractWorkspaceID, let stage,
           Bundle.main.object(forInfoDictionaryKey: "COSIGN_ENABLE_BRAND_CONTRACTS_PREVIEW") as? String == "YES",
           BrandPreStartWithdrawalPanel.isRelevant(at: stage) {
            BrandPreStartWithdrawalPanel(actorID: actorID, workspaceID: workspaceID, dealID: dealID, stage: stage) {
                guard activeDealID == dealID, userID == actorID, loadedUserID == actorID else { return }
                withdrawnDealID = dealID
                self.stage = .readOnlyArchive
                composerFocused = false
            }
            .id("\(actorID.uuidString):\(workspaceID.uuidString):\(dealID.uuidString)")
        }
    }

    private var conversationHeader: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                ZStack {
                    Circle()
                        .fill(
                            LinearGradient(
                                colors: [accent.opacity(dark ? 0.34 : 0.22),
                                         dark ? CosignTheme.darkSoftSurface : CosignTheme.lavenderWash],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                    Circle().strokeBorder(accent.opacity(dark ? 0.4 : 0.25), lineWidth: 1)
                    if avatarInitials.isEmpty {
                        Image(systemName: "person.fill")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(accent)
                    } else {
                        Text(avatarInitials)
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(accent)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                }
                .frame(width: 46, height: 46)
                .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 3) {
                    Text(counterpartyName)
                        .font(.headline.weight(.semibold))
                        .foregroundStyle(ink)
                        .fixedSize(horizontal: false, vertical: true)
                    campaignTitleLabel
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            Group {
                if dynamicTypeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 8) {
                        if let viewerRoleLabel {
                            viewerRoleContext(viewerRoleLabel)
                        }
                        if let stageContextLabel {
                            stageContextBadge(stageContextLabel)
                        }
                    }
                } else {
                    HStack(spacing: 8) {
                        if let viewerRoleLabel {
                            viewerRoleContext(viewerRoleLabel)
                        }
                        if let stageContextLabel {
                            stageContextBadge(stageContextLabel)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 6) {
                Circle()
                    .fill(realtimePresentationColor)
                    .frame(width: 7, height: 7)
                    .accessibilityHidden(true)
                Text(realtimePresentation.title)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(muted)
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Conversation connection: \(realtimePresentation.title)")
            .accessibilityHint(realtimePresentation.accessibilityHint)
        }
        .frame(maxWidth: CosignTheme.workspaceContentMaxWidth, alignment: .leading)
        .padding(14)
        .background {
            let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
            if dark {
                shape.fill(surface)
            } else {
                shape.fill(CosignTheme.contentGlassWash)
            }
        }
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(
                    CosignTheme.contentBorderStyle(isDark: dark),
                    lineWidth: 1
                )
        }
        .frame(maxWidth: .infinity, alignment: .center)
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
    }

    @ViewBuilder
    private var campaignTitleLabel: some View {
        if dynamicTypeSize.isAccessibilitySize,
           let parts = DealConversationCampaignTitlePresentation.accessibilityDateParts(campaignTitle) {
            VStack(alignment: .leading, spacing: 0) {
                Text(parts.campaign)
                    .font(.subheadline)
                    .foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
                Text(parts.date)
                    .font(.subheadline)
                    .foregroundStyle(muted)
                    .lineLimit(1)
                    .minimumScaleFactor(0.82)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Campaign: \(campaignTitle)")
        } else {
            Text(DealConversationCampaignTitlePresentation.displayTitle(campaignTitle))
                .font(.subheadline)
                .foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel("Campaign: \(campaignTitle)")
        }
    }

    @MainActor private func resetForDealChange(to nextDealID: UUID) {
        guard DealConversationRoutePolicy.needsReset(
            activeDealID: activeDealID, nextDealID: nextDealID
        ) else { return }

        messageReport = nil
        // Invalidate in-flight reads and sends before replacing visible data.
        if let activeDealID {
            persistConversationDraft(draft, for: activeDealID)
        }
        draftSaveTask?.cancel()
        draftSaveTask = nil
        activeDealID = nextDealID
        realtimePresentation = .connecting
        refreshGeneration += 1
        sendGeneration += 1
        messages = []
        messageToFollow = nil
        cursor = nil
        stage = nil
        loading = true
        failed = false
        accessDenied = false
        hasLoadedConversation = false
        refreshNotice = nil
        loadingMore = false
        moreFailed = false
        sending = false
        draft = ""
        pending = nil
        notice = nil
        userID = nil
        loadedUserID = nil
        recoveryBlocked = false
        attemptConfirmed = false
        attemptRejected = false
        realtimeDebounceTask?.cancel()
        realtimeDebounceTask = nil
        realtimeRefreshPending = false
        realtimeRefreshInFlight = false
    }

    @MainActor private func resetForIdentityChange() {
        messageReport = nil
        persistConversationDraft(draft)
        draftSaveTask?.cancel()
        draftSaveTask = nil
        refreshGeneration += 1
        realtimePresentation = .connecting
        sendGeneration += 1
        messages = []
        messageToFollow = nil
        cursor = nil
        stage = nil
        loading = true
        failed = false
        accessDenied = false
        hasLoadedConversation = false
        refreshNotice = nil
        loadingMore = false
        moreFailed = false
        sending = false
        draft = ""
        pending = nil
        notice = nil
        userID = nil
        loadedUserID = nil
        recoveryBlocked = false
        attemptConfirmed = false
        attemptRejected = false
        realtimeDebounceTask?.cancel()
        realtimeDebounceTask = nil
        realtimeRefreshPending = false
        realtimeRefreshInFlight = false
    }

    @MainActor private func refreshWhileActive() async {
        defer {
            realtimeDebounceTask?.cancel()
            realtimeDebounceTask = nil
            realtimeRefreshPending = false
            realtimeRefreshInFlight = false
        }
        guard DealConversationRealtimeRefreshPolicy.shouldListen(
            isSceneActive: scenePhase == .active,
            isCancelled: Task.isCancelled
        ) else {
            realtimePresentation = .paused
            return
        }

        realtimePresentation = .connecting
        await refresh()
        while DealConversationRealtimeRefreshPolicy.shouldListen(
            isSceneActive: scenePhase == .active,
            isCancelled: Task.isCancelled
        ) {
            do {
                let client = try CosignBackend.client
                guard let ownerID = client.auth.currentSession?.user.id else {
                    await refresh()
                    guard await waitForRealtimeRetry() else { return }
                    continue
                }
                if let noticeScope {
                    guard ownerID == noticeScope.ownerID else { return }
                    guard hasLoadedConversation, !accessDenied else {
                        await refresh()
                        guard await waitForRealtimeRetry() else { return }
                        continue
                    }
                }
                guard DealConversationRealtimeRefreshPolicy.isLoadedOwner(
                    ownerID: ownerID, loadedUserID: loadedUserID
                ) else {
                    await refresh()
                    guard await waitForRealtimeRetry() else { return }
                    continue
                }

                guard DealConversationRealtimeRefreshPolicy.matchesScope(
                    expectedDealID: dealID,
                    activeDealID: activeDealID,
                    expectedOwnerID: ownerID,
                    loadedOwnerID: loadedUserID
                ) else {
                    await refresh()
                    guard await waitForRealtimeRetry() else { return }
                    continue
                }

                let channel = client.channel(DealMessageRealtimeContract.topic(dealID: dealID)) { config in
                    config.isPrivate = true
                }
                let updates = channel.broadcastStream(event: DealMessageRealtimeContract.event)
                let reconnects = channel.statusChange
                let reconnectTask = Task { @MainActor in
                    var hasSubscribed = false
                    for await status in reconnects {
                        guard DealConversationRealtimeRefreshPolicy.shouldListen(
                            isSceneActive: scenePhase == .active,
                            isCancelled: Task.isCancelled
                        ) else { break }
                        if case .subscribed = status {
                            guard let currentOwnerID = client.auth.currentSession?.user.id,
                                  currentOwnerID == ownerID,
                                  DealConversationRealtimeRefreshPolicy.matchesScope(
                                    expectedDealID: dealID,
                                    activeDealID: activeDealID,
                                    expectedOwnerID: ownerID,
                                    loadedOwnerID: loadedUserID
                                  ) else { break }
                            realtimePresentation = .live
                            if hasSubscribed {
                                scheduleRealtimeRefresh()
                            } else {
                                hasSubscribed = true
                            }
                            continue
                        }

                        guard case .unsubscribed = status, hasSubscribed else { continue }
                        realtimePresentation = .syncing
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
                              DealConversationRealtimeRefreshPolicy.matchesScope(
                                expectedDealID: dealID,
                                activeDealID: activeDealID,
                                expectedOwnerID: ownerID,
                                loadedOwnerID: loadedUserID
                              ) else { break }

                        // The stream loop below is waiting for this channel.
                        // Removing it ends the stale listener; changing the
                        // task key then creates a fresh private, deal-scoped
                        // channel. The post-subscribe refresh closes any gap.
                        await client.removeChannel(channel)
                        realtimeConnectionGeneration += 1
                        return
                    }
                }

                do {
                    try await channel.subscribeWithError()
                    guard let currentOwnerID = client.auth.currentSession?.user.id,
                          currentOwnerID == ownerID else {
                        reconnectTask.cancel()
                        await client.removeChannel(channel)
                        return
                    }
                    guard DealConversationRealtimeRefreshPolicy.shouldListen(
                        isSceneActive: scenePhase == .active,
                        isCancelled: Task.isCancelled
                    ), DealConversationRealtimeRefreshPolicy.matchesScope(
                        expectedDealID: dealID,
                        activeDealID: activeDealID,
                        expectedOwnerID: ownerID,
                        loadedOwnerID: loadedUserID
                    ) else {
                        reconnectTask.cancel()
                        await client.removeChannel(channel)
                        return
                    }
                    realtimePresentation = .live

                    // Read once after subscribing so a message arriving between
                    // the initial query and channel join cannot be missed.
                    await refresh()
                    let fallbackRefreshTask = Task { @MainActor in
#if DEBUG
                        if ProcessInfo.processInfo.arguments.contains("-cosign.disableDealMessageFallbackForUITests") {
                            return
                        }
#endif
                        while DealConversationRealtimeRefreshPolicy.shouldListen(
                            isSceneActive: scenePhase == .active,
                            isCancelled: Task.isCancelled
                        ) {
                            do {
                                try await Task.sleep(
                                    nanoseconds: DealConversationRealtimeRefreshPolicy
                                        .messageRefreshFallbackNanoseconds
                                )
                            } catch {
                                return
                            }
                            guard DealConversationRealtimeRefreshPolicy.shouldRunFallbackRefresh(
                                expectedDealID: dealID,
                                activeDealID: activeDealID,
                                expectedOwnerID: ownerID,
                                loadedOwnerID: loadedUserID,
                                isSceneActive: scenePhase == .active,
                                isCancelled: Task.isCancelled
                            ), let currentOwnerID = client.auth.currentSession?.user.id,
                               currentOwnerID == ownerID,
                               activeDealID == dealID,
                               loadedUserID == ownerID else { return }
                            scheduleRealtimeRefresh()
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
                        guard currentOwnerID == ownerID else { break }
                        guard DealConversationRealtimeRefreshPolicy.matchesScope(
                                expectedDealID: dealID,
                                activeDealID: activeDealID,
                                expectedOwnerID: ownerID,
                                loadedOwnerID: loadedUserID
                              ) else { break }
                        // Broadcast carries no message content; refresh only via
                        // the party-authorized list RPC.
                        scheduleRealtimeRefresh()
                    }
                    if scenePhase == .active && !Task.isCancelled {
                        realtimePresentation = .syncing
                    }
                    fallbackRefreshTask.cancel()
                } catch {
                    // Keep the thread usable when Realtime is unavailable.
                    if scenePhase == .active && !Task.isCancelled {
                        realtimePresentation = .syncing
                    }
                }
                reconnectTask.cancel()
                await client.removeChannel(channel)
            } catch {
                // Authentication and connection failures are retried below.
            }

            guard await waitForRealtimeRetry() else { return }
            await refresh()
        }
    }

    private func viewerRoleContext(_ role: String) -> some View {
        Text("You · \(role)")
            .font(.caption.weight(.medium))
            .foregroundStyle(muted)
            .accessibilityLabel("Your role: \(role)")
    }

    private func stageContextBadge(_ label: String) -> some View {
        Label(label, systemImage: stageContextSymbol)
            .font(.caption.weight(.semibold))
            .foregroundStyle(accent)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(CosignTheme.selectionSurface(isDark: dark), in: Capsule())
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Deal status: \(label)")
    }

    @MainActor private func scheduleRealtimeRefresh() {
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
            await flushPendingRealtimeRefresh()
        }
    }

    @MainActor private func flushPendingRealtimeRefresh() async {
        guard DealConversationRealtimeRefreshPolicy.shouldFlushPendingRefresh(
                isPending: realtimeRefreshPending,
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
        await refresh()
        realtimeRefreshInFlight = false
        await flushPendingRealtimeRefresh()
    }

    @MainActor private func waitForRealtimeRetry() async -> Bool {
        realtimePresentation = scenePhase == .active ? .syncing : .paused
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

    private var loadingState: some View {
        statePanel {
            HStack(spacing: 11) {
                ProgressView().tint(accent)
                    .accessibilityHidden(true)
                Text("Loading messages")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(muted)
                    .accessibilityAddTraits(.updatesFrequently)
            }
            .frame(maxWidth: .infinity, minHeight: 92, alignment: .center)
        }
    }

    private var loadFailure: some View {
        statePanel {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "arrow.clockwise.circle")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(accent)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 8) {
                    Text("Messages couldn’t load.")
                        .font(.headline.weight(.semibold))
                        .foregroundStyle(ink)
                        .accessibilityAddTraits(.isHeader)
                    Text("Try again to load this thread.")
                        .font(.subheadline)
                        .foregroundStyle(muted)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Retry") { Task { await refresh() } }
                        .buttonStyle(.borderedProminent)
                        .tint(accent)
                        .frame(minHeight: 44)
                        .accessibilityLabel("Retry loading messages")
                        .accessibilityHint("Reloads this deal conversation.")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.vertical, 4)
        }
    }

    private func refreshFailureState(_ message: String) -> some View {
        statePanel {
            HStack(alignment: .center, spacing: 10) {
                Image(systemName: "arrow.clockwise.circle")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(accent)
                    .accessibilityHidden(true)
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button("Retry") { Task { await refresh() } }
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(accent)
                    .frame(minWidth: 44, minHeight: 44)
                    .accessibilityLabel("Retry refreshing messages")
            }
            .padding(.vertical, 2)
        }
    }

    private var emptyState: some View {
        statePanel {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "bubble.left.and.bubble.right")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(accent)
                    .frame(width: 38, height: 38)
                    .background(CosignTheme.selectionSurface(isDark: dark), in: Circle())
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 5) {
                    Text("No messages yet")
                        .font(.headline.weight(.semibold))
                        .foregroundStyle(ink)
                    if !readOnly {
                        Text("Use this thread for campaign questions and updates.")
                            .font(.subheadline)
                            .foregroundStyle(muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(minHeight: 94, alignment: .center)
        }
        .accessibilityElement(children: .combine)
    }

    private var canReportMessages: Bool {
        scenePhase == .active && activeDealID == dealID && hasLoadedConversation
            && !accessDenied && userID != nil && userID == loadedUserID
    }

    @MainActor private func openMessageReport(_ message: DealMessage) {
        guard canReportMessages, !message.sent_by_me, let userID,
              ContentSafetyReportService.currentOwnerID == userID,
              messages.contains(where: { $0.message_id == message.message_id && !$0.sent_by_me }) else { return }
        composerFocused = false
        messageReport = ContentSafetyReportTarget(
            kind: .dealMessage, ownerID: userID, contextID: dealID, messageID: message.message_id
        )
    }

    private func messageBubble(_ message: DealMessage) -> some View {
        HStack {
            if message.sent_by_me { Spacer(minLength: 28) }
            VStack(alignment: message.sent_by_me ? .trailing : .leading, spacing: 5) {
                messageMetadata(message)

                Text(DealMessageLinkPolicy.attributedText(in: message.body))
                    .font(.body)
                    .foregroundStyle(message.sent_by_me ? Color.white : ink)
                    .tint(message.sent_by_me ? Color.white : accent)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 360, alignment: .leading)
                    .padding(.horizontal, 14).padding(.vertical, 11)
                    .background {
                        UnevenRoundedRectangle(
                            cornerRadii: .init(
                                topLeading: 18,
                                bottomLeading: message.sent_by_me ? 18 : 5,
                                bottomTrailing: message.sent_by_me ? 5 : 18,
                                topTrailing: 18
                            ),
                            style: .continuous
                        )
                        .fill(message.sent_by_me ? CosignTheme.purple :
                            (dark ? CosignTheme.darkSoftSurface : CosignTheme.softSurface))
                    }
                    .textSelection(.enabled)
                    .overlay {
                        if !message.sent_by_me {
                            UnevenRoundedRectangle(
                                cornerRadii: .init(
                                    topLeading: 18,
                                    bottomLeading: 5,
                                    bottomTrailing: 18,
                                    topTrailing: 18
                                ),
                                style: .continuous
                            ).strokeBorder(
                                dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder,
                                lineWidth: 1
                            )
                        }
                    }
            }
            .frame(maxWidth: 420,
                   alignment: message.sent_by_me ? .trailing : .leading)
            if !message.sent_by_me { Spacer(minLength: 28) }
        }
        .accessibilityElement(children: .contain)
    }

    private func pendingMessageBubble(_ attempt: DealMessageAttempt) -> some View {
        let status = DealMessageAttemptPresentationPolicy.deliveryStatus(
            isSending: sending,
            isConfirmed: attemptConfirmed,
            isRejected: attemptRejected
        )
        return HStack {
            Spacer(minLength: 28)
            VStack(alignment: .trailing, spacing: 5) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(status)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(muted)
                        .accessibilityLabel("Message status: \(status)")
                    Text("You")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(muted)
                }
                Text(DealMessageLinkPolicy.attributedText(in: attempt.body))
                    .font(.body)
                    .foregroundStyle(.white)
                    .tint(.white)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 360, alignment: .leading)
                    .padding(.horizontal, 14).padding(.vertical, 11)
                    .background(CosignTheme.purple.opacity(0.82), in: RoundedRectangle(
                        cornerRadius: 18, style: .continuous
                    ))
                    .textSelection(.enabled)
            }
            .frame(maxWidth: 420, alignment: .trailing)
        }
        .accessibilityElement(children: .contain)
    }

    private func messageMetadata(_ message: DealMessage) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            if message.sent_by_me {
                Text(dateLabel(message.sent_at))
                    .font(.caption2)
                    .foregroundStyle(muted)
                    .multilineTextAlignment(.leading)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                Spacer(minLength: 8)
                Text("You")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(muted)
            } else {
                if dynamicTypeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(counterpartyName)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(muted)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(dateLabel(message.sent_at))
                            .font(.caption2)
                            .foregroundStyle(muted)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                } else {
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(counterpartyName)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(muted)
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                            Spacer(minLength: 8)
                            Text(dateLabel(message.sent_at))
                                .font(.caption2)
                                .foregroundStyle(muted)
                                .multilineTextAlignment(.trailing)
                                .lineLimit(2)
                                .fixedSize(horizontal: true, vertical: false)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(counterpartyName)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(muted)
                                .fixedSize(horizontal: false, vertical: true)
                            Text(dateLabel(message.sent_at))
                                .font(.caption2)
                                .foregroundStyle(muted)
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: message.sent_by_me ? .trailing : .leading)
    }

    private func statePanel<Content: View>(
        @ViewBuilder content: () -> Content
    ) -> some View {
        content()
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(15)
            .background {
                let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
                if dark {
                    shape.fill(surface.opacity(0.88))
                } else {
                    shape.fill(CosignTheme.contentGlassWash)
                }
            }
            .overlay {
                RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(
                    CosignTheme.contentBorderStyle(isDark: dark),
                    lineWidth: 1
                )
            }
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 10) {
            if loading {
                Text(ownerIsVerified
                    ? "Messages are loading. You can draft now and send when the thread is ready."
                    : "Checking your account before opening this conversation…")
                    .font(.footnote)
                    .foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.updatesFrequently)
            } else if failed {
                Text(ownerIsVerified
                    ? "Messages couldn’t load. Your draft stays on this device; retry before sending."
                    : "Sign in again to load this conversation.")
                    .font(.footnote)
                    .foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.updatesFrequently)
            }
            if let notice, pending == nil {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: notice == "Message sent." ? "checkmark.circle" : "info.circle")
                        .foregroundStyle(notice == "Message sent." ?
                            (dark ? CosignTheme.darkSuccessInk : CosignTheme.successInk) : accent)
                        .accessibilityHidden(true)
                    Text(notice)
                        .foregroundStyle(muted)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .font(.footnote)
                .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.updatesFrequently)
            }
            if recoveryBlocked && !confirmedWithdrawal {
                statePanel {
                    HStack(alignment: .center, spacing: 10) {
                        Image(systemName: "exclamationmark.arrow.circlepath")
                            .foregroundStyle(dark ? CosignTheme.darkWarningInk : CosignTheme.warningInk)
                            .accessibilityHidden(true)
                        Text("Verify the saved message before sending another.")
                            .font(.footnote)
                            .foregroundStyle(muted)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Button("Reload") { Task { await refresh() } }
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(accent)
                            .frame(minHeight: 44)
                    }
                    .padding(.vertical, 2)
                }
            } else if confirmedWithdrawal || (readOnly && pending == nil) {
                statePanel {
                    HStack(alignment: .center, spacing: 10) {
                        Image(systemName: "lock.circle")
                            .foregroundStyle(muted)
                            .accessibilityHidden(true)
                        Text(stage == .completed
                            ? "Messages are read-only for completed deals."
                            : "Messages are read-only for archived deals.")
                            .font(.footnote)
                            .foregroundStyle(muted)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.vertical, 2)
                }
            } else if pending != nil {
                statePanel {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(alignment: .top, spacing: 9) {
                            Image(systemName: attemptConfirmed ? "checkmark.circle" :
                                attemptRejected ? "exclamationmark.circle" : "arrow.clockwise.circle")
                                .foregroundStyle(attemptConfirmed
                                    ? (dark ? CosignTheme.darkSuccessInk : CosignTheme.successInk)
                                    : attemptRejected
                                        ? (dark ? CosignTheme.darkWarningInk : CosignTheme.warningInk)
                                        : accent)
                                .accessibilityHidden(true)
                            Text(attemptConfirmed
                                 ? (notice ?? "Message sent. Clear its saved confirmation to write another.")
                                 : sending
                        ? "Sending message…"
                        : (notice ?? (attemptRejected
                            ? "This message can’t be retried. Clear its saved retry before writing another."
                            : "Message not confirmed. Retry the same message.")))
                                .font(.footnote)
                                .foregroundStyle(muted)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .accessibilityAddTraits(.updatesFrequently)
                        }
                        if attemptConfirmed || attemptRejected {
                            if attemptConfirmed,
                               DealMessageAttemptPresentationPolicy.shouldShowLocalEcho(
                                pendingMessageID: pending?.messageID,
                                loadedMessageIDs: Set(messages.map(\.message_id))
                               ) {
                                Button("Reload messages") {
                                    Task { await refresh() }
                                }
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(accent)
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .contentShape(Rectangle())
                                .disabled(sending)
                            }
                            Button(attemptConfirmed ? "Clear saved confirmation" : "Clear saved retry") {
                                clearPendingAttempt()
                            }
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(accent)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .contentShape(Rectangle())
                            .disabled(sending)
                        } else {
                            Button {
                                Task { await send(retry: true) }
                            } label: {
                                HStack(spacing: 8) {
                                    if sending {
                                        ProgressView().tint(.white)
                                            .accessibilityHidden(true)
                                    } else {
                                        Image(systemName: "arrow.clockwise")
                                            .font(.system(size: 17, weight: .bold))
                                    }
                                    Text(sending ? "Sending message" : "Retry same message")
                                }
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .background(CosignTheme.purple, in: Capsule())
                            }
                            .disabled(!canSendMessage)
                            .accessibilityLabel(sending ? "Sending message" : "Retry same message")
                            .accessibilityHint("Resends the same saved message using its original ID")
                        }
                    }
                    .padding(.vertical, 2)
                }
            } else {
                HStack(alignment: .bottom, spacing: 9) {
                    TextField("Message", text: Binding(get: { draft }, set: { value in
                        guard canEditDraft else { return }
                        draft = value
                        notice = nil
                        scheduleConversationDraftSave(value)
                    }), axis: .vertical)
                        .lineLimit(1...4)
                        .submitLabel(.send)
                        .onSubmit {
                            Task { await send(retry: false) }
                        }
                        .font(.body)
                        .foregroundStyle(ink)
                        .tint(accent)
                        .padding(.horizontal, 14).padding(.vertical, 11)
                        .background {
                            let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
                            shape.fill(CosignTheme.selectionSurface(isDark: dark))
                                .overlay {
                                    shape.strokeBorder(
                                        dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder,
                                        lineWidth: 1
                                    )
                                }
                        }
                        .frame(minHeight: 48)
                        .disabled(!canEditDraft)
                        .focused($composerFocused)
                        .accessibilityLabel("Message")
                        .accessibilityHint(draftExceedsLimit
                            ? "Message exceeds the 4,000-character limit."
                            : "Up to 4,000 characters.")
                    Button {
                        Task { await send(retry: false) }
                    } label: {
                        Group {
                            if sending {
                                ProgressView().tint(.white)
                                    .accessibilityHidden(true)
                            } else {
                                Image(systemName: "arrow.up")
                                    .font(.system(size: 17, weight: .bold))
                            }
                        }
                        .foregroundStyle(canSubmitNewMessage ? Color.white : muted)
                        .frame(width: 48, height: 48)
                        .background(
                            canSubmitNewMessage
                                ? CosignTheme.purple
                                : (dark ? CosignTheme.darkSoftSurface : CosignTheme.softSurface),
                            in: Circle()
                        )
                        .overlay {
                            Circle().strokeBorder(
                                canSubmitNewMessage ? Color.clear
                                    : (dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder),
                                lineWidth: 1
                            )
                        }
                    }
                    .buttonStyle(.plain)
                    .disabled(!canSubmitNewMessage)
                    .accessibilityLabel(sending ? "Sending message" : "Send message")
                    .accessibilityHint(sendMessageAccessibilityHint)
                }
                if draftExceedsLimit {
                    Text("Message exceeds 4,000 characters.")
                        .font(.caption)
                        .foregroundStyle(dark ? CosignTheme.darkErrorInk : CosignTheme.errorInk)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.updatesFrequently)
                }
            }
        }
        .frame(maxWidth: CosignTheme.workspaceContentMaxWidth)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, CosignTheme.mobileContentInset)
        .padding(.top, 12).padding(.bottom, 12)
        .background {
            surface
                .overlay(alignment: .top) {
                    Rectangle()
                        .fill(dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder)
                        .frame(height: 1)
                        .accessibilityHidden(true)
                }
        }
    }

    @MainActor private func refresh() async {
        guard activeDealID == dealID else { return }
        refreshGeneration += 1
        let request = refreshGeneration
        loading = !hasLoadedConversation
        failed = false
        refreshNotice = nil
        loadingMore = false
        moreFailed = false
        var canPreserveLoadedConversation = false
        var requestOwnerID: UUID?
        do {
            let client = try CosignBackend.client
            guard let actorID = client.auth.currentSession?.user.id else {
                throw DealMessagesError.ownerChanged
            }
            if let noticeScope, noticeScope.ownerID != actorID {
                throw DealConversationNoticeAccessError.unavailable
            }
            requestOwnerID = actorID
            guard DealConversationRoutePolicy.accepts(
                requestedDealID: dealID,
                activeDealID: activeDealID,
                requestGeneration: request,
                activeGeneration: refreshGeneration
            ) else { return }
            let identityChanged = loadedUserID != actorID
            canPreserveLoadedConversation = hasLoadedConversation && !identityChanged
            if identityChanged {
                messageReport = nil
                // Preserve text that may still be inside the debounce window
                // before this refresh rebinds the draft to the new owner.
                persistConversationDraft(draft)
                messages = []
                messageToFollow = nil
                cursor = nil
                stage = nil
                loading = true
                hasLoadedConversation = false
                refreshNotice = nil
                userID = actorID
                loadedUserID = actorID
                pending = nil
                draft = ""
                notice = nil
                recoveryBlocked = false
                attemptConfirmed = false
                attemptRejected = false
                sendGeneration += 1
                sending = false
            }
            if let noticeScope {
                let record = try await revalidateNotice(noticeScope)
                guard !Task.isCancelled, activeDealID == dealID, request == refreshGeneration,
                      client.auth.currentSession?.user.id == actorID else { return }
                if let record {
                    verifiedNotice = noticeScope.target
                    verifiedNoticeCampaignTitle = record.campaign_title
                }
            }
            async let page = DealMessagesService.latestPages(
                dealID: dealID, expectedOwnerID: actorID, overlapping: Set(messages.map(\.id))
            )
            async let currentStage = DealMessagesService.stage(
                dealID: dealID, expectedOwnerID: actorID
            )
            let result = try await page
            // Message access is independently authorized by the RPC. A failed
            // optional stage projection must not hide an otherwise readable thread.
            let resolvedStage = try? await currentStage
            guard DealConversationRoutePolicy.accepts(
                requestedDealID: dealID,
                activeDealID: activeDealID,
                requestGeneration: request,
                activeGeneration: refreshGeneration
            ) else { return }
            guard await authenticatedOwnerMatches(actorID) else {
                await reloadForCurrentOwner()
                return
            }
            guard DealConversationRoutePolicy.accepts(
                requestedDealID: dealID,
                activeDealID: activeDealID,
                requestGeneration: request,
                activeGeneration: refreshGeneration
            ) else { return }
            userID = actorID
            loadedUserID = actorID
            do {
                let saved = try DealMessageAttemptStore.load(
                    userID: actorID, dealID: dealID
                )
                if identityChanged || pending == nil {
                    pending = saved
                    attemptConfirmed = false
                    attemptRejected = false
                }
                recoveryBlocked = false
            } catch {
                recoveryBlocked = true
                if identityChanged { pending = nil }
            }
            let mergedPage = DealMessageHistoryRefresh.merging(
                result, with: DealMessagePage(messages: messages, nextCursor: cursor)
            )
            publishHistory(mergedPage)
            stage = resolvedStage
            if draft.isEmpty, let savedDraft = try? ConversationDraftStore.load(
                userID: actorID, scope: conversationDraftScope
            ) {
                draft = savedDraft
            }
            if let attempt = pending, !sending {
                let confirmation: DealSendConfirmation?
                do {
                    confirmation = try await DealMessagesService.confirmation(
                        for: attempt, expectedOwnerID: actorID, page: result
                    )
                } catch {
                    if isConversationAccessFailure(error) { throw error }
                    confirmation = nil
                }
                guard DealConversationRoutePolicy.accepts(
                    requestedDealID: dealID,
                    activeDealID: activeDealID,
                    requestGeneration: request,
                    activeGeneration: refreshGeneration
                ) else { return }
                guard await authenticatedOwnerMatches(actorID) else {
                    await reloadForCurrentOwner()
                    return
                }
                guard request == refreshGeneration else { return }
                if isCurrentAttempt(attempt, userID: actorID), !sending {
                    switch confirmation {
                    case .committed:
                        finishConfirmedAttempt(attempt, userID: actorID)
                    case .conflicting:
                        attemptConfirmed = false
                        attemptRejected = true
                        notice = "The saved message ID belongs to a different message. Clear it before writing another."
                    case .missing, nil:
                        if !attemptConfirmed && !attemptRejected {
                            notice = "Message not confirmed. Retry the same message."
                        }
                    }
                }
            }
            hasLoadedConversation = true
            accessDenied = false
            loading = false
        } catch {
            guard DealConversationRoutePolicy.accepts(
                requestedDealID: dealID,
                activeDealID: activeDealID,
                requestGeneration: request,
                activeGeneration: refreshGeneration
            ) else { return }
            if let requestOwnerID,
               !(await authenticatedOwnerMatches(requestOwnerID)) {
                await reloadForCurrentOwner()
                return
            }
            guard request == refreshGeneration, activeDealID == dealID else { return }
            if isConversationAccessFailure(error) {
                hideDeniedConversation()
            } else if canPreserveLoadedConversation && hasLoadedConversation {
                refreshNotice = "Couldn’t refresh messages. Showing the last loaded messages."
                failed = false
            } else {
                failed = true
            }
            loading = false
        }
        await flushPendingRealtimeRefresh()
    }

    @MainActor private func revalidateNotice(_ scope: DealConversationNoticeScope) async throws -> DealMessageNoticeRecord? {
        guard scope.target.dealID == dealID, scope.target.workspaceID == contractWorkspaceID,
              (scope.target.role == .creator && deliverablesRole == .creator) ||
              (scope.target.role == .brand && deliverablesRole == .brand) else {
            throw DealConversationNoticeAccessError.unavailable
        }
        do {
            guard let record = try await InAppNotificationsService.dealMessageNoticeRecord(
                target: scope.target, expectedOwnerID: scope.ownerID
            ) else { throw DealConversationNoticeAccessError.unavailable }
            return record
        } catch let error as PostgrestError where
            scope.allowsLegacyFallback && verifiedNotice != scope.target && error.code == "PGRST202" {
            return nil
        }
    }

    @MainActor private func loadMore() async {
        guard activeDealID == dealID, let cursor, !loadingMore,
              let requestedOwnerID = userID,
              loadedUserID == requestedOwnerID else { return }
        let request = refreshGeneration
        let requestedDealID = dealID
        loadingMore = true
        moreFailed = false
        do {
            let page = try await DealMessagesService.list(
                dealID: dealID, expectedOwnerID: requestedOwnerID, before: cursor
            )
            guard DealConversationRoutePolicy.accepts(
                requestedDealID: requestedDealID,
                activeDealID: activeDealID,
                requestGeneration: request,
                activeGeneration: refreshGeneration
            ) else { return }
            guard await authenticatedOwnerMatches(requestedOwnerID) else {
                await reloadForCurrentOwner()
                return
            }
            guard DealConversationRoutePolicy.accepts(
                requestedDealID: requestedDealID,
                activeDealID: activeDealID,
                requestGeneration: request,
                activeGeneration: refreshGeneration
            ) else { return }
            let seen = Set(messages.map(\.message_id))
            messages += page.messages.filter { !seen.contains($0.message_id) }
            self.cursor = page.nextCursor
        } catch {
            guard DealConversationRoutePolicy.accepts(
                requestedDealID: requestedDealID,
                activeDealID: activeDealID,
                requestGeneration: request,
                activeGeneration: refreshGeneration
            ) else { return }
            if !(await authenticatedOwnerMatches(requestedOwnerID)) {
                await reloadForCurrentOwner()
                return
            }
            guard request == refreshGeneration, activeDealID == requestedDealID else { return }
            if isConversationAccessFailure(error) {
                hideDeniedConversation()
                return
            }
            moreFailed = true
        }
        if DealConversationRoutePolicy.accepts(
            requestedDealID: requestedDealID,
            activeDealID: activeDealID,
            requestGeneration: request,
            activeGeneration: refreshGeneration
        ) {
            loadingMore = false
            await flushPendingRealtimeRefresh()
        }
    }

    @MainActor private func send(retry: Bool) async {
        guard activeDealID == dealID, !confirmedWithdrawal, !sending, !recoveryBlocked,
              let userID, userID == loadedUserID else { return }
        guard hasLoadedConversation, !loading, !failed else {
            if !retry, loading,
               !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                notice = "Your draft is saved. Send it once the conversation finishes loading."
            }
            return
        }
        let attempt: DealMessageAttempt
        if retry {
            guard let pending else { return }
            attempt = pending
        } else {
            guard pending == nil, !readOnly else { return }
            let body = draft.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !body.isEmpty,
                  draft.unicodeScalars.count <= DealConversationComposerPolicy.maximumMessageUnicodeScalars else {
                notice = "Message must be 1–4,000 characters."
                return
            }
            attempt = DealMessageAttempt(dealID: dealID, messageID: UUID(), body: body)
        }

        // Reserve synchronously before the first await. Otherwise two submit
        // events can both enter the retry path while `sending` is still false,
        // and an editable composer can change the body while auth is checked.
        sending = true
        guard await authenticatedOwnerMatches(userID) else {
            await reloadForCurrentOwner()
            return
        }
        guard !accessDenied, sending else { return }

        if !retry {
            do {
                try DealMessageAttemptStore.save(attempt, userID: userID)
            } catch {
                notice = "Couldn’t save this message safely. Nothing was sent."
                sending = false
                await flushPendingRealtimeRefresh()
                return
            }
            pending = attempt
            attemptConfirmed = false
            attemptRejected = false
        }
        sendGeneration += 1
        let sendRequest = sendGeneration
        notice = nil
        do {
            if retry {
                do {
                    let confirmation = try await DealMessagesService.confirmation(
                        for: attempt, expectedOwnerID: userID
                    )
                    guard DealConversationRoutePolicy.accepts(
                        requestedDealID: dealID,
                        activeDealID: activeDealID,
                        requestGeneration: sendRequest,
                        activeGeneration: sendGeneration
                    ) else { return }
                    guard await authenticatedOwnerMatches(userID) else {
                        await reloadForCurrentOwner()
                        return
                    }
                    guard DealConversationRoutePolicy.accepts(
                        requestedDealID: dealID,
                        activeDealID: activeDealID,
                        requestGeneration: sendRequest,
                        activeGeneration: sendGeneration
                    ) else { return }
                    guard isCurrentAttempt(attempt, userID: userID) else {
                        sending = false
                        return
                    }
                    switch confirmation {
                    case .committed:
                        finishConfirmedAttempt(attempt, userID: userID)
                        sending = false
                        await refresh()
                        return
                    case .conflicting:
                        attemptConfirmed = false
                        attemptRejected = true
                        notice = "The saved message ID belongs to a different message. Clear it before writing another."
                        sending = false
                        return
                    case .missing:
                        break
                    }
                } catch {
                    guard DealConversationRoutePolicy.accepts(
                        requestedDealID: dealID,
                        activeDealID: activeDealID,
                        requestGeneration: sendRequest,
                        activeGeneration: sendGeneration
                    ) else { return }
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
                    let recoveryStateWasInvalid = error is DealMessagesError
                    guard DealMessageRetryPolicy.mayFallbackToPinnedSend(
                        ownerIsCurrent: true,
                        dealIsCurrent: true,
                        authorizationWasRejected: authorizationWasRejected,
                        recoveryStateWasInvalid: recoveryStateWasInvalid
                    ) else { throw error }

                    // The server accepts the same ID/body as an idempotent retry
                    // and rechecks deal access, so transient history failures do
                    // not need to strand this saved send.
                }
            }
            guard await authenticatedOwnerMatches(userID) else {
                await reloadForCurrentOwner()
                return
            }
            guard isCurrentSendRequest(
                for: attempt, userID: userID, request: sendRequest
            ) else { return }
            _ = try await DealMessagesService.send(
                attempt, expectedOwnerID: userID
            )
            guard await authenticatedOwnerMatches(userID) else {
                await reloadForCurrentOwner()
                return
            }
            guard isCurrentSendRequest(
                for: attempt, userID: userID, request: sendRequest
            ) else { return }
            if let role = deliverablesRole {
                Task {
                    await ProductAnalyticsService.record(
                        .dealMessageSent,
                        at: role == .creator ? .creatorDealMessages : .brandDealMessages,
                        eventID: attempt.messageID,
                        expectedActorID: userID
                    )
                }
            }
            await confirmSend(attempt, userID: userID, request: sendRequest)
        } catch let error as PostgrestError {
            guard DealConversationRoutePolicy.accepts(
                requestedDealID: dealID,
                activeDealID: activeDealID,
                requestGeneration: sendRequest,
                activeGeneration: sendGeneration
            ) else { return }
            guard await authenticatedOwnerMatches(userID) else {
                await reloadForCurrentOwner()
                return
            }
            guard DealConversationRoutePolicy.accepts(
                requestedDealID: dealID,
                activeDealID: activeDealID,
                requestGeneration: sendRequest,
                activeGeneration: sendGeneration
            ) else { return }
            guard isCurrentAttempt(attempt, userID: userID) else {
                sending = false
                return
            }
            if isConversationAccessFailure(error) {
                hideDeniedConversation()
                return
            } else if ["22023", "23505", "55000"]
                .contains(error.code) {
                attemptConfirmed = false
                attemptRejected = true
                let filtered = error.code == "22023" && error.message == "campaign_message_filtered"
                let cleared = clearPendingAttempt(
                    userID: userID,
                    failureMessage: "The message was rejected. Clear its saved retry before writing another.",
                    preserveFilteredDraft: filtered
                )
                if filtered {
                    notice = "This message was blocked by Cosign’s content rules. Edit it before sending again."
                } else {
                    notice = error.code == "55000" ?
                        "This conversation is read-only." :
                        "The message was rejected. Reload before sending again."
                }
                if !cleared {
                    notice = "\(notice ?? "The message was rejected.") The saved retry couldn’t be cleared."
                }
                if error.code == "55000" { stage = .readOnlyArchive }
            } else {
                attemptConfirmed = false
                attemptRejected = false
                notice = "Message not confirmed. Retry the same message."
            }
        } catch {
            guard DealConversationRoutePolicy.accepts(
                requestedDealID: dealID,
                activeDealID: activeDealID,
                requestGeneration: sendRequest,
                activeGeneration: sendGeneration
            ) else { return }
            guard await authenticatedOwnerMatches(userID) else {
                await reloadForCurrentOwner()
                return
            }
            guard DealConversationRoutePolicy.accepts(
                requestedDealID: dealID,
                activeDealID: activeDealID,
                requestGeneration: sendRequest,
                activeGeneration: sendGeneration
            ) else { return }
            guard isCurrentAttempt(attempt, userID: userID) else {
                sending = false
                return
            }
            attemptConfirmed = false
            attemptRejected = false
            notice = "Message not confirmed. Retry the same message."
        }
        guard sendRequest == sendGeneration, activeDealID == dealID else { return }
        sending = false
        await flushPendingRealtimeRefresh()
    }

    @MainActor private func confirmSend(
        _ attempt: DealMessageAttempt, userID: UUID, request: Int
    ) async {
        guard DealConversationRoutePolicy.accepts(
            requestedDealID: dealID,
            activeDealID: activeDealID,
            requestGeneration: request,
            activeGeneration: sendGeneration
        ) else { return }
        guard isCurrentAttempt(attempt, userID: userID) else {
            sending = false
            return
        }
        guard await authenticatedOwnerMatches(userID) else {
            await reloadForCurrentOwner()
            return
        }
        guard isCurrentSendRequest(
            for: attempt, userID: userID, request: request
        ) else { return }
        attemptConfirmed = true
        attemptRejected = false
        notice = "Message sent. Syncing the conversation…"
        do {
            let page = try await DealMessagesService.latestPages(
                dealID: attempt.dealID, expectedOwnerID: userID, overlapping: Set(messages.map(\.id))
            )
            let confirmation = try await DealMessagesService.confirmation(
                for: attempt, expectedOwnerID: userID, page: page
            )
            guard isCurrentSendRequest(
                for: attempt, userID: userID, request: request
            ) else { return }
            guard await authenticatedOwnerMatches(userID) else {
                await reloadForCurrentOwner()
                return
            }
            guard isCurrentSendRequest(
                for: attempt, userID: userID, request: request
            ) else { return }
            // Confirming a send is also a history refresh. Preserve pages the
            // Creator already loaded, and keep their older-page cursor rather
            // than jumping pagination back to the latest first page.
            let mergedPage = DealMessageHistoryRefresh.merging(
                page, with: DealMessagePage(messages: messages, nextCursor: cursor)
            )
            publishHistory(mergedPage)
            if case .committed = confirmation {
                finishConfirmedAttempt(attempt, userID: userID)
            } else {
                notice = "Message sent. Reload messages to confirm it appears."
            }
        } catch {
            guard isCurrentSendRequest(
                for: attempt, userID: userID, request: request
            ) else { return }
            guard await authenticatedOwnerMatches(userID) else {
                await reloadForCurrentOwner()
                return
            }
            guard isCurrentSendRequest(
                for: attempt, userID: userID, request: request
            ) else { return }
            if isConversationAccessFailure(error) {
                hideDeniedConversation()
                return
            }
            notice = "Message sent. Reload messages to confirm it appears."
        }
        sending = false
        await flushPendingRealtimeRefresh()
    }

    @MainActor private func finishConfirmedAttempt(_ attempt: DealMessageAttempt, userID: UUID) {
        guard isCurrentAttempt(attempt, userID: userID) else { return }
        attemptConfirmed = true
        attemptRejected = false
        draftSaveTask?.cancel()
        draftSaveTask = nil
        var confirmation = "Message sent."
        do {
            var savedDraft = try ConversationDraftStore.load(
                userID: userID, scope: conversationDraftScope
            )
            if let existing = savedDraft, attempt.matchesDraft(existing) {
                try ConversationDraftStore.clear(userID: userID, scope: conversationDraftScope)
                savedDraft = nil
            }
            if draft.isEmpty || attempt.matchesDraft(draft) { draft = savedDraft ?? "" }
        } catch {
            if attempt.matchesDraft(draft) { draft = "" }
            confirmation = "Message sent. A saved draft copy could not be cleared."
        }
        if clearPendingAttempt(
            userID: userID,
            failureMessage: "Message sent. Clear its saved confirmation to write another."
        ) {
            notice = confirmation
        }
    }

    @MainActor @discardableResult private func clearPendingAttempt(
        userID: UUID? = nil,
        failureMessage: String = "The saved message couldn’t be cleared. Try again.",
        preserveFilteredDraft: Bool = false
    ) -> Bool {
        guard let attempt = pending,
              let owner = userID ?? self.userID,
              owner == self.userID, owner == loadedUserID,
              attempt.dealID == dealID else { return false }
        do {
            if preserveFilteredDraft {
                let scope = "deal:\(attempt.dealID.uuidString.lowercased())"
                let savedDraft = try ConversationDraftStore.load(userID: owner, scope: scope)
                let draftToEdit = if !draft.isEmpty {
                    draft
                } else if let savedDraft, !savedDraft.isEmpty {
                    savedDraft
                } else {
                    attempt.body
                }
                try ConversationDraftStore.save(draftToEdit, userID: owner, scope: scope)
                draft = draftToEdit
            }
            try DealMessageAttemptStore.clear(attempt, userID: owner)
            pending = nil
            attemptConfirmed = false
            attemptRejected = false
            recoveryBlocked = false
            return true
        } catch {
            pending = attempt
            notice = failureMessage
            return false
        }
    }

    @MainActor private func scheduleConversationDraftSave(_ value: String) {
        guard activeDealID == dealID,
              let userID, userID == loadedUserID else { return }
        if value.isEmpty {
            draftSaveTask?.cancel()
            draftSaveTask = nil
            persistConversationDraft(value)
            return
        }
        let targetDealID = dealID
        let targetUserID = userID
        let scope = "deal:\(targetDealID.uuidString.lowercased())"
        draftSaveTask?.cancel()
        draftSaveTask = Task { @MainActor in
            do {
                try await Task.sleep(nanoseconds: 300_000_000)
            } catch {
                return
            }
            guard !Task.isCancelled,
                  self.draft == value,
                  self.dealID == targetDealID,
                  self.activeDealID == targetDealID,
                  self.userID == targetUserID,
                  self.loadedUserID == targetUserID,
                  self.pending == nil else { return }
            try? ConversationDraftStore.save(
                value, userID: targetUserID, scope: scope
            )
            self.draftSaveTask = nil
        }
    }

    @MainActor private func persistConversationDraft(
        _ value: String, for targetDealID: UUID? = nil
    ) {
        let resolvedDealID = targetDealID ?? dealID
        guard activeDealID == resolvedDealID,
              let userID, userID == loadedUserID else { return }
        // Draft persistence is best effort: a Keychain hiccup must not interrupt
        // typing or block an otherwise valid send.
        try? ConversationDraftStore.save(
            value, userID: userID,
            scope: "deal:\(resolvedDealID.uuidString.lowercased())"
        )
    }

    @MainActor private func isCurrentAttempt(
        _ attempt: DealMessageAttempt, userID: UUID
    ) -> Bool {
        self.userID == userID && loadedUserID == userID && pending == attempt
    }

    @MainActor private func isCurrentSendRequest(
        for attempt: DealMessageAttempt, userID: UUID, request: Int
    ) -> Bool {
        DealConversationRoutePolicy.accepts(
            requestedDealID: attempt.dealID,
            activeDealID: activeDealID,
            requestGeneration: request,
            activeGeneration: sendGeneration
        ) && self.userID == userID && loadedUserID == userID
    }

    private func dateLabel(_ value: String) -> String {
        DealMessagesService.dateLabel(value)
    }
}

private struct BrandPreStartWithdrawalPanel: View {
    private struct Confirmation {
        let snapshot: BrandPreStartWithdrawalState
        let session: EmailRecoverySessionPolicy.Identity
        let savedAttempt: BrandPreStartWithdrawalAttempt?
    }

    let actorID: UUID
    let workspaceID: UUID
    let dealID: UUID
    let stage: CosignDealStage
    let onWithdrawn: () -> Void

    @Environment(\.scenePhase) private var scenePhase
    @State private var observedSession: EmailRecoverySessionPolicy.Identity?
    @State private var snapshot: BrandPreStartWithdrawalState?
    @State private var confirmation: Confirmation?
    @State private var pending: BrandPreStartWithdrawalAttempt?
    @State private var operationID: UUID?
    @State private var message: String?

    static func isRelevant(at stage: CosignDealStage) -> Bool {
        [.acceptedOrOutreach, .contractPending, .signedPreStart, .readOnlyArchive].contains(stage)
    }

    private var activeWithdrawalSession: EmailRecoverySessionPolicy.Identity? {
        guard scenePhase == .active, let observedSession, observedSession.sessionID != nil,
              observedSession.ownerID == actorID, observedSession == EmailAuthService.activeRecoveryIdentity else {
            return nil
        }
        return observedSession
    }

    private var busy: Bool { operationID != nil }

    var body: some View {
        Group {
            if let session = activeWithdrawalSession, snapshot != nil || pending != nil || message != nil {
                VStack(alignment: .leading, spacing: 8) {
                    if let snapshot, snapshot.withdrawn {
                        Label(snapshot.isAgreement
                            ? "Agreement withdrawn before work started"
                            : "Offer withdrawn before work started", systemImage: "archivebox")
                            .font(.subheadline.weight(.semibold))
                            .fixedSize(horizontal: false, vertical: true)
                        if snapshot.contract_state == .signed {
                            SignedDealContractCopyView(
                                dealID: dealID, expectedVersion: snapshot.contract_version, expectedOwnerID: actorID
                            )
                        }
                    } else {
                        if let message {
                            Text(message).font(.footnote)
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityAddTraits(.updatesFrequently)
                        }
                        if let pending, let snapshot, pending.matches(snapshot), stage != .readOnlyArchive {
                            Button("Retry withdrawal") {
                                reviewWithdrawal(snapshot, session: session, savedAttempt: pending)
                            }
                                .disabled(busy)
                                .frame(minHeight: 44)
                        } else if pending == nil, let snapshot, stage != .readOnlyArchive {
                            Button(snapshot.isAgreement ? "Withdraw agreement" : "Withdraw offer", role: .destructive) {
                                reviewWithdrawal(snapshot, session: session, savedAttempt: nil)
                            }
                            .disabled(busy)
                            .frame(minHeight: 44)
                            .accessibilityIdentifier("deal.contract.withdraw-before-start")
                        } else if pending != nil || message != nil {
                            Button("Check withdrawal status") { Task { await reload(session: session) } }
                                .disabled(busy)
                                .frame(minHeight: 44)
                        }
                    }
                    if busy {
                        ProgressView("Checking withdrawal…").font(.footnote)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
                .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 16))
            }
        }
        .confirmationDialog(
            confirmation?.snapshot.isAgreement == true ? "Withdraw this agreement?" : "Withdraw this offer?",
            isPresented: Binding(
                get: { confirmation != nil },
                set: { if !$0 { confirmation = nil } }
            ),
            titleVisibility: .visible,
            presenting: confirmation
        ) { confirmed in
            Button("Confirm withdrawal", role: .destructive) {
                guard activeWithdrawalSession == confirmed.session, !busy, pending == confirmed.savedAttempt,
                      snapshot == confirmed.snapshot, stage != .readOnlyArchive,
                      let stateToken = confirmed.snapshot.state_token else { return }
                let attempt = confirmed.savedAttempt ?? BrandPreStartWithdrawalAttempt(
                    actorID: actorID, workspaceID: workspaceID, dealID: dealID,
                    version: confirmed.snapshot.contract_version, stateToken: stateToken, requestID: UUID()
                )
                Task { await withdraw(attempt, session: confirmed.session) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { confirmed in
            Text("Version \(confirmed.snapshot.contract_version) will be withdrawn. Cosign will notify the Creator in the app and archive the conversation.")
        }
        .task { await watchWithdrawalSession() }
        .task(id: activeWithdrawalSession) {
            guard let session = activeWithdrawalSession else { return }
            await reload(session: session)
        }
        .onChange(of: stage) { _, _ in
            confirmation = nil
            guard let session = activeWithdrawalSession, !busy else { return }
            Task { await reload(session: session) }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { resetWithdrawalState() }
        }
        .onDisappear { resetWithdrawalState() }
    }

    private func reviewWithdrawal(
        _ reviewed: BrandPreStartWithdrawalState, session: EmailRecoverySessionPolicy.Identity,
        savedAttempt: BrandPreStartWithdrawalAttempt?
    ) {
        guard activeWithdrawalSession == session, !busy, snapshot == reviewed, pending == savedAttempt else { return }
        confirmation = Confirmation(snapshot: reviewed, session: session, savedAttempt: savedAttempt)
    }

    @MainActor private func watchWithdrawalSession() async {
        guard let client = try? CosignBackend.client else { return }
        for await _ in client.auth.authStateChanges {
            guard !Task.isCancelled else { return }
            let active = EmailAuthService.activeRecoveryIdentity
            guard active != observedSession else { continue }
            resetWithdrawalState()
            observedSession = active
        }
    }

    private func resetWithdrawalState() {
        operationID = nil
        confirmation = nil
        snapshot = nil
        pending = nil
        message = nil
    }

    private func isCurrentOperation(_ operation: UUID, session: EmailRecoverySessionPolicy.Identity) -> Bool {
        !Task.isCancelled && operationID == operation && activeWithdrawalSession == session
    }

    @MainActor private func readStatus(
        session: EmailRecoverySessionPolicy.Identity
    ) async throws -> BrandPreStartWithdrawalState? {
        try await DealContractLifecycleService.preStartWithdrawalStatus(
            workspaceID: workspaceID, dealID: dealID, expectedActorUserID: actorID, expectedSession: session
        )
    }

    @MainActor private func reload(session: EmailRecoverySessionPolicy.Identity) async {
        guard activeWithdrawalSession == session, !busy, !Task.isCancelled else { return }
        let operation = UUID()
        operationID = operation
        defer { if operationID == operation { operationID = nil } }
        do {
            pending = try BrandPreStartWithdrawalAttemptStore.load(
                actorID: actorID, workspaceID: workspaceID, dealID: dealID
            )
            let current = try await readStatus(session: session)
            guard isCurrentOperation(operation, session: session) else { return }
            snapshot = current
            message = nil
            if let current, current.withdrawn {
                recordWithdrawal(current)
            } else if let pending {
                if let current, !pending.matches(current) {
                    try clearChangedWithdrawal(pending)
                } else if current == nil {
                    message = "Withdrawal status isn’t available for this deal."
                }
            }
        } catch {
            guard isCurrentOperation(operation, session: session) else { return }
            snapshot = nil
            if (error as? PostgrestError)?.code == "PGRST202" && pending == nil {
                message = nil
            } else {
                message = "Couldn’t check withdrawal status. Try again."
            }
        }
    }

    @MainActor private func withdraw(
        _ attempt: BrandPreStartWithdrawalAttempt, session: EmailRecoverySessionPolicy.Identity
    ) async {
        guard activeWithdrawalSession == session, !busy, !Task.isCancelled,
              stage != .readOnlyArchive, attempt.actorID == actorID, attempt.workspaceID == workspaceID,
              attempt.dealID == dealID, pending == nil || pending == attempt else { return }
        let operation = UUID()
        operationID = operation
        message = nil
        defer { if operationID == operation { operationID = nil } }
        do {
            let current = try await readStatus(session: session)
            guard isCurrentOperation(operation, session: session) else { return }
            snapshot = current
            if let current, current.withdrawn {
                recordWithdrawal(current)
                return
            }
            guard let current else {
                message = "Withdrawal is unavailable for this deal."
                return
            }
            guard attempt.matches(current) else {
                if let pending {
                    try clearChangedWithdrawal(pending)
                } else {
                    message = "This deal changed. Check its current status before withdrawing."
                }
                return
            }
            do {
                try BrandPreStartWithdrawalAttemptStore.save(attempt)
            } catch {
                message = "Couldn’t save this request for a safe retry. Check withdrawal status."
                return
            }
            pending = attempt
            try await DealContractLifecycleService.withdrawBeforeStart(attempt, expectedSession: session)
            guard isCurrentOperation(operation, session: session) else { return }
            recordWithdrawal(BrandPreStartWithdrawalState(
                deal_id: dealID, contract_version: current.contract_version, contract_state: current.contract_state,
                state_token: nil, withdrawn: true
            ))
        } catch {
            guard isCurrentOperation(operation, session: session) else { return }
            snapshot = nil
            message = pending == nil
                ? "Couldn’t check withdrawal status. Try again."
                : "Couldn’t confirm the withdrawal. Retry to check the same request."
        }
    }

    private func clearChangedWithdrawal(_ attempt: BrandPreStartWithdrawalAttempt) throws {
        try BrandPreStartWithdrawalAttemptStore.clear(attempt)
        pending = nil
        message = "This deal changed. Check its current status before withdrawing."
    }

    @MainActor private func recordWithdrawal(_ confirmed: BrandPreStartWithdrawalState) {
        snapshot = confirmed
        if let pending {
            // The server confirmed the archive. A later read can clean up a local Keychain failure.
            try? BrandPreStartWithdrawalAttemptStore.clear(pending)
            self.pending = nil
        }
        onWithdrawn()
    }
}
