import SwiftUI

struct CreatorFriendConversationView: View {
    let profileID: UUID

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase
    @State private var thread: CreatorFriendThread?
    @State private var messages: [CreatorFriendMessage] = []
    @State private var cursor: CreatorFriendMessageCursor?
    @State private var loading = true
    @State private var failed = false
    @State private var loadingMore = false
    @State private var sending = false
    @State private var draft = ""
    @State private var pending: CreatorFriendMessageAttempt?
    @State private var notice: String?
    @State private var userID: UUID?
    @State private var recoveryBlocked = false
    @State private var hasLoadedOlder = false
    @State private var isForeground = true

    private var dark: Bool { colorScheme == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var linkAccent: Color {
        dark ? Color(red: 181.0 / 255, green: 167.0 / 255, blue: 1)
             : Color(red: 107.0 / 255, green: 84.0 / 255, blue: 210.0 / 255)
    }
    private var surface: Color { dark ? CosignTheme.darkSurface : .white }

    var body: some View {
        VStack(spacing: 0) {
            if let thread {
                VStack(alignment: .leading, spacing: 3) {
                    Text(thread.display_name).font(.headline).foregroundStyle(ink)
                    Text("@\(thread.handle) · Private friend conversation")
                        .font(.caption).foregroundStyle(muted)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20).padding(.vertical, 12).background(surface)
            }
            Divider()
            ScrollView {
                VStack(spacing: 16) {
                    Text("Private between you and \(thread?.display_name ?? "your friend"). Deal information and analytics are not shared here.")
                        .font(.caption).foregroundStyle(muted).multilineTextAlignment(.center)
                        .frame(maxWidth: 520).padding(.bottom, 3)
                    if loading {
                        status("Loading your conversation…")
                    } else if failed {
                        VStack(spacing: 11) {
                            status("This friend conversation could not load.")
                            Button("Try again") { Task { await refresh() } }
                                .buttonStyle(.borderedProminent).tint(CosignTheme.purple)
                        }
                    } else {
                        if cursor != nil {
                            Button(loadingMore ? "Loading…" : "Load older messages") {
                                Task { await loadMore() }
                            }
                            .disabled(loadingMore).font(.footnote.weight(.semibold))
                            .foregroundStyle(linkAccent).frame(minHeight: 44)
                        }
                        if messages.isEmpty {
                            status("This is the start of your conversation. Say hello when you’re ready.")
                        }
                        ForEach(Array(messages.reversed())) { message in messageBubble(message) }
                    }
                }
                .frame(maxWidth: 620).frame(maxWidth: .infinity)
                .padding(.horizontal, 18).padding(.vertical, 20)
            }
            .defaultScrollAnchor(.bottom)
            .background(dark ? CosignTheme.darkCanvas : Color.white)
            if !loading && !failed {
                Divider()
                composer
            }
        }
        .navigationTitle("Messages")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .task {
            isForeground = scenePhase == .active
            await refresh()
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(15)) }
                catch { return }
                if isForeground { await refreshLatest() }
            }
        }
        .onChange(of: scenePhase) { _, phase in
            isForeground = phase == .active
            if phase == .active { Task { await refreshLatest() } }
        }
        .refreshable { await refresh() }
    }

    private func status(_ text: String) -> some View {
        Text(text).font(.subheadline).foregroundStyle(muted)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity, minHeight: 125)
    }

    private func messageBubble(_ message: CreatorFriendMessage) -> some View {
        HStack {
            if message.sent_by_me { Spacer(minLength: 44) }
            VStack(alignment: .leading, spacing: 5) {
                Text(message.sent_by_me ? "You" : thread?.display_name ?? "Friend")
                    .font(.caption2.weight(.semibold)).foregroundStyle(muted)
                Text(message.body).font(.subheadline)
                    .foregroundStyle(message.sent_by_me ? Color.white : ink)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14).padding(.vertical, 11)
                    .background(message.sent_by_me ? CosignTheme.purple :
                        (dark ? CosignTheme.darkSurface : CosignTheme.lavenderWash),
                        in: RoundedRectangle(cornerRadius: 17))
                Text(dateLabel(message.sent_at)).font(.caption2).foregroundStyle(muted)
            }
            .frame(maxWidth: 420, alignment: .leading)
            if !message.sent_by_me { Spacer(minLength: 44) }
        }
        .accessibilityElement(children: .combine)
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let notice {
                Text(notice).font(.footnote).foregroundStyle(muted)
                    .accessibilityAddTraits(.updatesFrequently)
            }
            if recoveryBlocked {
                VStack(spacing: 8) {
                    Text("A saved message retry could not be restored. Reload before sending another message.")
                        .font(.footnote).foregroundStyle(muted)
                    Button("Reload") { Task { await refresh() } }.buttonStyle(.bordered)
                }.frame(maxWidth: .infinity)
            } else {
                HStack(alignment: .bottom, spacing: 9) {
                    TextField("Write a message", text: $draft, axis: .vertical)
                        .lineLimit(1...4).font(.subheadline)
                        .padding(.horizontal, 14).padding(.vertical, 11)
                        .background(dark ? CosignTheme.darkSurface : CosignTheme.lavenderWash,
                                    in: RoundedRectangle(cornerRadius: 19))
                        .disabled(sending || pending != nil)
                        .accessibilityLabel("Message")
                    Button { Task { await send(retry: pending != nil) } } label: {
                        Image(systemName: pending == nil ? "arrow.up" : "arrow.clockwise")
                            .font(.system(size: 17, weight: .bold)).foregroundStyle(.white)
                            .frame(width: 46, height: 46)
                            .background(CosignTheme.purple, in: Circle())
                    }
                    .disabled(sending || (pending == nil &&
                        draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
                    .accessibilityLabel(pending == nil ? "Send message" : "Retry same message")
                }
                if pending == nil {
                    Text("\(draft.unicodeScalars.count)/4,000")
                        .font(.caption2).foregroundStyle(muted)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        .accessibilityLabel("\(draft.unicodeScalars.count) of 4,000 characters")
                }
            }
        }
        .frame(maxWidth: 620).frame(maxWidth: .infinity)
        .padding(.horizontal, 18).padding(.top, 10).padding(.bottom, 12)
        .background(surface)
    }

    @MainActor private func refresh() async {
        loading = true
        failed = false
        do {
            let actor = try await CosignBackend.client.auth.user()
            guard let resolved = try await CreatorFriendsService.thread(profileID: profileID) else {
                thread = nil
                messages = []
                failed = true
                loading = false
                return
            }
            userID = actor.id
            if pending == nil {
                do {
                    pending = try CreatorFriendMessageAttemptStore.load(
                        userID: actor.id, threadID: resolved.thread_id)
                    if let pending {
                        guard pending.profileID == profileID else {
                            throw CreatorFriendMessageAttemptStoreError.invalidSavedAttempt
                        }
                        draft = pending.body
                        notice = "An unconfirmed message is saved with its original ID. Retry to check its status."
                    }
                    recoveryBlocked = false
                } catch { recoveryBlocked = true }
            }
            let page = try await CreatorFriendsService.messages(threadID: resolved.thread_id)
            thread = resolved
            messages = page.messages
            cursor = page.nextCursor
            hasLoadedOlder = false
            loading = false
        } catch {
            failed = true
            loading = false
        }
    }

    @MainActor private func loadMore() async {
        guard let cursor, let thread, !loadingMore else { return }
        loadingMore = true
        do {
            let page = try await CreatorFriendsService.messages(
                threadID: thread.thread_id, before: cursor)
            let known = Set(messages.map(\.message_id))
            messages += page.messages.filter { !known.contains($0.message_id) }
            self.cursor = page.nextCursor
            hasLoadedOlder = true
        } catch { notice = "Older messages could not load. Try again." }
        loadingMore = false
    }

    @MainActor private func send(retry: Bool) async {
        guard !sending, !recoveryBlocked, let userID, let thread else { return }
        let attempt: CreatorFriendMessageAttempt
        if retry {
            guard let pending else { return }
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
            pending = attempt
        }
        sending = true
        notice = nil
        do {
            if retry {
                let recent = try await CreatorFriendsService.messages(threadID: thread.thread_id)
                if let existing = recent.messages.first(where: { $0.message_id == attempt.messageID }) {
                    guard existing.sent_by_me, existing.body == attempt.body else {
                        try? CreatorFriendMessageAttemptStore.clear(
                            userID: userID, threadID: thread.thread_id)
                        pending = nil
                        notice = "This message ID has a different saved message."
                        sending = false
                        return
                    }
                    await confirm(userID: userID, threadID: thread.thread_id)
                    return
                }
            }
            _ = try await CreatorFriendsService.send(attempt)
            await confirm(userID: userID, threadID: thread.thread_id)
        } catch {
            notice = "The send result is uncertain. Retry the same message to confirm it."
        }
        sending = false
    }

    @MainActor private func confirm(userID: UUID, threadID: UUID) async {
        do {
            try CreatorFriendMessageAttemptStore.clear(userID: userID, threadID: threadID)
            pending = nil
            draft = ""
            notice = nil
            let page = try await CreatorFriendsService.messages(threadID: threadID)
            messages = mergedMessages(messages, with: page.messages)
            if !hasLoadedOlder { cursor = page.nextCursor }
        } catch {
            notice = "Message sent. Reload the conversation to see the latest history."
        }
        sending = false
    }

    @MainActor private func refreshLatest() async {
        guard !loading, !sending, let thread else { return }
        do {
            let page = try await CreatorFriendsService.messages(threadID: thread.thread_id)
            messages = mergedMessages(messages, with: page.messages)
            if !hasLoadedOlder { cursor = page.nextCursor }
        } catch {
            // Keep the conversation usable; pull to refresh or retry a send for a visible error.
        }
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

    private func parsedDate(_ value: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: value) ?? ISO8601DateFormatter().date(from: value)
    }
}
