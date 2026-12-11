import SwiftUI
import Supabase

private struct CreatorFriendConversationRow: Identifiable {
    let message: CreatorFriendMessage
    let startsDay: Bool
    let deliveryState: CreatorFriendMessageDeliveryState?

    var id: UUID { message.message_id }
}

private enum CreatorFriendMessageDeliveryState: Equatable {
    case sending
    case unconfirmed
    case rejected
    case sent

    var title: String {
        switch self {
        case .sending: return "Sending"
        case .unconfirmed: return "Not confirmed · Retry"
        case .rejected: return "Not sent · Edit"
        case .sent: return "Sent · syncing"
        }
    }

    var accessibilityDescription: String {
        switch self {
        case .sending: return "Sending"
        case .unconfirmed: return "Not confirmed. Retry this same message."
        case .rejected: return "Not sent. Edit this message before sending again."
        case .sent: return "Sent. Conversation history is syncing."
        }
    }
}

enum CreatorFriendConversationRequestContext {
    static func accepts(
        requestID: UUID,
        activeRequestID: UUID,
        ownerID: UUID,
        currentOwnerID: UUID?
    ) -> Bool {
        requestID == activeRequestID && ownerID == currentOwnerID
    }
}

enum CreatorFriendConversationAuthChangePolicy {
    static func shouldClearPrivateState(
        isInitialSession: Bool,
        loadedOwnerID: UUID?,
        nextOwnerID: UUID?
    ) -> Bool {
        !isInitialSession && loadedOwnerID != nextOwnerID
    }
}

enum CreatorFriendConversationRealtimePolicy {
    static let fallbackRefreshIntervalNanoseconds: UInt64 = 15_000_000_000
    static let reconnectGraceNanoseconds: UInt64 = 5_000_000_000
    static let reconnectBackoffNanoseconds: UInt64 = 2_000_000_000

    static func shouldListen(isSceneActive: Bool, isCancelled: Bool) -> Bool {
        isSceneActive && !isCancelled
    }

    static func canApplyInvalidation(
        isSceneActive: Bool,
        isCancelled: Bool,
        isLoading: Bool,
        isRefreshing: Bool,
        isLoadingMore: Bool,
        isSending: Bool
    ) -> Bool {
        shouldListen(isSceneActive: isSceneActive, isCancelled: isCancelled) &&
            !isLoading && !isRefreshing && !isLoadingMore && !isSending
    }

    static func shouldQueueInvalidation(
        isSceneActive: Bool,
        isCancelled: Bool,
        hasConversation: Bool
    ) -> Bool {
        shouldListen(isSceneActive: isSceneActive, isCancelled: isCancelled) && hasConversation
    }

    static func shouldRecoverUnsubscribedChannel(
        hasSubscribed: Bool,
        isStillUnsubscribed: Bool,
        isSceneActive: Bool,
        isCancelled: Bool
    ) -> Bool {
        hasSubscribed && isStillUnsubscribed &&
            shouldListen(isSceneActive: isSceneActive, isCancelled: isCancelled)
    }

    static func shouldReconnect(
        isSceneActive: Bool,
        isCancelled: Bool,
        authenticatedOwnerID: UUID?,
        expectedOwnerID: UUID?,
        displayedOwnerID: UUID?
    ) -> Bool {
        shouldListen(isSceneActive: isSceneActive, isCancelled: isCancelled) &&
            expectedOwnerID != nil && authenticatedOwnerID == expectedOwnerID &&
            displayedOwnerID == expectedOwnerID
    }
}

enum CreatorFriendConversationAccessibility {
    static func olderMessagesLabel(isLoading: Bool, failed: Bool) -> String {
        if isLoading { return "Loading older messages" }
        if failed { return "Retry loading older messages" }
        return "Load older messages"
    }

    static func olderMessagesHint(isLoading: Bool, failed: Bool) -> String {
        if isLoading { return "Earlier messages are loading." }
        if failed { return "Retries loading earlier messages." }
        return "Loads earlier messages."
    }

    static func sendLabel(isSending: Bool, hasSavedAttempt: Bool) -> String {
        if isSending { return "Sending message" }
        return hasSavedAttempt ? "Retry same message" : "Send message"
    }

    static func sendHint(isSending: Bool, hasSavedAttempt: Bool) -> String {
        if isSending { return "Your message is being sent." }
        return hasSavedAttempt ? "Checks the same saved message." : "Sends this private message."
    }
}

enum CreatorFriendConversationComposerPolicy {
    static func canEditDraft(
        ownerIsVerified: Bool,
        hasPendingAttempt: Bool,
        isSending: Bool,
        recoveryBlocked: Bool,
        safetyActionPending: Bool,
        safetyRecoveryBlocked: Bool
    ) -> Bool {
        ownerIsVerified && !hasPendingAttempt && !isSending && !recoveryBlocked &&
            !safetyActionPending && !safetyRecoveryBlocked
    }

    static func canSend(
        ownerIsVerified: Bool,
        threadIsLoaded: Bool,
        isSending: Bool,
        recoveryBlocked: Bool,
        safetyActionPending: Bool,
        safetyRecoveryBlocked: Bool
    ) -> Bool {
        // A previously authorized thread remains a valid send target while its
        // history refreshes or retries. The first load still blocks sending
        // because no authorized thread exists yet.
        ownerIsVerified && threadIsLoaded && !isSending &&
            !recoveryBlocked && !safetyActionPending && !safetyRecoveryBlocked
    }
}

enum CreatorFriendConversationRetryPolicy {
    static func mayFallbackToPinnedSend(
        ownerIsCurrent: Bool,
        conversationIsCurrent: Bool,
        authorizationWasRejected: Bool,
        recoveryStateWasInvalid: Bool
    ) -> Bool {
        ownerIsCurrent && conversationIsCurrent &&
            !authorizationWasRejected && !recoveryStateWasInvalid
    }
}

struct CreatorFriendConversationView: View {
    let profileID: UUID

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dismiss) private var dismiss
    @FocusState private var composerFocused: Bool
    @State private var thread: CreatorFriendThread?
    @State private var messages: [CreatorFriendMessage] = []
    @State private var cursor: CreatorFriendMessageCursor?
    @State private var loading = true
    @State private var failed = false
    @State private var conversationAccessUnavailable = false
    @State private var loadError = "Messages couldn’t load."
    @State private var loadingMore = false
    @State private var olderMessagesFailed = false
    @State private var sending = false
    @State private var draft = ""
    @State private var draftSaveTask: Task<Void, Never>?
    @State private var draftRestoredThreadID: UUID?
    @State private var draftScopeProfileID: UUID?
    @State private var pending: CreatorFriendMessageAttempt?
    @State private var pendingPreviewSentAt: String?
    @State private var pendingSendConfirmed = false
    @State private var pendingSendRejected = false
    @State private var notice: String?
    @State private var userID: UUID?
    @State private var recoveryBlocked = false
    @State private var confirmBlock = false
    @State private var showReport = false
    @State private var messageReport: ContentSafetyReportTarget?
    @State private var changingSafety = false
    @State private var safetyActionRequestID = UUID()
    @State private var pendingSafetyAction: CreatorFriendActionAttempt?
    @State private var safetyRecoveryBlocked = false
    @State private var isForeground = true
    @State private var refreshingMessages = false
    @State private var queuedLatestRefresh = false
    @State private var historyRequestID = UUID()

    private var realtimeTaskKey: String {
        "\(profileID.uuidString)-\(userID?.uuidString ?? "unknown")-\(scenePhase == .active ? "active" : "inactive")"
    }

    private var dark: Bool { colorScheme == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var linkAccent: Color { CosignTheme.selectionAccent(isDark: dark) }
    private var surface: Color { dark ? CosignTheme.darkSurface : CosignTheme.softSurface }
    private var outboundForeground: Color { dark ? CosignTheme.darkCanvas : .white }
    private var canEditDraft: Bool {
        CreatorFriendConversationComposerPolicy.canEditDraft(
            ownerIsVerified: userID != nil,
            hasPendingAttempt: pending != nil,
            isSending: sending,
            recoveryBlocked: recoveryBlocked,
            safetyActionPending: pendingSafetyAction != nil,
            safetyRecoveryBlocked: safetyRecoveryBlocked
        ) && !conversationAccessUnavailable
    }
    private var canSendDraft: Bool {
        CreatorFriendConversationComposerPolicy.canSend(
            ownerIsVerified: userID != nil,
            threadIsLoaded: thread != nil,
            isSending: sending,
            recoveryBlocked: recoveryBlocked,
            safetyActionPending: pendingSafetyAction != nil,
            safetyRecoveryBlocked: safetyRecoveryBlocked
        )
    }
    private var loadedHistory: CreatorFriendMessagePage {
        CreatorFriendMessagePage(messages: messages, nextCursor: cursor)
    }

    private var orderedMessages: [CreatorFriendConversationRow] {
        var visibleMessages = messages
        if let pending, let thread,
           pending.belongs(to: profileID, threadID: thread.thread_id),
           !messages.contains(where: { $0.message_id == pending.messageID }) {
            visibleMessages.append(CreatorFriendMessage(
                message_id: pending.messageID,
                body: pending.body,
                sent_at: pendingPreviewSentAt ?? Self.timestamp(Date()),
                sent_by_me: true
            ))
        }
        let chronological = Array(mergedMessages([], with: visibleMessages).reversed())
        var priorDay: Date?

        return chronological.map { message in
            let sentAt = parsedDate(message.sent_at)
            let startsDay: Bool
            if let sentAt {
                startsDay = priorDay.map { !Calendar.current.isDate(sentAt, inSameDayAs: $0) } ?? true
                priorDay = sentAt
            } else {
                startsDay = false
            }
            let deliveryState: CreatorFriendMessageDeliveryState?
            if let attempt = pending,
               attempt.messageID == message.message_id,
               attempt.body == message.body, message.sent_by_me {
                if sending {
                    deliveryState = .sending
                } else if pendingSendRejected {
                    deliveryState = .rejected
                } else {
                    let serverHasAttempt = messages.contains { $0.message_id == attempt.messageID }
                    deliveryState = pendingSendConfirmed || serverHasAttempt ? .sent : .unconfirmed
                }
            } else {
                deliveryState = nil
            }
            return CreatorFriendConversationRow(
                message: message, startsDay: startsDay, deliveryState: deliveryState
            )
        }
    }

    var body: some View {
        if CosignBackend.isProduction && !CosignBackend.creatorCommunityEnabled(.friends) {
            ContentUnavailableView("Conversation unavailable", systemImage: "bubble.left")
        } else {
            conversationContent
        }
    }

    private var conversationContent: some View {
        ZStack {
            (dark ? CosignTheme.darkCanvas : CosignTheme.canvas).ignoresSafeArea()
            RadialGradient(
                colors: [linkAccent.opacity(dark ? 0.13 : 0.12), .clear],
                center: .topTrailing, startRadius: 8, endRadius: 420
            ).ignoresSafeArea()
            VStack(spacing: 0) {
                if let thread { conversationHeader(thread) }
                ScrollViewReader { scrollProxy in
                    ScrollView {
                        LazyVStack(spacing: 14) {
                            if loading {
                                loadingState
                            } else if failed {
                                loadFailure
                            } else {
                                if cursor != nil {
                                    Button {
                                        Task { await loadMore() }
                                    } label: {
                                        Text(loadingMore ? "Loading…" : olderMessagesFailed ? "Retry older messages" : "Load older messages")
                                    }
                                    .disabled(loadingMore || refreshingMessages || sending)
                                    .font(.footnote.weight(.semibold))
                                    .foregroundStyle(linkAccent).frame(minHeight: 44)
                                    .accessibilityIdentifier("creator.friend-messages.load-older")
                                    .accessibilityLabel(CreatorFriendConversationAccessibility.olderMessagesLabel(
                                        isLoading: loadingMore, failed: olderMessagesFailed
                                    ))
                                    .accessibilityHint(CreatorFriendConversationAccessibility.olderMessagesHint(
                                        isLoading: loadingMore, failed: olderMessagesFailed
                                    ))
                                }
                                if orderedMessages.isEmpty {
                                    emptyConversation
                                }
                                ForEach(orderedMessages) { row in
                                    if row.startsDay {
                                        dayMarker(for: row.message.sent_at)
                                    }
                                    messageWithActions(row)
                                        .id(row.message.message_id)
                                }
                            }
                        }
                        .frame(maxWidth: CosignTheme.workspaceContentMaxWidth).frame(maxWidth: .infinity)
                        .padding(.horizontal, CosignTheme.mobileContentInset).padding(.vertical, 20)
                    }
                    .defaultScrollAnchor(.bottom)
                    .scrollIndicators(.hidden)
                    .scrollDismissesKeyboard(.interactively)
                    .onChange(of: pending?.messageID) { _, _ in
                        scrollToPendingMessage(using: scrollProxy)
                    }
                    .onChange(of: thread?.thread_id) { _, _ in
                        // A retry restored from device storage may be prepared
                        // before the authenticated thread is available.
                        scrollToPendingMessage(using: scrollProxy)
                    }
                }
                composer
            }
        }
        .navigationTitle("Messages")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .onAppear {
            guard let analyticsOwnerID = ProductAnalyticsService.currentAuthenticatedActorID else { return }
            Task { await ProductAnalyticsService.recordPageView(.creatorFriendMessages, expectedActorID: analyticsOwnerID) }
        }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { composerFocused = false }
            }
            if let thread {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button {
                            showReport = true
                        } label: {
                            Label("Report Creator", systemImage: "flag")
                        }
                        Button(role: .destructive) {
                            confirmBlock = true
                        } label: {
                            Label("Block Creator", systemImage: "hand.raised")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(linkAccent)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .disabled(loading || changingSafety)
                    .accessibilityLabel("Conversation options")
                    .accessibilityHint("Report or block \(thread.display_name)")
                }
            }
        }
        .task(id: profileID) {
            resetConversationState()
            isForeground = scenePhase == .active
            await refresh()
            while !Task.isCancelled {
                do {
                    try await Task.sleep(
                        nanoseconds: CreatorFriendConversationRealtimePolicy.fallbackRefreshIntervalNanoseconds
                    )
                }
                catch { return }
                if isForeground, let ownerID = userID {
                    if loading || refreshingMessages || loadingMore || sending {
                        await revalidateConversationAccess(ownerID: ownerID)
                    } else {
                        await refreshLatest()
                    }
                }
            }
        }
        .task(id: realtimeTaskKey) { await watchForMessageInvalidations() }
        .task { await watchAuthChanges() }
        .onChange(of: scenePhase) { _, phase in
            isForeground = phase == .active
            if phase == .active {
                Task { await refresh() }
            } else {
                hidePrivateConversationWhileInactive()
            }
        }
        .onChange(of: draft) { _, _ in scheduleDraftSave() }
        .refreshable { await refresh() }
        .confirmationDialog(
            "Block \(thread?.display_name ?? "this Creator")?",
            isPresented: $confirmBlock,
            titleVisibility: .visible
        ) {
            Button("Block Creator", role: .destructive) {
                Task { await blockCreator() }
            }
        } message: {
            Text("This removes the friend connection and closes this conversation.")
        }
        .sheet(isPresented: $showReport) {
            CreatorFriendConversationReportSheet(profileID: profileID, expectedOwnerID: userID)
                .presentationDetents([.medium, .large])
        }
        .sheet(item: $messageReport) { target in
            ContentSafetyReportSheet(target: target)
                .presentationDetents([.medium, .large])
        }
        .onDisappear { flushDraft() }
    }

    @MainActor private func resetConversationState() {
        flushDraft()
        historyRequestID = UUID()
        thread = nil
        messages = []
        cursor = nil
        loading = true
        failed = false
        conversationAccessUnavailable = false
        loadError = "Messages couldn’t load."
        loadingMore = false
        refreshingMessages = false
        olderMessagesFailed = false
        sending = false
        draft = ""
        draftRestoredThreadID = nil
        draftScopeProfileID = nil
        pending = nil
        pendingPreviewSentAt = nil
        pendingSendConfirmed = false
        pendingSendRejected = false
        notice = nil
        userID = nil
        recoveryBlocked = false
        confirmBlock = false
        showReport = false
        messageReport = nil
        changingSafety = false
        safetyActionRequestID = UUID()
        pendingSafetyAction = nil
        safetyRecoveryBlocked = false
        queuedLatestRefresh = false
    }

    @MainActor private func clearConversationForAccountSwitch() {
        flushDraft()
        // Fence every in-flight load, send, and history page before any new
        // owner can render this conversation.
        historyRequestID = UUID()
        thread = nil
        messages = []
        cursor = nil
        loading = true
        failed = false
        conversationAccessUnavailable = false
        loadError = "Messages couldn’t load."
        loadingMore = false
        refreshingMessages = false
        olderMessagesFailed = false
        sending = false
        draft = ""
        draftRestoredThreadID = nil
        draftScopeProfileID = nil
        pending = nil
        pendingPreviewSentAt = nil
        pendingSendConfirmed = false
        pendingSendRejected = false
        notice = nil
        recoveryBlocked = false
        confirmBlock = false
        showReport = false
        messageReport = nil
        changingSafety = false
        safetyActionRequestID = UUID()
        pendingSafetyAction = nil
        safetyRecoveryBlocked = false
        queuedLatestRefresh = false
        userID = nil
    }

    @MainActor private func hidePrivateConversationWhileInactive() {
        // Preserve the device-side draft/retry, then clear private identity and
        // transcript state before iOS can capture the app-switcher snapshot.
        flushDraft()
        historyRequestID = UUID()
        thread = nil
        messages = []
        cursor = nil
        loading = userID != nil
        failed = false
        conversationAccessUnavailable = false
        loadError = "Messages couldn’t load."
        loadingMore = false
        olderMessagesFailed = false
        sending = false
        refreshingMessages = false
        draft = ""
        draftRestoredThreadID = nil
        draftScopeProfileID = nil
        pending = nil
        pendingPreviewSentAt = nil
        pendingSendConfirmed = false
        pendingSendRejected = false
        notice = nil
        recoveryBlocked = false
        confirmBlock = false
        showReport = false
        messageReport = nil
        changingSafety = false
        safetyActionRequestID = UUID()
        pendingSafetyAction = nil
        safetyRecoveryBlocked = false
        queuedLatestRefresh = false
        composerFocused = false
    }

    @MainActor private func watchAuthChanges() async {
        guard let client = try? CosignBackend.client else { return }
        for await (event, session) in client.auth.authStateChanges {
            guard !Task.isCancelled else { return }
            let nextOwnerID = session?.user.id
            let isInitialSession = event == .initialSession

            if isInitialSession {
                // The route's first load already resolves the session. Keep
                // this observer in sync without restarting that request.
                if userID == nil { userID = nextOwnerID }
                continue
            }

            guard CreatorFriendConversationAuthChangePolicy.shouldClearPrivateState(
                isInitialSession: false,
                loadedOwnerID: userID,
                nextOwnerID: nextOwnerID
            ) else { continue }

            clearConversationForAccountSwitch()
            if nextOwnerID != nil {
                loading = true
                failed = false
                await refresh()
            } else {
                loading = false
                failed = true
                loadError = "Sign in again to view messages."
            }
        }
    }

    @MainActor private func isCurrentAccountRequest(
        _ requestID: UUID, ownerID: UUID
    ) async -> Bool {
        guard requestID == historyRequestID,
              let currentOwnerID = try? CosignBackend.client.auth.currentSession?.user.id else {
            return false
        }
        return requestID == historyRequestID && CreatorFriendConversationRequestContext.accepts(
            requestID: requestID,
            activeRequestID: historyRequestID,
            ownerID: ownerID,
            currentOwnerID: currentOwnerID
        )
    }

    @MainActor private func discardStaleAccountRequest(_ requestID: UUID) {
        guard requestID == historyRequestID else { return }
        draftSaveTask?.cancel()
        draftSaveTask = nil
        historyRequestID = UUID()
        thread = nil
        messages = []
        cursor = nil
        userID = nil
        pending = nil
        pendingPreviewSentAt = nil
        pendingSendConfirmed = false
        pendingSendRejected = false
        draft = ""
        draftRestoredThreadID = nil
        draftScopeProfileID = nil
        notice = nil
        loading = false
        failed = true
        loadError = "Your session changed. Reload messages."
        loadingMore = false
        refreshingMessages = false
        olderMessagesFailed = false
        sending = false
        recoveryBlocked = false
        pendingSafetyAction = nil
        safetyRecoveryBlocked = false
        confirmBlock = false
        showReport = false
        messageReport = nil
        changingSafety = false
        safetyActionRequestID = UUID()
        queuedLatestRefresh = false
    }

    @MainActor private func concealConversationIfAccessWasRevoked(_ error: Error) -> Bool {
        guard let postgrestError = error as? PostgrestError,
              CreatorFriendConversationAccessPolicy.shouldClearPrivateHistory(
                errorCode: postgrestError.code,
                errorMessage: postgrestError.message
              ) else {
            return false
        }
        concealConversation()
        return true
    }

    @MainActor private func concealConversation() {
        historyRequestID = UUID()
        thread = nil
        messages = []
        cursor = nil
        queuedLatestRefresh = false
        loading = false
        loadingMore = false
        refreshingMessages = false
        sending = false
        olderMessagesFailed = false
        failed = true
        conversationAccessUnavailable = true
        loadError = "Conversation unavailable."
        notice = nil
        messageReport = nil
        composerFocused = false
    }

    private func conversationHeader(_ thread: CreatorFriendThread) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                friendProfileLink(thread)
                Spacer(minLength: 4)
                privacyMark
            }
            VStack(alignment: .leading, spacing: 10) {
                friendProfileLink(thread)
                privacyMark
            }
        }
        .frame(maxWidth: CosignTheme.workspaceContentMaxWidth).frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, CosignTheme.mobileContentInset).padding(.vertical, 9)
        .background {
            glassSurface(Rectangle(), tint: linkAccent.opacity(dark ? 0.1 : 0.055), fillOpacity: 0.72)
        }
        .overlay(alignment: .bottom) {
            Rectangle().fill(dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder).frame(height: 1)
        }
    }

    private func friendProfileLink(_ thread: CreatorFriendThread) -> some View {
        NavigationLink {
            CreatorFriendProfileView(profileID: thread.profile_id)
        } label: {
            HStack(spacing: 8) {
                friendIdentity(thread)
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(muted.opacity(0.82))
                    .accessibilityHidden(true)
            }
            .frame(minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("creator.friend-messages.profile-link")
        .accessibilityLabel("View \(thread.display_name)’s profile")
        .accessibilityHint("Opens this Creator’s profile and friendship settings.")
    }

    private func friendIdentity(_ thread: CreatorFriendThread) -> some View {
        HStack(spacing: 10) {
            CreatorFriendAvatar(
                name: thread.display_name, profileID: thread.profile_id,
                avatarPath: thread.avatar_path, size: 42
            )
            VStack(alignment: .leading, spacing: 3) {
                Text(thread.display_name).font(.headline).foregroundStyle(ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                ViewThatFits(in: .horizontal) {
                    Text("@\(thread.handle)")
                        .font(.caption).foregroundStyle(muted)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                    Text("@\(thread.handle)")
                        .font(.caption).foregroundStyle(muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var privacyMark: some View {
        HStack(spacing: 6) {
            Image(systemName: "lock.fill")
                .font(.system(size: 10, weight: .semibold))
                .accessibilityHidden(true)
            Text("Friends only").font(.caption.weight(.semibold))
        }
        .foregroundStyle(muted)
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background {
            Capsule().fill(dark ? surface.opacity(0.72) : CosignTheme.softSurface)
                .overlay {
                    Capsule().strokeBorder(
                        dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder,
                        lineWidth: 0.8
                    )
                }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Private conversation for accepted friends")
    }

    private var emptyConversation: some View {
        VStack(spacing: 0) {
            Text("No messages yet")
                .font(.headline.weight(.semibold)).foregroundStyle(ink)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
        }
        .frame(maxWidth: 300, minHeight: 96)
        .padding(.vertical, 16)
        .frame(maxWidth: .infinity)
    }

    private var loadingState: some View {
        VStack(spacing: 10) {
            ProgressView().tint(linkAccent).accessibilityHidden(true)
            Text("Loading messages")
                .font(.subheadline).foregroundStyle(muted)
                .accessibilityAddTraits(.updatesFrequently)
        }
        .frame(maxWidth: .infinity, minHeight: 190)
    }

    private var loadFailure: some View {
        VStack(spacing: 12) {
            Image(systemName: "arrow.clockwise.circle")
                .font(.system(size: 26, weight: .regular))
                .foregroundStyle(linkAccent)
                .frame(width: 54, height: 54)
                .background(linkAccent.opacity(dark ? 0.14 : 0.09), in: Circle())
                .accessibilityHidden(true)
            Text(pendingSafetyAction == nil ? loadError : "Block awaiting confirmation")
                .font(.headline.weight(.semibold)).foregroundStyle(ink)
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
            if pendingSafetyAction != nil {
                Button("Retry block") { Task { await blockCreator() } }
                    .buttonStyle(.borderedProminent).tint(linkAccent)
                    .frame(minHeight: 44)
            } else {
                Button {
                    Task { await refresh() }
                } label: {
                    Label("Reload messages", systemImage: "arrow.clockwise")
                        .frame(minWidth: 96, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                .tint(linkAccent)
                .accessibilityHint("Loads the latest messages")
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 18)
        .frame(maxWidth: 320)
        .background {
            glassSurface(
                RoundedRectangle(cornerRadius: 24, style: .continuous),
                tint: linkAccent.opacity(dark ? 0.12 : 0.07), fillOpacity: 0.72
            )
        }
        .frame(maxWidth: .infinity, minHeight: 230)
    }

    private func dayMarker(for timestamp: String) -> some View {
        Text(dayLabel(timestamp))
            .font(.caption2.weight(.semibold))
            .foregroundStyle(muted)
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(Capsule().fill(dark ? surface.opacity(0.84) : CosignTheme.softSurface))
            .frame(maxWidth: .infinity)
            .padding(.top, 4)
            .accessibilityAddTraits(.isHeader)
    }

    private func status(_ text: String) -> some View {
        Text(text).font(.subheadline).foregroundStyle(muted)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity, minHeight: 125)
    }

    private func messageWithActions(_ row: CreatorFriendConversationRow) -> some View {
        messageBubble(row).modifier(MessageSafetyReportAction(
            available: !row.message.sent_by_me && isForeground && !conversationAccessUnavailable
                && thread != nil && userID != nil,
            open: { openMessageReport(row.message) }
        ))
    }

    @MainActor
    private func openMessageReport(_ message: CreatorFriendMessage) {
        guard !message.sent_by_me, isForeground, !conversationAccessUnavailable,
              let thread, let userID,
              (try? CreatorFriendsService.currentOwnerID()) == userID,
              messages.contains(where: { $0.message_id == message.message_id && !$0.sent_by_me }) else { return }
        composerFocused = false
        messageReport = ContentSafetyReportTarget(
            kind: .friendMessage, ownerID: userID, contextID: thread.thread_id, messageID: message.message_id
        )
    }

    private func messageBubble(_ row: CreatorFriendConversationRow) -> some View {
        let message = row.message
        let cornerRadius: CGFloat = 18
        let bubbleShape = UnevenRoundedRectangle(
            cornerRadii: .init(
                topLeading: cornerRadius,
                bottomLeading: message.sent_by_me ? cornerRadius : 6,
                bottomTrailing: message.sent_by_me ? 6 : cornerRadius,
                topTrailing: cornerRadius
            ),
            style: .continuous
        )

        return HStack {
            if message.sent_by_me { Spacer(minLength: 52) }
            VStack(alignment: message.sent_by_me ? .trailing : .leading, spacing: 4) {
                Text(message.body)
                    .font(.body)
                    .foregroundStyle(message.sent_by_me ? outboundForeground : ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .background {
                        if message.sent_by_me {
                            bubbleShape.fill(linkAccent)
                        } else if dark {
                            bubbleShape.fill(surface)
                        } else {
                            bubbleShape.fill(CosignTheme.contentGlassWash)
                        }
                    }
                    .overlay {
                        bubbleShape.strokeBorder(
                            message.sent_by_me
                                ? AnyShapeStyle(linkAccent)
                                : CosignTheme.contentBorderStyle(isDark: dark),
                            lineWidth: 1
                        )
                    }
                Group {
                    if dynamicTypeSize.isAccessibilitySize {
                        VStack(alignment: message.sent_by_me ? .trailing : .leading, spacing: 2) {
                            if let deliveryState = row.deliveryState {
                                HStack(spacing: 4) {
                                    deliveryStateIndicator(deliveryState)
                                    Text(deliveryState.title)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                            Text(timeLabel(message.sent_at))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    } else {
                        HStack(spacing: 4) {
                            if let deliveryState = row.deliveryState {
                                deliveryStateIndicator(deliveryState)
                                Text(deliveryState.title)
                                Text("·")
                            }
                            Text(timeLabel(message.sent_at))
                        }
                    }
                }
                .font(.caption2.weight(row.deliveryState == nil ? .regular : .semibold))
                .foregroundStyle(muted)
                .padding(.horizontal, 2)
            }
            .layoutPriority(1)
            if !message.sent_by_me { Spacer(minLength: 52) }
        }
        .frame(maxWidth: .infinity, alignment: message.sent_by_me ? .trailing : .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            "\(message.sent_by_me ? "You" : thread?.display_name ?? "Friend"), \(message.body), \(dateLabel(message.sent_at))\(row.deliveryState.map { ", \($0.accessibilityDescription)" } ?? "")"
        )
        .accessibilityIdentifier("creator.friend-message.\(message.message_id.uuidString.lowercased())")
    }

    @ViewBuilder
    private func deliveryStateIndicator(_ state: CreatorFriendMessageDeliveryState) -> some View {
        if state == .sending {
            ProgressView().controlSize(.mini).tint(muted)
                .accessibilityHidden(true)
        } else {
            Image(systemName: state == .sent
                  ? "checkmark.circle.fill"
                  : state == .rejected
                      ? "xmark.circle.fill" : "exclamationmark.circle.fill")
                .accessibilityHidden(true)
        }
    }

    private func scrollToPendingMessage(using proxy: ScrollViewProxy) {
        guard let pending, let thread,
              pending.belongs(to: profileID, threadID: thread.thread_id) else { return }
        let messageID = pending.messageID
        Task { @MainActor in
            // Let the LazyVStack materialize the local echo before resolving
            // its scroll target, including after a restored retry loads.
            await Task.yield()
            withAnimation(.easeOut(duration: 0.18)) {
                proxy.scrollTo(messageID, anchor: .bottom)
            }
        }
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 8) {
            if loading {
                Text(userID == nil
                    ? "Checking your account before opening messages…"
                    : "Loading messages. You can write while they load.")
                    .font(.footnote)
                    .foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.updatesFrequently)
            } else if failed {
                Text(userID == nil
                    ? "Sign in again to load this conversation."
                    : conversationAccessUnavailable
                        ? "Friendship access changed. The private conversation is unavailable."
                        : "Messages couldn’t load. Your draft stays on this device; retry before sending.")
                    .font(.footnote)
                    .foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.updatesFrequently)
            }
            if let notice {
                HStack(alignment: .top, spacing: 7) {
                    Image(systemName: "info.circle.fill")
                        .font(.footnote)
                        .foregroundStyle(linkAccent)
                        .accessibilityHidden(true)
                    Text(notice)
                        .font(.footnote).foregroundStyle(muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.updatesFrequently)
            }
            if recoveryBlocked {
                VStack(alignment: .leading, spacing: 8) {
                    Text("A saved message couldn’t be checked. Reload before trying again.")
                        .font(.footnote).foregroundStyle(muted)
                    Button("Reload") { Task { await refresh() } }
                        .buttonStyle(.bordered)
                        .accessibilityHint("Reloads the conversation and checks the saved message again")
                }.frame(maxWidth: .infinity)
            } else if pendingSafetyAction != nil {
                Button("Retry block") { Task { await blockCreator() } }
                    .buttonStyle(.borderedProminent).tint(linkAccent)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .disabled(changingSafety)
            } else if safetyRecoveryBlocked {
                Text("A saved friend action could not be checked. Return to Community and refresh.")
                    .font(.footnote).foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
            } else if pendingSendRejected {
                Button("Edit rejected message") {
                    Task { await restoreRejectedMessageToDraft() }
                }
                .buttonStyle(.borderedProminent).tint(linkAccent)
                .frame(maxWidth: .infinity, minHeight: 44)
                .disabled(sending || recoveryBlocked)
                .accessibilityHint("Clears the rejected retry and returns its text to the message field.")
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .bottom, spacing: 9) {
                        messageInput
                        sendButton
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        messageInput
                        sendButton.frame(maxWidth: .infinity)
                    }
                }
                if pending == nil, draft.unicodeScalars.count > 3_600 {
                    Text("\(draft.unicodeScalars.count)/4,000")
                        .font(.caption2).foregroundStyle(muted)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        .accessibilityLabel("\(draft.unicodeScalars.count) of 4,000 characters")
                }
            }
        }
        .frame(maxWidth: CosignTheme.workspaceContentMaxWidth).frame(maxWidth: .infinity)
        .padding(.horizontal, CosignTheme.mobileContentInset).padding(.top, 10).padding(.bottom, 12)
        .background(alignment: .bottom) {
            let shape = UnevenRoundedRectangle(
                cornerRadii: .init(topLeading: 22, bottomLeading: 0, bottomTrailing: 0, topTrailing: 22),
                style: .continuous
            )
            glassSurface(shape, tint: linkAccent.opacity(dark ? 0.12 : 0.06), fillOpacity: 0.72)
        }
        .overlay(alignment: .top) {
            Rectangle().fill(dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder).frame(height: 1)
        }
    }

    private var messageInput: some View {
        TextField("Write a message", text: $draft, axis: .vertical)
            .lineLimit(1...4).font(.subheadline)
            .foregroundStyle(ink)
            .tint(linkAccent)
            .padding(.horizontal, 14).padding(.vertical, 11).frame(minHeight: 48)
            .background {
                glassSurface(
                    RoundedRectangle(cornerRadius: 18, style: .continuous),
                    tint: linkAccent.opacity(dark ? 0.09 : 0.04), fillOpacity: 0.64
                )
            }
            .disabled(!canEditDraft)
            .focused($composerFocused)
            .submitLabel(.send)
            .onSubmit { Task { await send(retry: pending != nil) } }
            .accessibilityLabel("Message")
            .accessibilityHint("Up to 4,000 characters. Press send to submit.")
    }

    private var sendButton: some View {
        Button { Task { await send(retry: pending != nil) } } label: {
            HStack(spacing: 8) {
                if sending {
                    ProgressView().tint(outboundForeground).accessibilityHidden(true)
                } else {
                    Image(systemName: pending == nil ? "arrow.up" : "arrow.clockwise")
                        .accessibilityHidden(true)
                }
                Text(sending ? "Sending" : pending == nil ? "Send" : "Retry")
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .foregroundStyle(outboundForeground)
            .padding(.horizontal, 15)
            .frame(minHeight: 48)
            .background(linkAccent, in: Capsule())
            .overlay(Capsule().strokeBorder(Color.white.opacity(dark ? 0.22 : 0.48), lineWidth: 1))
        }
        .disabled(!canSendDraft || (pending == nil &&
            (draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || draft.unicodeScalars.count > 4_000)))
        .tint(linkAccent)
        .accessibilityLabel(CreatorFriendConversationAccessibility.sendLabel(
            isSending: sending, hasSavedAttempt: pending != nil
        ))
        .accessibilityHint(CreatorFriendConversationAccessibility.sendHint(
            isSending: sending, hasSavedAttempt: pending != nil
        ))
    }

    @MainActor private func refresh() async {
        guard isForeground, !sending else { return }
        var requestID = UUID()
        historyRequestID = requestID
        loading = thread == nil
        loadingMore = false
        refreshingMessages = thread != nil
        olderMessagesFailed = false
        failed = false
        conversationAccessUnavailable = false
        defer {
            if requestID == historyRequestID {
                refreshingMessages = false
                scheduleQueuedLatestRefresh()
            }
        }
        do {
            guard let actorID = try CosignBackend.client.auth.currentSession?.user.id else {
                throw CreatorFriendsError.ownerChanged
            }
            guard requestID == historyRequestID else { return }
            if let previousUserID = userID, previousUserID != actorID {
                clearConversationForAccountSwitch()
                requestID = UUID()
                historyRequestID = requestID
            }
            userID = actorID
            draftScopeProfileID = profileID
            do {
                let savedAction = try CreatorFriendActionAttemptStore.load(userID: actorID)
                pendingSafetyAction = savedAction?.operation == "block"
                    && savedAction?.profileID == profileID ? savedAction : nil
                safetyRecoveryBlocked = false
            } catch {
                safetyRecoveryBlocked = true
            }
            let resolved = try await CreatorFriendsService.thread(
                profileID: profileID, expectedOwnerID: actorID)
            guard requestID == historyRequestID else { return }
            guard await isCurrentAccountRequest(requestID, ownerID: actorID) else {
                discardStaleAccountRequest(requestID)
                return
            }
            guard let resolved else {
                if let pendingSafetyAction,
                   let blocked = try? await CreatorFriendsService.blocked(
                    expectedOwnerID: actorID),
                   blocked.contains(where: { $0.profile_id == profileID }) {
                    guard await isCurrentAccountRequest(requestID, ownerID: actorID) else {
                        discardStaleAccountRequest(requestID)
                        return
                    }
                    try? CreatorFriendActionAttemptStore.clear(pendingSafetyAction, userID: actorID)
                    self.pendingSafetyAction = nil
                    dismiss()
                    return
                }
                concealConversation()
                return
            }
            if let pending, !pending.belongs(to: profileID, threadID: resolved.thread_id) {
                // Keep the other conversation's Keychain retry intact. It will
                // be restored when that thread is opened again.
                self.pending = nil
                pendingPreviewSentAt = nil
                pendingSendConfirmed = false
                pendingSendRejected = false
                draft = ""
                notice = nil
                sending = false
            }
            if pending == nil {
                do {
                    if let saved = try CreatorFriendMessageAttemptStore.load(
                        userID: actorID, threadID: resolved.thread_id
                    ) {
                        guard saved.profileID == profileID else {
                            throw CreatorFriendMessageAttemptStoreError.invalidSavedAttempt
                        }
                        pending = saved
                        // The saved attempt is rendered as a local transcript
                        // bubble. Keeping its text in the disabled composer as
                        // well makes a restored send look like it never moved.
                        pendingPreviewSentAt = Self.timestamp(Date())
                        pendingSendConfirmed = false
                        pendingSendRejected = false
                        notice = "Send status unknown. Retry the saved message."
                    }
                    recoveryBlocked = false
                } catch { recoveryBlocked = true }
            }
            if draftRestoredThreadID != resolved.thread_id {
                draftSaveTask?.cancel()
                draftSaveTask = nil
                draftRestoredThreadID = resolved.thread_id
                draftScopeProfileID = profileID
                if draft.isEmpty {
                    do {
                        let savedDraft = try ConversationDraftStore.load(
                            userID: actorID,
                            scope: Self.draftScope(profileID: profileID)
                        ) ?? ""
                        if pending?.hasSameBody(as: savedDraft.trimmingCharacters(in: .whitespacesAndNewlines)) != true {
                            draft = savedDraft
                        }
                    } catch {
                        notice = "This draft couldn’t be restored from this device."
                    }
                }
            }
            let sameConversation = thread?.thread_id == resolved.thread_id
                && thread?.connection_id == resolved.connection_id
                && thread?.connection_version == resolved.connection_version
            let loaded = sameConversation ? loadedHistory : CreatorFriendMessagePage(messages: [], nextCursor: nil)
            let page = try await CreatorFriendsService.latestPages(
                threadID: resolved.thread_id, expectedOwnerID: actorID,
                overlapping: Set(loaded.messages.map(\.id)))
            guard requestID == historyRequestID else { return }
            guard await isCurrentAccountRequest(requestID, ownerID: actorID) else {
                discardStaleAccountRequest(requestID)
                return
            }
            thread = resolved
            applyHistory(page.merging(with: loaded))
            clearHistoryNotice()
            if let attempt = pending, !sending, isCurrentConversation(attempt) {
                let isOnPage = hasMatchingMessage(attempt, in: messages)
                let hasReceipt: Bool
                do {
                    if isOnPage {
                        hasReceipt = true
                    } else {
                        hasReceipt = try await CreatorFriendsService.hasMessageReceipt(
                            attempt, expectedOwnerID: actorID
                        )
                    }
                } catch {
                    guard await isCurrentAccountRequest(requestID, ownerID: actorID) else {
                        discardStaleAccountRequest(requestID)
                        return
                    }
                    if concealConversationIfAccessWasRevoked(error) { return }
                    hasReceipt = false
                }
                guard await isCurrentAccountRequest(requestID, ownerID: actorID) else {
                    discardStaleAccountRequest(requestID)
                    return
                }
                if hasReceipt, !sending, isCurrentConversation(attempt) {
                    finishSavedSend(attempt, userID: actorID, messageIsOlder: !isOnPage)
                }
            }
            loading = false
        } catch {
            guard requestID == historyRequestID else { return }
            if let ownerID = userID,
               !(await isCurrentAccountRequest(requestID, ownerID: ownerID)) {
                discardStaleAccountRequest(requestID)
                return
            }
            if concealConversationIfAccessWasRevoked(error) { return }
            if thread != nil {
                notice = "Couldn’t refresh. Pull to retry."
                failed = false
            } else {
                loadError = "Messages couldn’t load."
                failed = true
            }
            loading = false
        }
    }

    @MainActor private func loadMore() async {
        guard isForeground, !loading, !refreshingMessages, !sending, !loadingMore,
              let cursor, let thread, let ownerID = userID else { return }
        let requestID = historyRequestID
        let threadID = thread.thread_id
        loadingMore = true
        olderMessagesFailed = false
        do {
            guard await isCurrentAccountRequest(requestID, ownerID: ownerID) else {
                discardStaleAccountRequest(requestID)
                return
            }
            let page = try await CreatorFriendsService.messages(
                threadID: threadID, expectedOwnerID: ownerID, before: cursor)
            guard requestID == historyRequestID,
                  self.thread?.thread_id == threadID else { return }
            guard await isCurrentAccountRequest(requestID, ownerID: ownerID) else {
                discardStaleAccountRequest(requestID)
                return
            }
            let known = Set(messages.map(\.message_id))
            guard page.nextCursor != cursor, page.messages.allSatisfy({ !known.contains($0.id) }) else {
                throw CreatorFriendsError.mismatchedResult
            }
            messages += page.messages
            self.cursor = page.nextCursor
            if let attempt = pending, !sending, isCurrentConversation(attempt),
               hasMatchingMessage(attempt, in: page.messages) {
                finishSavedSend(attempt, userID: ownerID)
            }
            if notice == "Older messages couldn’t load. Retry."
                || notice == "Message sent. Load older messages to see it." {
                notice = nil
            }
        } catch {
            guard requestID == historyRequestID,
                  self.thread?.thread_id == threadID else { return }
            if let ownerID = userID,
               !(await isCurrentAccountRequest(requestID, ownerID: ownerID)) {
                discardStaleAccountRequest(requestID)
                return
            }
            if concealConversationIfAccessWasRevoked(error) { return }
            notice = "Older messages couldn’t load. Retry."
            olderMessagesFailed = true
        }
        if requestID == historyRequestID, self.thread?.thread_id == threadID {
            loadingMore = false
            scheduleQueuedLatestRefresh()
        }
    }

    @MainActor private func send(retry: Bool) async {
        guard let userID else { return }
        guard let thread else {
            // The composer accepts a local draft while the conversation is
            // opening, but its Send button is disabled until the thread is
            // verified. Give keyboard Return the same clear feedback as the
            // visible composer instead of silently swallowing the attempt.
            if loading, !failed, !sending,
               !recoveryBlocked, pendingSafetyAction == nil,
               !safetyRecoveryBlocked, !conversationAccessUnavailable {
                if pending != nil {
                    notice = "Your saved message will be ready to retry when messages finish loading."
                } else if !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    notice = "Your draft is saved. Send it once messages finish loading."
                }
            }
            return
        }
        guard canSendDraft else { return }
        if refreshingMessages || loadingMore {
            // Keep sending available in a verified thread. The send's own
            // refresh takes over from any earlier read of the transcript.
            historyRequestID = UUID()
            refreshingMessages = false
            loadingMore = false
            queuedLatestRefresh = true
        }
        let requestID = historyRequestID
        // Lock the composer before the first suspension point. Account
        // validation below awaits Supabase auth; without this early lock, a
        // quick second tap can start another send with a different message ID
        // while the first request is still being secured.
        sending = true
        defer {
            if requestID == historyRequestID {
                sending = false
                scheduleQueuedLatestRefresh()
            }
        }
        let threadID = thread.thread_id
        guard await isCurrentAccountRequest(requestID, ownerID: userID) else {
            discardStaleAccountRequest(requestID)
            return
        }
        guard self.thread?.thread_id == threadID else {
            notice = "This conversation changed. Reload before sending."
            return
        }
        let attempt: CreatorFriendMessageAttempt
        if retry {
            guard let pending else { return }
            guard pending.belongs(to: profileID, threadID: thread.thread_id) else {
                notice = "This retry belongs to another conversation. Reload first."
                return
            }
            attempt = pending
        } else {
            guard pending == nil else { return }
            let body = draft.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !body.isEmpty, draft.unicodeScalars.count <= 4000 else {
                notice = "Write a message of 1–4,000 characters."
                return
            }
            attempt = CreatorFriendMessageAttempt(
                profileID: profileID, threadID: thread.thread_id,
                messageID: UUID(), body: body)
            do {
                try CreatorFriendMessageAttemptStore.save(attempt, userID: userID)
            } catch {
                notice = "The message couldn’t be secured for retry. Try again."
                return
            }
            draftSaveTask?.cancel()
            draftSaveTask = nil
            try? ConversationDraftStore.clear(
                userID: userID,
                scope: Self.draftScope(profileID: profileID)
            )
            pending = attempt
            pendingPreviewSentAt = Self.timestamp(Date())
            pendingSendConfirmed = false
            pendingSendRejected = false
            // The immutable Keychain attempt now owns this text and its local
            // echo is visible in the transcript; leave the composer ready for
            // the next message instead of showing the same text twice.
            draft = ""
        }
        notice = nil
        var submittedAttempt = false
        do {
            if retry {
                do {
                    let loaded = loadedHistory
                    let recent = try await CreatorFriendsService.latestPages(
                        threadID: thread.thread_id, expectedOwnerID: userID,
                        overlapping: Set(loaded.messages.map(\.id)))
                    guard requestID == historyRequestID else { return }
                    guard await isCurrentAccountRequest(requestID, ownerID: userID) else {
                        discardStaleAccountRequest(requestID)
                        return
                    }
                    guard isCurrentConversation(attempt) else {
                        return
                    }
                    let history = recent.merging(with: loaded)
                    if let existing = history.messages.first(where: { $0.message_id == attempt.messageID }) {
                        guard existing.sent_by_me, attempt.hasSameBody(as: existing.body) else {
                            pendingSendConfirmed = false
                            pendingSendRejected = true
                            notice = "This saved message ID conflicts with another message. Edit it to send again."
                            return
                        }
                        applyHistory(history)
                        finishSavedSend(attempt, userID: userID)
                        return
                    }
                    applyHistory(history)
                    let hasReceipt = try await CreatorFriendsService.hasMessageReceipt(
                        attempt, expectedOwnerID: userID
                    )
                    guard await isCurrentAccountRequest(requestID, ownerID: userID) else {
                        discardStaleAccountRequest(requestID)
                        return
                    }
                    guard isCurrentConversation(attempt) else { return }
                    if hasReceipt {
                        finishSavedSend(attempt, userID: userID,
                                        messageIsOlder: !hasMatchingMessage(attempt, in: messages))
                        return
                    }
                } catch {
                    guard requestID == historyRequestID else { return }
                    guard await isCurrentAccountRequest(requestID, ownerID: userID) else {
                        discardStaleAccountRequest(requestID)
                        return
                    }
                    guard isCurrentConversation(attempt) else { return }

                    let authorizationWasRejected = (error as? PostgrestError).map {
                        ["42501", "28000", "22023"].contains($0.code)
                    } ?? false
                    let recoveryStateWasInvalid = error is CreatorFriendsError
                    guard CreatorFriendConversationRetryPolicy.mayFallbackToPinnedSend(
                        ownerIsCurrent: true,
                        conversationIsCurrent: true,
                        authorizationWasRejected: authorizationWasRejected,
                        recoveryStateWasInvalid: recoveryStateWasInvalid
                    ) else { throw error }

                    // The server treats this exact message ID/body as an idempotent retry.
                    // Its send RPC rechecks friendship access for a new message, so a
                    // temporary history-read failure need not strand the saved attempt.
                }
            }
            submittedAttempt = true
            let confirmedMessageID = try await CreatorFriendsService.send(
                attempt, expectedOwnerID: userID
            )
            // The account can change while the RPC is in flight. A successful
            // response for the old owner must not update the new conversation's
            // local delivery state or clear its retry record.
            guard requestID == historyRequestID else { return }
            guard await isCurrentAccountRequest(requestID, ownerID: userID) else {
                discardStaleAccountRequest(requestID)
                return
            }
            guard confirmedMessageID == attempt.messageID,
                  self.thread?.thread_id == threadID,
                  isCurrentConversation(attempt) else { return }
            pendingSendConfirmed = true
            await refreshAfterSend(attempt, userID: userID, requestID: requestID)
        } catch let error as PostgrestError {
            guard requestID == historyRequestID else { return }
            guard await isCurrentAccountRequest(requestID, ownerID: userID) else {
                discardStaleAccountRequest(requestID)
                return
            }
            guard isCurrentConversation(attempt) else { return }
            if submittedAttempt && ["22023", "23505"].contains(error.code) {
                pendingSendConfirmed = false
                pendingSendRejected = true
                switch (error.code, error.message) {
                case ("22023", "creator_friend_message_filtered"):
                    notice = "This message was blocked by Cosign’s content rules. Edit it before sending again."
                case ("22023", _):
                    notice = "This message wasn’t accepted. Edit it before sending again."
                default:
                    notice = "This saved message ID conflicts with another message. Edit it to send again."
                }
            } else if error.code == "42501" {
                if !concealConversationIfAccessWasRevoked(error) {
                    notice = "Conversation access changed. Reload before retrying this same message."
                }
            } else if error.code == "28000" {
                notice = "Sign in again, then retry this same message."
            } else if error.code == "54000" {
                notice = "You’ve sent a lot of messages in a short time. Wait a minute, then retry the same message."
            } else {
                notice = "Send status unknown. Retry the same message."
            }
        } catch {
            guard requestID == historyRequestID else { return }
            guard await isCurrentAccountRequest(requestID, ownerID: userID) else {
                discardStaleAccountRequest(requestID)
                return
            }
            if isCurrentConversation(attempt) {
                notice = "Send status unknown. Retry the same message."
            }
        }
    }

    private func hasMatchingMessage(
        _ attempt: CreatorFriendMessageAttempt, in history: [CreatorFriendMessage]
    ) -> Bool {
        history.contains {
            $0.message_id == attempt.messageID && $0.sent_by_me && attempt.hasSameBody(as: $0.body)
        }
    }

    @MainActor private func refreshAfterSend(
        _ attempt: CreatorFriendMessageAttempt, userID: UUID, requestID: UUID
    ) async {
        let loaded = loadedHistory
        let page: CreatorFriendMessagePage?
        do {
            page = try await CreatorFriendsService.latestPages(
                threadID: attempt.threadID, expectedOwnerID: userID,
                overlapping: Set(loaded.messages.map(\.id)))
        } catch {
            guard await isCurrentAccountRequest(requestID, ownerID: userID) else {
                discardStaleAccountRequest(requestID)
                return
            }
            if concealConversationIfAccessWasRevoked(error) { return }
            page = nil
        }
        guard await isCurrentAccountRequest(requestID, ownerID: userID) else {
            discardStaleAccountRequest(requestID)
            return
        }
        guard isCurrentConversation(attempt) else { return }
        if let page {
            applyHistory(page.merging(with: loaded))
        }
        let messageIsVisible = hasMatchingMessage(attempt, in: messages)
        finishSavedSend(attempt, userID: userID, messageIsOlder: page != nil && !messageIsVisible)
        if page == nil && pending == nil {
            notice = "Message sent. Pull to refresh the conversation."
        }
    }

    @MainActor private func finishSavedSend(
        _ attempt: CreatorFriendMessageAttempt, userID: UUID, messageIsOlder: Bool = false
    ) {
        guard isCurrentConversation(attempt) else { return }
        do {
            let scope = Self.draftScope(profileID: attempt.profileID)
            let savedDraft = try ConversationDraftStore.load(userID: userID, scope: scope)
            if let savedDraft, attempt.hasSameBody(as: savedDraft.trimmingCharacters(in: .whitespacesAndNewlines)) {
                try ConversationDraftStore.clear(userID: userID, scope: scope)
            }
            try CreatorFriendMessageAttemptStore.clear(attempt, userID: userID)
            pending = nil
            pendingPreviewSentAt = nil
            pendingSendConfirmed = false
            pendingSendRejected = false
            if attempt.hasSameBody(as: draft.trimmingCharacters(in: .whitespacesAndNewlines)) {
                draft = ""
            }
            notice = messageIsOlder ? "Message sent. Load older messages to see it." : nil
        } catch {
            pendingSendConfirmed = true
            notice = "Message sent. Reload to clear the saved send."
        }
    }

    private func isCurrentConversation(_ attempt: CreatorFriendMessageAttempt) -> Bool {
        isVisibleConversation(for: attempt) && pending == attempt
    }

    @MainActor private func restoreRejectedMessageToDraft() async {
        guard !sending, !recoveryBlocked, pendingSendRejected,
              let userID, let thread, let attempt = pending,
              attempt.belongs(to: profileID, threadID: thread.thread_id) else { return }
        let requestID = historyRequestID
        guard await isCurrentAccountRequest(requestID, ownerID: userID) else {
            discardStaleAccountRequest(requestID)
            return
        }
        guard requestID == historyRequestID,
              self.thread?.thread_id == attempt.threadID,
              pending == attempt, pendingSendRejected else { return }
        do {
            // Persist the text as an owner-scoped draft before removing the
            // exact retry record, so an interruption cannot lose the message.
            try ConversationDraftStore.save(
                attempt.body,
                userID: userID,
                scope: Self.draftScope(profileID: profileID)
            )
            try CreatorFriendMessageAttemptStore.clear(attempt, userID: userID)
            pending = nil
            pendingPreviewSentAt = nil
            pendingSendConfirmed = false
            pendingSendRejected = false
            draft = attempt.body
            notice = "Edit the message, then send it again."
            composerFocused = true
        } catch {
            notice = "The message couldn’t be reopened safely. Its saved retry is still available."
        }
    }

    private static func draftScope(profileID: UUID) -> String {
        "creator-friend:\(profileID.uuidString.lowercased())"
    }

    @MainActor private func scheduleDraftSave() {
        guard isForeground,
              let ownerID = userID,
              draftScopeProfileID == profileID,
              pending == nil, !sending, !recoveryBlocked,
              pendingSafetyAction == nil, !safetyRecoveryBlocked else { return }
        let savedText = draft
        let recipientID = profileID
        draftSaveTask?.cancel()
        draftSaveTask = Task { @MainActor in
            do {
                try await Task.sleep(nanoseconds: 400_000_000)
            } catch {
                return
            }
            guard !Task.isCancelled, isForeground,
                  userID == ownerID,
                  profileID == recipientID,
                  draft == savedText,
                  pending == nil, !sending,
                  !recoveryBlocked, pendingSafetyAction == nil,
                  !safetyRecoveryBlocked else { return }
            do {
                try ConversationDraftStore.save(
                    savedText,
                    userID: ownerID,
                    scope: Self.draftScope(profileID: recipientID)
                )
            } catch {
                notice = "This draft couldn’t be saved securely on this device."
            }
            draftSaveTask = nil
        }
    }

    @MainActor private func flushDraft() {
        draftSaveTask?.cancel()
        draftSaveTask = nil
        guard let ownerID = userID,
              let recipientID = draftScopeProfileID,
              !recoveryBlocked, pendingSafetyAction == nil,
              !safetyRecoveryBlocked else { return }
        do {
            // Before an idempotent attempt is saved, the composer text is
            // still only a draft and must survive a background transition.
            if pending == nil {
                try ConversationDraftStore.save(
                    draft,
                    userID: ownerID,
                    scope: Self.draftScope(profileID: recipientID)
                )
            } else {
                try ConversationDraftStore.clear(
                    userID: ownerID,
                    scope: Self.draftScope(profileID: recipientID)
                )
            }
        } catch {
            // A background or navigation transition never blocks the UI.
        }
    }

    private func isVisibleConversation(for attempt: CreatorFriendMessageAttempt) -> Bool {
        guard let thread else { return false }
        return attempt.belongs(to: profileID, threadID: thread.thread_id)
    }

    private func clearHistoryNotice() {
        if notice == "Couldn’t refresh. Pull to retry." ||
            notice == "Older messages couldn’t load. Retry." {
            notice = nil
        }
    }

    @MainActor private func applyHistory(_ page: CreatorFriendMessagePage) {
        messages = page.messages
        cursor = page.nextCursor
    }

    @MainActor private func refreshLatest() async {
        guard CreatorFriendConversationRealtimePolicy.shouldListen(
            isSceneActive: isForeground,
            isCancelled: Task.isCancelled
        ), let ownerID = userID else { return }
        guard let thread else {
            if loading && CreatorFriendConversationRealtimePolicy.shouldQueueInvalidation(
                isSceneActive: isForeground,
                isCancelled: Task.isCancelled,
                hasConversation: true
            ) {
                queuedLatestRefresh = true
            }
            return
        }
        guard CreatorFriendConversationRealtimePolicy.canApplyInvalidation(
            isSceneActive: isForeground,
            isCancelled: Task.isCancelled,
            isLoading: loading,
            isRefreshing: refreshingMessages,
            isLoadingMore: loadingMore,
            isSending: sending
        ) else {
            if CreatorFriendConversationRealtimePolicy.shouldQueueInvalidation(
                isSceneActive: isForeground,
                isCancelled: Task.isCancelled,
                hasConversation: true
            ) {
                queuedLatestRefresh = true
            }
            return
        }
        queuedLatestRefresh = false
        let requestID = historyRequestID
        let threadID = thread.thread_id
        refreshingMessages = true
        defer {
            if requestID == historyRequestID {
                refreshingMessages = false
                scheduleQueuedLatestRefresh()
            }
        }
        do {
            guard await isCurrentAccountRequest(requestID, ownerID: ownerID) else {
                discardStaleAccountRequest(requestID)
                return
            }
            let loaded = loadedHistory
            let page = try await CreatorFriendsService.latestPages(
                threadID: threadID, expectedOwnerID: ownerID,
                overlapping: Set(loaded.messages.map(\.id)))
            guard requestID == historyRequestID,
                  self.thread?.thread_id == threadID else { return }
            guard await isCurrentAccountRequest(requestID, ownerID: ownerID) else {
                discardStaleAccountRequest(requestID)
                return
            }
            applyHistory(page.merging(with: loaded))
            if let attempt = pending, !sending, isCurrentConversation(attempt),
               hasMatchingMessage(attempt, in: messages) {
                finishSavedSend(attempt, userID: ownerID)
            } else if notice == "Message sent. Pull to refresh the conversation." {
                notice = nil
            }
            clearHistoryNotice()
        } catch {
            guard requestID == historyRequestID,
                  self.thread?.thread_id == threadID else { return }
            if !(await isCurrentAccountRequest(requestID, ownerID: ownerID)) {
                discardStaleAccountRequest(requestID)
                return
            }
            if concealConversationIfAccessWasRevoked(error) { return }
            notice = "Couldn’t refresh. Pull to retry."
        }
    }

    @MainActor private func scheduleQueuedLatestRefresh() {
        guard queuedLatestRefresh,
              CreatorFriendConversationRealtimePolicy.shouldListen(
                isSceneActive: isForeground,
                isCancelled: Task.isCancelled
              ),
              !loading, !refreshingMessages, !loadingMore, !sending,
              thread != nil, userID != nil else { return }

        queuedLatestRefresh = false
        Task { @MainActor in await refreshLatest() }
    }

    @MainActor private func revalidateConversationAccess(ownerID: UUID) async {
        guard isForeground, !Task.isCancelled, userID == ownerID,
              thread != nil || loading else { return }
        let requestID = historyRequestID
        do {
            let current = try await CreatorFriendsService.thread(
                profileID: profileID, expectedOwnerID: ownerID
            )
            guard isForeground, !Task.isCancelled, userID == ownerID,
                  await isCurrentAccountRequest(requestID, ownerID: ownerID) else { return }
            if let current {
                guard let thread else { return }
                if current.thread_id == thread.thread_id,
                   current.connection_version == thread.connection_version {
                    return
                }
            }
            concealConversation()
        } catch {
            guard isForeground, !Task.isCancelled, userID == ownerID,
                  await isCurrentAccountRequest(requestID, ownerID: ownerID) else { return }
            _ = concealConversationIfAccessWasRevoked(error)
        }
    }

    @MainActor private func watchForMessageInvalidations() async {
        guard CreatorFriendConversationRealtimePolicy.shouldListen(
            isSceneActive: scenePhase == .active,
            isCancelled: Task.isCancelled
        ) else { return }

        do {
            let client = try CosignBackend.client
            guard let ownerID = client.auth.currentSession?.user.id else { return }
            guard CreatorFriendConversationRealtimePolicy.shouldListen(
                isSceneActive: scenePhase == .active,
                isCancelled: Task.isCancelled
            ), userID == ownerID else { return }

            while CreatorFriendConversationRealtimePolicy.shouldReconnect(
                isSceneActive: scenePhase == .active,
                isCancelled: Task.isCancelled,
                authenticatedOwnerID: client.auth.currentSession?.user.id,
                expectedOwnerID: ownerID,
                displayedOwnerID: userID
            ) {
                // The event contains no message content. The recipient's own
                // notification topic is an access-checked invalidation; message
                // content is still fetched through the private friend RPC.
                let channel = client.channel(
                    InAppNotificationRealtimeContract.topic(for: ownerID)
                ) { config in
                    config.isPrivate = true
                }
                let updates = channel.broadcastStream(
                    event: InAppNotificationRealtimeContract.event
                )
                let accessChanges = channel.broadcastStream(event: "creator_friend_access_changed")
                let accessTask = Task { @MainActor in
                    for await _ in accessChanges {
                        guard !Task.isCancelled, isForeground, userID == ownerID else { return }
                        await revalidateConversationAccess(ownerID: ownerID)
                    }
                }
                let reconnects = channel.statusChange
                let reconnectTask = Task { @MainActor in
                    var hasSubscribed = false
                    for await status in reconnects {
                        guard CreatorFriendConversationRealtimePolicy.shouldListen(
                            isSceneActive: scenePhase == .active,
                            isCancelled: Task.isCancelled
                        ) else { break }
                        if case .subscribed = status {
                            if hasSubscribed {
                                let authenticatedOwnerID = client.auth.currentSession?.user.id
                                guard CreatorFriendConversationRealtimePolicy.shouldReconnect(
                                    isSceneActive: scenePhase == .active,
                                    isCancelled: Task.isCancelled,
                                    authenticatedOwnerID: authenticatedOwnerID,
                                    expectedOwnerID: ownerID,
                                    displayedOwnerID: userID
                                ) else { break }
                                await revalidateConversationAccess(ownerID: ownerID)
                                await refreshLatest()
                            } else {
                                hasSubscribed = true
                            }
                            continue
                        }

                        guard case .unsubscribed = status, hasSubscribed else { continue }
                        do {
                            try await Task.sleep(
                                nanoseconds: CreatorFriendConversationRealtimePolicy
                                    .reconnectGraceNanoseconds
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
                        guard CreatorFriendConversationRealtimePolicy.shouldRecoverUnsubscribedChannel(
                            hasSubscribed: hasSubscribed,
                            isStillUnsubscribed: stillUnsubscribed,
                            isSceneActive: scenePhase == .active,
                            isCancelled: Task.isCancelled
                        ) else { continue }

                        await revalidateConversationAccess(ownerID: ownerID)
                        await refreshLatest()
                        await client.removeChannel(channel)
                        return
                    }
                }

                do {
                    try await channel.subscribeWithError()
                    guard CreatorFriendConversationRealtimePolicy.shouldListen(
                        isSceneActive: scenePhase == .active,
                        isCancelled: Task.isCancelled
                    ) else {
                        accessTask.cancel()
                        reconnectTask.cancel()
                        await client.removeChannel(channel)
                        return
                    }

                    // Reconcile immediately after joining so a message sent
                    // between the history read and subscription is not delayed.
                    await revalidateConversationAccess(ownerID: ownerID)
                    await refreshLatest()

                    for await _ in updates {
                        guard CreatorFriendConversationRealtimePolicy.shouldListen(
                            isSceneActive: scenePhase == .active,
                            isCancelled: Task.isCancelled
                        ) else { break }
                        let currentOwnerID = client.auth.currentSession?.user.id
                        guard CreatorFriendConversationRealtimePolicy.shouldReconnect(
                            isSceneActive: scenePhase == .active,
                            isCancelled: Task.isCancelled,
                            authenticatedOwnerID: currentOwnerID,
                            expectedOwnerID: ownerID,
                            displayedOwnerID: userID
                        ) else { break }
                        await refreshLatest()
                    }
                } catch {
                    // Retry the private channel below; RPC polling remains a fallback.
                }
                accessTask.cancel()
                reconnectTask.cancel()
                await client.removeChannel(channel)

                do {
                    try await Task.sleep(
                        nanoseconds: CreatorFriendConversationRealtimePolicy
                            .reconnectBackoffNanoseconds
                    )
                } catch {
                    return
                }
            }
        } catch {
            // Leave the conversation usable if the Realtime channel is down.
        }
    }

    @MainActor private func blockCreator() async {
        guard !changingSafety, !safetyRecoveryBlocked, isForeground,
              let expectedOwnerID = userID,
              (try? CosignBackend.client.auth.currentSession?.user.id) == expectedOwnerID else { return }
        let actionID = UUID()
        safetyActionRequestID = actionID
        changingSafety = true
        defer {
            if safetyActionRequestID == actionID { changingSafety = false }
        }
        notice = nil
        let attempt = pendingSafetyAction ?? .safety("block", profileID: profileID)
        var savedAttemptForAction = false
        do {
            let actorID = try await CosignBackend.client.auth.session.user.id
            guard actorID == expectedOwnerID,
                  isCurrentSafetyAction(actionID, ownerID: expectedOwnerID) else { return }
            try CreatorFriendActionAttemptStore.save(attempt, userID: expectedOwnerID)
            savedAttemptForAction = true
            pendingSafetyAction = attempt
            try await attempt.perform(expectedOwnerID: expectedOwnerID)
            guard isCurrentSafetyAction(actionID, ownerID: expectedOwnerID) else { return }
            try? ConversationDraftStore.clear(
                userID: expectedOwnerID,
                scope: Self.draftScope(profileID: profileID)
            )
            draft = ""
            draftRestoredThreadID = nil
            draftScopeProfileID = nil
            do {
                try CreatorFriendActionAttemptStore.clear(attempt, userID: expectedOwnerID)
                pendingSafetyAction = nil
            } catch {
                pendingSafetyAction = attempt
            }
            dismiss()
        } catch {
            guard isCurrentSafetyAction(actionID, ownerID: expectedOwnerID) else { return }
            let blocked = try? await CreatorFriendsService.blocked(expectedOwnerID: expectedOwnerID)
            guard isCurrentSafetyAction(actionID, ownerID: expectedOwnerID) else { return }
            if blocked?.contains(where: { $0.profile_id == profileID }) == true {
                try? ConversationDraftStore.clear(
                    userID: expectedOwnerID,
                    scope: Self.draftScope(profileID: profileID)
                )
                draft = ""
                draftRestoredThreadID = nil
                draftScopeProfileID = nil
                if savedAttemptForAction {
                    do {
                        try CreatorFriendActionAttemptStore.clear(attempt, userID: expectedOwnerID)
                        pendingSafetyAction = nil
                    } catch {
                        pendingSafetyAction = attempt
                    }
                }
                dismiss()
            } else {
                let saved = try? CreatorFriendActionAttemptStore.load(userID: expectedOwnerID)
                pendingSafetyAction = saved?.operation == "block"
                    && saved?.profileID == profileID ? saved : nil
                safetyRecoveryBlocked = saved != nil && pendingSafetyAction == nil
                notice = pendingSafetyAction == nil
                    ? (safetyRecoveryBlocked
                        ? "Resolve the saved friend action from Community before blocking this Creator."
                        : "This device could not securely save the block retry, so it was not sent.")
                    : "Couldn’t confirm the block. Retry the same action."
            }
        }
    }

    @MainActor private func isCurrentSafetyAction(_ actionID: UUID, ownerID: UUID) -> Bool {
        isForeground && !Task.isCancelled && safetyActionRequestID == actionID && userID == ownerID
            && (try? CosignBackend.client.auth.currentSession?.user.id) == ownerID
    }

    private func mergedMessages(
        _ existing: [CreatorFriendMessage], with incoming: [CreatorFriendMessage]
    ) -> [CreatorFriendMessage] {
        var byID = Dictionary(uniqueKeysWithValues: existing.map { ($0.message_id, $0) })
        for message in incoming { byID[message.message_id] = message }
        return byID.values.sorted { lhs, rhs in
            let leftDate = parsedDate(lhs.sent_at)
            let rightDate = parsedDate(rhs.sent_at)
            if let leftDate, let rightDate, leftDate != rightDate { return leftDate > rightDate }
            if lhs.sent_at != rhs.sent_at { return lhs.sent_at > rhs.sent_at }
            return lhs.message_id.uuidString > rhs.message_id.uuidString
        }
    }

    private func dateLabel(_ value: String) -> String {
        guard let date = parsedDate(value) else { return value }
        return date.formatted(date: .abbreviated, time: .shortened)
    }

    private func timeLabel(_ value: String) -> String {
        guard let date = parsedDate(value) else { return value }
        return date.formatted(date: .omitted, time: .shortened)
    }

    private func dayLabel(_ value: String) -> String {
        guard let date = parsedDate(value) else { return "Earlier" }
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return "Today" }
        if calendar.isDateInYesterday(date) { return "Yesterday" }
        return date.formatted(date: .abbreviated, time: .omitted)
    }

    private static func timestamp(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: date)
    }

    @ViewBuilder private func glassSurface<Shape: InsettableShape>(
        _ shape: Shape, tint: Color, fillOpacity: Double
    ) -> some View {
        if dark {
            if #available(iOS 26.0, *) {
                shape.glassEffect(.regular.tint(tint), in: shape)
                    .overlay { shape.fill(surface.opacity(fillOpacity)) }
                    .overlay {
                        shape.strokeBorder(
                            LinearGradient(
                                colors: [Color.white.opacity(0.42), CosignTheme.darkSoftBorder.opacity(0.75)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 0.9
                        )
                    }
            } else {
                shape.fill(.ultraThinMaterial)
                    .overlay { shape.fill(surface.opacity(fillOpacity)) }
                    .overlay { shape.strokeBorder(CosignTheme.darkSoftBorder, lineWidth: 1) }
            }
        } else {
            shape.fill(CosignTheme.contentGlassWash)
                .overlay {
                    shape.strokeBorder(CosignTheme.contentGlassBorder, lineWidth: 0.9)
                }
        }
    }

    private func parsedDate(_ value: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: value) ?? ISO8601DateFormatter().date(from: value)
    }
}

private struct CreatorFriendConversationReportSheet: View {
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

    private var dark: Bool { colorScheme == .dark }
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
                        .lineLimit(3...6)
                        .accessibilityLabel("Private report details")
                        .disabled(sending || checkingSavedAction || savedAttempt != nil || recoveryBlocked)
                }
                if checkingSavedAction { ProgressView("Checking for an unfinished report…") }
                if let error {
                    Text(error).font(.footnote).foregroundStyle(CosignTheme.errorColor(isDark: dark))
                }
                Text("Reports are private. Don’t include passwords or payment details.")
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
                        || details.unicodeScalars.count > 2_000)
                }
            }
        }
        .task { await restoreSavedAction() }
    }

    @MainActor private func restoreSavedAction() async {
        defer { checkingSavedAction = false }
        do {
            let actorID = try await CosignBackend.client.auth.session.user.id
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
            let actorID = try await CosignBackend.client.auth.session.user.id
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
                self.error = "Report sent. Retry once to clear its saved confirmation."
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
