import SwiftUI
import Supabase

private enum CampaignRoomTab: String, CaseIterable {
    case brief = "Brief"
    case announcement = "Announcements"
    case main = "Main chat"

    var channel: CampaignRoomChannel? {
        switch self {
        case .brief: nil
        case .announcement: .announcement
        case .main: .main
        }
    }
}

// Gated REF-045 room preview. Brand and Creator use the same canonical room;
// announcements and main chat remain separate from private deal threads.
struct CampaignRoomView: View {
    let campaignID: UUID
    let workspaceID: UUID?
    let dealID: UUID?

    @Environment(\.colorScheme) private var colorScheme
    @State private var context: CampaignRoomContext?
    @State private var tab: CampaignRoomTab = .brief
    @State private var messages: [DealMessage] = []
    @State private var loadedChannel: CampaignRoomChannel?
    @State private var channelFailed = false
    @State private var cursor: CampaignRoomCursor?
    @State private var loading = true
    @State private var failed = false
    @State private var loadingMore = false
    @State private var sending = false
    @State private var draft = ""
    @State private var pending: CampaignRoomAttempt?
    @State private var notice: String?
    @State private var userID: UUID?
    @State private var recoveryBlocked = false
    @State private var serverReadOnly = false
    @State private var creatorReadOnly = false

    private var dark: Bool { colorScheme == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var surface: Color { dark ? CosignTheme.darkSurface : .white }
    private var canAnnounce: Bool { workspaceID != nil }
    private var readOnly: Bool {
        serverReadOnly || creatorReadOnly || context?.archived == true
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                Text(context?.title ?? "Campaign room")
                    .font(.headline).foregroundStyle(ink).lineLimit(1)
                Picker("Room section", selection: $tab) {
                    ForEach(CampaignRoomTab.allCases, id: \.self) { item in
                        Text(item.rawValue).tag(item)
                    }
                }
                .pickerStyle(.segmented)
            }
            .frame(maxWidth: 620, alignment: .leading)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 18).padding(.vertical, 13)
            .background(surface)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if loading {
                        status("Loading campaign room…")
                    } else if failed {
                        VStack(spacing: 12) {
                            status("This campaign room couldn't load.")
                            Button("Try again") { Task { await load() } }
                                .buttonStyle(.borderedProminent)
                                .tint(CosignTheme.purple)
                        }
                    } else if tab == .brief {
                        briefContent
                    } else {
                        channelContent
                    }
                }
                .frame(maxWidth: 620)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 18).padding(.vertical, 24)
            }
            .defaultScrollAnchor(.bottom)
            .background(dark ? CosignTheme.darkCanvas : Color.white)
            if !loading && !failed && (tab != .brief || pending != nil) {
                Divider()
                composer
            }
        }
        .navigationTitle("Campaign room")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .task(id: tab) {
            if !loading, let channel = tab.channel {
                await loadChannel(channel)
            }
        }
    }

    @ViewBuilder private var briefContent: some View {
        if let context {
            VStack(alignment: .leading, spacing: 20) {
                Text(context.title ?? "Campaign")
                    .font(.title2.weight(.bold)).foregroundStyle(ink)
                if let due = context.dueAt {
                    Text("Due: \(due)")
                        .font(.footnote).foregroundStyle(muted)
                }
                briefSection("Brief", value: context.brief)
                briefSection("Requirements", value: context.requirements)
                briefSection("Deliverables", value: context.deliverablesSummary)
                briefSection("Rights", value: context.rightsSummary)
                briefSection("Account requirements", value: context.accountRequirements)
                Text("Private 1:1 deal conversations are listed separately in Inbox.")
                    .font(.footnote).foregroundStyle(muted)
            }
        }
    }

    @ViewBuilder private func briefSection(_ title: String, value: String?) -> some View {
        if let value, !value.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.subheadline.weight(.bold)).foregroundStyle(ink)
                Text(value).font(.subheadline).foregroundStyle(muted)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var channelContent: some View {
        VStack(spacing: 15) {
            Text(tab == .announcement ?
                 "Updates from the Brand to everyone in this campaign." :
                 "Shared conversation with accepted Creators in this campaign.")
                .font(.footnote).foregroundStyle(muted)
                .frame(maxWidth: .infinity, alignment: .leading)
            if cursor != nil {
                Button(loadingMore ? "Loading…" : "Load older messages") {
                    Task { await loadMore() }
                }
                .disabled(loadingMore)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(CosignTheme.purple)
                .frame(minHeight: 44)
            }
            if channelFailed {
                VStack(spacing: 9) {
                    status("This channel couldn't load.")
                    Button("Try again") {
                        if let channel = tab.channel {
                            Task { await loadChannel(channel) }
                        }
                    }
                    .buttonStyle(.bordered)
                }
            } else if loadedChannel != tab.channel {
                status("Loading messages…")
            } else if messages.isEmpty {
                status(tab == .announcement ?
                       "No announcements yet." : "No messages yet.")
            }
            if loadedChannel == tab.channel {
                ForEach(Array(messages.reversed())) { message in
                    messageBubble(message)
                }
            }
        }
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
                    .font(.subheadline)
                    .foregroundStyle(message.sent_by_me ? Color.white : ink)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14).padding(.vertical, 11)
                    .background(message.sent_by_me ? CosignTheme.purple :
                        (dark ? CosignTheme.darkSurface : CosignTheme.lavenderWash),
                        in: RoundedRectangle(cornerRadius: 17))
                Text(message.sent_at)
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
                Text(notice).font(.footnote).foregroundStyle(CosignTheme.purple)
            }
            if recoveryBlocked {
                Text("A saved room message could not be restored. Reload before sending another.")
                    .font(.footnote).foregroundStyle(muted)
                Button("Reload") { Task { await load() } }
                    .buttonStyle(.bordered)
            } else if let pending {
                Text("Unconfirmed " +
                     (pending.channel == .announcement ?
                      "announcement" : "Main chat message") +
                     ": “" + pending.body + "”")
                    .font(.footnote).foregroundStyle(muted)
                Button(sending ? "Checking…" : "Retry same message") {
                    Task { await send(retry: true) }
                }
                .disabled(sending)
                .buttonStyle(.borderedProminent)
                .tint(CosignTheme.purple)
            } else if readOnly {
                Text("This campaign room is read-only.")
                    .font(.footnote).foregroundStyle(muted)
                    .frame(maxWidth: .infinity)
            } else if tab == .announcement && !canAnnounce {
                Text("Only the Brand can post announcements.")
                    .font(.footnote).foregroundStyle(muted)
                    .frame(maxWidth: .infinity)
            } else if let channel = tab.channel, loadedChannel == channel {
                HStack(alignment: .bottom, spacing: 9) {
                    TextField(channel == .announcement ?
                              "Write an announcement" : "Write a message",
                              text: $draft, axis: .vertical)
                        .lineLimit(1...4)
                        .font(.subheadline)
                        .padding(.horizontal, 14).padding(.vertical, 11)
                        .background(dark ? CosignTheme.darkSurface :
                            CosignTheme.lavenderWash,
                            in: RoundedRectangle(cornerRadius: 21))
                        .disabled(sending)
                        .accessibilityLabel(channel == .announcement ?
                                            "Announcement" : "Message")
                    Button {
                        Task { await send(retry: false) }
                    } label: {
                        Image(systemName: "arrow.up")
                            .font(.system(size: 17, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 44, height: 44)
                            .background(CosignTheme.purple, in: Circle())
                    }
                    .disabled(sending ||
                        draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityLabel("Send")
                }
            }
        }
        .frame(maxWidth: 620)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 18)
        .padding(.top, 10).padding(.bottom, 12)
        .background(surface)
    }

    @MainActor private func load() async {
        loading = true
        failed = false
        do {
            let actor = try await CosignBackend.client.auth.user()
            let loaded: CampaignRoomContext
            if let workspaceID {
                loaded = try await CampaignRoomService.brandContext(
                    campaignID: campaignID, workspaceID: workspaceID
                )
                creatorReadOnly = false
            } else if let dealID {
                let (room, stage) = try await CampaignRoomService.creatorContext(
                    campaignID: campaignID, dealID: dealID, userID: actor.id
                )
                loaded = room
                creatorReadOnly = stage == .completed || stage == .readOnlyArchive
            } else {
                throw CampaignRoomError.unavailable
            }
            userID = actor.id
            if pending == nil {
                do {
                    pending = try CampaignRoomAttemptStore.load(
                        userID: actor.id, campaignID: campaignID
                    )
                    if pending != nil {
                        notice = "An unconfirmed message is ready to retry with its original ID."
                    }
                    recoveryBlocked = false
                } catch {
                    recoveryBlocked = true
                }
            }
            context = loaded
            loading = false
            if let channel = tab.channel { await loadChannel(channel) }
        } catch {
            failed = true
            loading = false
        }
    }

    @MainActor private func loadChannel(_ channel: CampaignRoomChannel) async {
        if tab.channel == channel {
            loadedChannel = nil
            messages = []
            cursor = nil
            channelFailed = false
        }
        do {
            let page = try await CampaignRoomService.list(
                campaignID: campaignID, channel: channel
            )
            guard tab.channel == channel else { return }
            messages = page.messages
            cursor = page.nextCursor
            loadedChannel = channel
            notice = nil
        } catch {
            if tab.channel == channel {
                channelFailed = true
            }
        }
    }

    @MainActor private func loadMore() async {
        guard let channel = tab.channel, let cursor, !loadingMore else { return }
        loadingMore = true
        do {
            let page = try await CampaignRoomService.list(
                campaignID: campaignID, channel: channel, before: cursor
            )
            if tab.channel == channel {
                let seen = Set(messages.map(\.message_id))
                messages += page.messages.filter { !seen.contains($0.message_id) }
                self.cursor = page.nextCursor
            }
        } catch {
            notice = "Older messages couldn't load. Try again."
        }
        loadingMore = false
    }

    @MainActor private func send(retry: Bool) async {
        guard !sending, !recoveryBlocked, let userID else { return }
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
            do {
                try CampaignRoomAttemptStore.save(attempt, userID: userID)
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
                let recent = try await CampaignRoomService.list(
                    campaignID: campaignID, channel: attempt.channel
                )
                if let existing = recent.messages.first(where: {
                    $0.message_id == attempt.messageID
                }) {
                    guard existing.sent_by_me, existing.body == attempt.body else {
                        try? CampaignRoomAttemptStore.clear(
                            userID: userID, campaignID: campaignID
                        )
                        pending = nil
                        notice = "This message ID has a different saved message."
                        sending = false
                        return
                    }
                    await confirmSend(attempt, userID: userID)
                    return
                }
            }
            _ = try await CampaignRoomService.send(attempt)
            await confirmSend(attempt, userID: userID)
        } catch let error as PostgrestError {
            if ["22023", "23505", "42501", "28000", "55000"]
                .contains(error.code) {
                try? CampaignRoomAttemptStore.clear(
                    userID: userID, campaignID: campaignID
                )
                pending = nil
                notice = error.code == "55000" ?
                    "This campaign room is read-only." :
                    "The message was rejected. Reload before sending again."
                if error.code == "55000" { serverReadOnly = true }
            } else {
                notice = "The send result is uncertain. Retry the same message."
            }
        } catch {
            notice = "The send result is uncertain. Retry the same message."
        }
        sending = false
    }

    @MainActor private func confirmSend(
        _ attempt: CampaignRoomAttempt, userID: UUID
    ) async {
        try? CampaignRoomAttemptStore.clear(userID: userID, campaignID: campaignID)
        pending = nil
        draft = ""
        if tab.channel == attempt.channel {
            await loadChannel(attempt.channel)
            if channelFailed {
                notice = "Message sent. Reload the channel to see it."
            }
        }
        sending = false
    }
}
