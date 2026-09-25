import SwiftUI
import Supabase

// Unrouted Creator and Brand preview until migration twenty-seven and real
// account tests are hosted. Both parties use the same canonical deal thread.
struct DealConversationView: View {
    let dealID: UUID
    let counterpartyName: String
    let campaignTitle: String
    let deliverablesRole: DealDeliverableActorRole?

    @Environment(\.colorScheme) private var colorScheme
    @State private var messages: [DealMessage] = []
    @State private var cursor: DealMessageCursor?
    @State private var stage: CosignDealStage?
    @State private var loading = true
    @State private var failed = false
    @State private var loadingMore = false
    @State private var moreFailed = false
    @State private var sending = false
    @State private var draft = ""
    @State private var pending: DealMessageAttempt?
    @State private var notice: String?
    @State private var userID: UUID?
    @State private var recoveryBlocked = false

    private var dark: Bool { colorScheme == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var surface: Color { dark ? CosignTheme.darkSurface : .white }
    private var readOnly: Bool {
        stage == .completed || stage == .readOnlyArchive
    }
    private var deliverablesReady: Bool {
        guard let deliverablesRole else { return false }
        return DealDeliverablesView.isEnabled(for: deliverablesRole)
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 3) {
                Text(counterpartyName).font(.headline).foregroundStyle(ink)
                Text(campaignTitle)
                    .font(.caption).foregroundStyle(muted).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20).padding(.vertical, 12)
            .background(surface)
            Divider()
            ScrollView {
                VStack(spacing: 18) {
                    if loading {
                        status("Loading conversation…")
                    } else if failed {
                        VStack(spacing: 12) {
                            status("This conversation couldn't load.")
                            Button("Try again") { Task { await refresh() } }
                                .buttonStyle(.borderedProminent)
                                .tint(CosignTheme.purple)
                        }
                    } else {
                        if cursor != nil {
                            Button(loadingMore ? "Loading…" :
                                   moreFailed ? "Retry older messages" : "Load older messages") {
                                Task { await loadMore() }
                            }
                            .disabled(loadingMore)
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(CosignTheme.purple)
                            .frame(minHeight: 44)
                        }
                        if messages.isEmpty {
                            status("This conversation is ready. Keep contract changes in a formal contract version.")
                        }
                        ForEach(Array(messages.reversed())) { message in
                            messageBubble(message)
                        }
                    }
                }
                .frame(maxWidth: 620)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 18).padding(.vertical, 24)
            }
            .defaultScrollAnchor(.bottom)
            .background(dark ? CosignTheme.darkCanvas : Color.white)
            if !loading && !failed {
                Divider()
                composer
            }
        }
        .navigationTitle("Conversation")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if deliverablesReady, let role = deliverablesRole {
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink {
                        DealDeliverablesView(dealID: dealID, role: role, standalone: true)
                    } label: {
                        Image(systemName: "checklist")
                    }
                    .accessibilityLabel("Deliverables")
                }
            }
        }
        .task { await refresh() }
    }

    private func status(_ text: String) -> some View {
        Text(text)
            .font(.subheadline).foregroundStyle(muted)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity, minHeight: 135)
    }

    private func messageBubble(_ message: DealMessage) -> some View {
        HStack {
            if message.sent_by_me { Spacer(minLength: 45) }
            VStack(alignment: .leading, spacing: 5) {
                Text(message.sent_by_me ? "You" :
                     message.sender_role == .brand ? "Brand" : "Creator")
                    .font(.caption2).foregroundStyle(muted)
                Text(message.body)
                    .font(.subheadline).foregroundStyle(
                        message.sent_by_me ? Color.white : ink
                    )
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14).padding(.vertical, 11)
                    .background(message.sent_by_me ? CosignTheme.purple :
                        (dark ? CosignTheme.darkSurface : CosignTheme.lavenderWash),
                        in: RoundedRectangle(cornerRadius: 17))
                Text(dateLabel(message.sent_at))
                    .font(.caption2).foregroundStyle(muted)
            }
            .frame(maxWidth: 420, alignment: .leading)
            if !message.sent_by_me { Spacer(minLength: 45) }
        }
        .accessibilityElement(children: .combine)
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 9) {
            if let notice {
                Text(notice).font(.footnote)
                    .foregroundStyle(CosignTheme.purple)
                    .accessibilityAddTraits(.updatesFrequently)
            }
            if recoveryBlocked {
                VStack(spacing: 8) {
                    Text("A saved message retry could not be restored. Reload before sending another message.")
                        .font(.footnote).foregroundStyle(muted)
                    Button("Reload") { Task { await refresh() } }
                        .buttonStyle(.bordered)
                }
                .frame(maxWidth: .infinity)
            } else if readOnly && pending == nil {
                Text("This conversation is read-only.")
                    .font(.footnote).foregroundStyle(muted)
                    .frame(maxWidth: .infinity)
            } else {
                HStack(alignment: .bottom, spacing: 9) {
                    TextField("Write a message", text: $draft, axis: .vertical)
                        .lineLimit(1...4)
                        .font(.subheadline)
                        .padding(.horizontal, 14).padding(.vertical, 11)
                        .background(dark ? CosignTheme.darkSurface :
                            CosignTheme.lavenderWash,
                            in: RoundedRectangle(cornerRadius: 21))
                        .disabled(sending || pending != nil)
                        .accessibilityLabel("Message")
                    Button {
                        Task { await send(retry: pending != nil) }
                    } label: {
                        Image(systemName: pending == nil ? "arrow.up" : "arrow.clockwise")
                            .font(.system(size: 17, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 44, height: 44)
                            .background(CosignTheme.purple, in: Circle())
                    }
                    .disabled(sending || (pending == nil &&
                        draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
                    .accessibilityLabel(pending == nil ? "Send message" :
                        "Retry same message")
                }
            }
        }
        .frame(maxWidth: 620)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 18)
        .padding(.top, 10).padding(.bottom, 12)
        .background(surface)
    }

    @MainActor private func refresh() async {
        loading = true
        failed = false
        do {
            let actor = try await CosignBackend.client.auth.user()
            async let page = DealMessagesService.list(dealID: dealID)
            async let currentStage = DealMessagesService.stage(dealID: dealID)
            let (result, resolvedStage) = try await (page, currentStage)
            userID = actor.id
            if pending == nil {
                do {
                    pending = try DealMessageAttemptStore.load(
                        userID: actor.id, dealID: dealID
                    )
                    if let pending {
                        draft = pending.body
                        notice = "An unconfirmed message is ready to retry with its original ID."
                    }
                    recoveryBlocked = false
                } catch {
                    recoveryBlocked = true
                }
            }
            messages = result.messages
            cursor = result.nextCursor
            stage = resolvedStage
            loading = false
        } catch {
            failed = true
            loading = false
        }
    }

    @MainActor private func loadMore() async {
        guard let cursor, !loadingMore else { return }
        loadingMore = true
        moreFailed = false
        do {
            let page = try await DealMessagesService.list(
                dealID: dealID, before: cursor
            )
            let seen = Set(messages.map(\.message_id))
            messages += page.messages.filter { !seen.contains($0.message_id) }
            self.cursor = page.nextCursor
        } catch { moreFailed = true }
        loadingMore = false
    }

    @MainActor private func send(retry: Bool) async {
        guard !sending, !recoveryBlocked, let userID else { return }
        let attempt: DealMessageAttempt
        if retry {
            guard let pending else { return }
            attempt = pending
        } else {
            guard pending == nil, !readOnly else { return }
            let body = draft.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !body.isEmpty, draft.unicodeScalars.count <= 4000 else {
                notice = "Write a message of 1–4000 characters."
                return
            }
            attempt = DealMessageAttempt(dealID: dealID, messageID: UUID(), body: body)
            do {
                try DealMessageAttemptStore.save(attempt, userID: userID)
            } catch {
                notice = "The message couldn't be secured for retry. Try again."
                return
            }
            pending = attempt
        }
        sending = true
        notice = nil
        do {
            if retry {
                let recent = try await DealMessagesService.list(dealID: dealID)
                if let existing = recent.messages.first(where: {
                    $0.message_id == attempt.messageID
                }) {
                    guard existing.sent_by_me, existing.body == attempt.body else {
                        try? DealMessageAttemptStore.clear(
                            userID: userID, dealID: dealID)
                        pending = nil
                        notice = "This message ID has a different saved message."
                        sending = false
                        return
                    }
                    await confirmSend(userID: userID)
                    return
                }
            }
            _ = try await DealMessagesService.send(attempt)
            await confirmSend(userID: userID)
        } catch let error as PostgrestError {
            if ["22023", "23505", "42501", "28000", "55000"]
                .contains(error.code) {
                try? DealMessageAttemptStore.clear(userID: userID, dealID: dealID)
                pending = nil
                notice = error.code == "55000" ?
                    "This conversation is read-only." :
                    "The message was rejected. Reload before sending again."
                if error.code == "55000" { stage = .readOnlyArchive }
            } else {
                notice = "The send result is uncertain. Retry the same message."
            }
        } catch {
            notice = "The send result is uncertain. Retry the same message."
        }
        sending = false
    }

    @MainActor private func confirmSend(userID: UUID) async {
        try? DealMessageAttemptStore.clear(userID: userID, dealID: dealID)
        pending = nil
        draft = ""
        do {
            let page = try await DealMessagesService.list(dealID: dealID)
            messages = page.messages
            cursor = page.nextCursor
        } catch {
            notice = "Message sent. Reload the conversation to see it."
        }
        sending = false
    }

    private func dateLabel(_ value: String) -> String {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let date = fractional.date(from: value) ??
            ISO8601DateFormatter().date(from: value)
        return date?.formatted(date: .abbreviated, time: .shortened) ?? value
    }
}
