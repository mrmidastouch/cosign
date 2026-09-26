import SwiftUI
import Supabase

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

private enum CreatorCircleConfirmation {
    case close(UUID)
    case leave(UUID)
    case remove(UUID, UUID)
    case transfer(UUID, UUID)
    case redact(UUID, UUID)

    var title: String {
        switch self {
        case .close: "Close this Circle? Members can read its history, but no one can post."
        case .leave: "Leave this Circle? You will need to meet the access rule to rejoin."
        case .remove: "Remove this member from the Circle?"
        case .transfer: "Transfer ownership of this Circle? You will become a member."
        case .redact: "Remove this message from the Circle?"
        }
    }

    var buttonTitle: String {
        switch self {
        case .close: "Close Circle"
        case .leave: "Leave Circle"
        case .remove: "Remove member"
        case .transfer: "Transfer ownership"
        case .redact: "Remove message"
        }
    }

    var isDestructive: Bool { true }
}

struct CreatorCirclesPanel: View {
    let initialInvitationID: UUID?
    let onInvitationLocated: ((UUID) -> Void)?

    init(
        initialInvitationID: UUID? = nil,
        onInvitationLocated: ((UUID) -> Void)? = nil
    ) {
        self.initialInvitationID = initialInvitationID
        self.onInvitationLocated = onInvitationLocated
    }

    @Environment(\.colorScheme) private var colorScheme
    @AccessibilityFocusState private var focusedInvitationID: UUID?
    @AccessibilityFocusState private var unavailableInvitationFocused: Bool
    @State private var userID: UUID?
    @State private var access: CreatorCircleAccess?
    @State private var circles: [CreatorCircle] = []
    @State private var invitations: [CreatorCircleInvitation] = []
    @State private var directoryLoading = true
    @State private var directoryFailed = false
    @State private var selectedCircleID: UUID?
    @State private var room: CreatorCircleRoom?
    @State private var channels: [CreatorCircleChannel] = []
    @State private var members: [CreatorCircleMember] = []
    @State private var selectedChannelID: UUID?
    @State private var messages: [CreatorCircleMessage] = []
    @State private var messageCursor: CreatorCircleMessageCursor?
    @State private var roomLoading = false
    @State private var roomFailed = false
    @State private var messagesLoading = false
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
    @State private var messageDraft = ""
    @State private var didLocateInitialInvitation = false

    private var dark: Bool { colorScheme == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var surface: Color { dark ? CosignTheme.darkSurface : .white }
    private var canvas: Color { dark ? CosignTheme.darkCanvas : CosignTheme.canvas }
    private var accent: Color {
        dark ? Color(red: 181.0 / 255, green: 167.0 / 255, blue: 1) : CosignTheme.purple
    }
    private var selectedCircle: CreatorCircle? {
        circles.first { $0.circle_id == selectedCircleID }
    }
    private var selectedChannel: CreatorCircleChannel? {
        channels.first { $0.channel_id == selectedChannelID }
    }
    private var role: CreatorCircleRole? { selectedCircle?.my_role }
    private var canManage: Bool { role == .owner || role == .moderator }
    private var canInvite: Bool {
        canManage || (role != nil && selectedCircle?.invite_policy == "members")
    }
    private var canPost: Bool {
        room?.state == "active" && selectedChannel?.state == "active"
            && (selectedChannel?.kind != "announcements" || canManage)
    }
    private var visibleChannels: [CreatorCircleChannel] {
        channels.filter { $0.state == "active" || canManage }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if selectedCircleID == nil { directory } else { roomContent }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task { await initialize() }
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
        .onChange(of: selectedChannelID) { oldValue, newValue in
            guard oldValue != newValue, selectedCircleID != nil, newValue != nil else { return }
            Task { await loadMessages() }
        }
        .sheet(item: $activeSheet) { item in
            switch item {
            case .create:
                createSheet
            case let .report(circleID, profileID, messageID):
                CreatorCircleReportSheet(circleID: circleID, profileID: profileID, messageID: messageID,
                    retryAvailable: pending != nil, busy: isActionLocked,
                    onRetry: { await retryPending() != nil }) {
                    category, details in
                    await submit(.action(.report, circleID: circleID, profileID: profileID,
                        messageID: messageID, category: category, details: details),
                        success: "Your private report was sent to the safety review queue.") != nil
                }
            }
        }
        .confirmationDialog(confirmation?.title ?? "Confirm Circle action",
            isPresented: Binding(
                get: { confirmation != nil },
                set: { if !$0 { confirmation = nil } }
            ), titleVisibility: .visible) {
                if let confirmation {
                    Button(confirmation.buttonTitle, role: .destructive) {
                        Task { await confirm(confirmation) }
                    }
                }
                Button("Cancel", role: .cancel) { confirmation = nil }
            }
    }

    private var directory: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("CREATOR TO CREATOR")
                        .font(.caption2.weight(.bold)).tracking(1.1).foregroundStyle(accent)
                    Text("Creator circles").font(.title2.weight(.bold)).foregroundStyle(ink)
                        .accessibilityAddTraits(.isHeader)
                }
                Spacer()
                if access?.create_unlocked == true {
                    Button { activeSheet = .create } label: {
                        Label("Create", systemImage: "plus")
                            .font(.footnote.weight(.bold)).frame(minHeight: 44)
                    }
                    .buttonStyle(.borderedProminent).tint(CosignTheme.purple)
                    .disabled(isActionLocked)
                }
            }
            Text("Small communities for sharing useful ideas, support, and progress with other Creators.")
                .font(.footnote).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)

            if let access { accessCard(access) }
            if let notice { actionNotice(notice) }
            if directoryLoading {
                loadingCard("Loading your Circle access…")
            } else if directoryFailed {
                errorCard("Circle access and invitations could not load.", retry: {
                    Task { await loadDirectory() }
                })
            } else {
                if let initialInvitationID,
                   !invitations.contains(where: { $0.invitation_id == initialInvitationID }) {
                    infoCard(title: "This invitation isn’t available right now.",
                        text: "It may have changed since you opened it. Check your current invitations below.")
                        .accessibilityElement(children: .combine)
                        .accessibilityFocused($unavailableInvitationFocused)
                        .accessibilityAddTraits(.updatesFrequently)
                }
                if !invitations.isEmpty { invitationsSection }
                if circles.isEmpty {
                    infoCard(title: "No circles to show yet.",
                        text: "Public circles appear here. A private Circle appears after its owner invites you.")
                } else {
                    VStack(spacing: 10) {
                        ForEach(Array(circles.enumerated()), id: \.element.id) { index, circle in
                            circleCard(circle, index: index)
                        }
                    }
                }
                privacyCard
            }
        }
        .padding(14)
        .background(surface, in: RoundedRectangle(cornerRadius: 18))
    }

    private var invitationsSection: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("Invitations for you").font(.headline).foregroundStyle(ink)
            ForEach(invitations) { invitation in
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .top) {
                        CircleMark(name: invitation.circle_name, tint: accent)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(invitation.circle_name).font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                                .accessibilityFocused(
                                    $focusedInvitationID, equals: invitation.invitation_id
                                )
                            Text("\(focusTitle(invitation.focus, other: nil)) · invited by @\(invitation.inviter_handle)")
                                .font(.caption).foregroundStyle(muted)
                            Text(invitation.purpose).font(.footnote).foregroundStyle(muted)
                        }
                    }
                    HStack {
                        Button("Accept") {
                            Task {
                                let result = await submit(.inviteResponse(
                                    invitationID: invitation.invitation_id, action: "accept"),
                                    success: "You joined the Circle.")
                                if let id = result?.circleID { await openCircle(id) }
                            }
                        }.buttonStyle(.borderedProminent).tint(CosignTheme.purple)
                            .disabled(isActionLocked)
                        Button("Decline", role: .cancel) {
                            Task { _ = await submit(.inviteResponse(
                                invitationID: invitation.invitation_id, action: "decline"),
                                success: "Invitation declined.") }
                        }.buttonStyle(.bordered).disabled(isActionLocked)
                        Spacer(minLength: 0)
                    }
                }
                .padding(12).background(canvas, in: RoundedRectangle(cornerRadius: 13))
                .overlay {
                    RoundedRectangle(cornerRadius: 13)
                        .strokeBorder(
                            initialInvitationID == invitation.invitation_id
                                ? accent : Color.clear,
                            lineWidth: 2
                        )
                }
                .id(invitation.invitation_id)
            }
        }
    }

    private func circleCard(_ circle: CreatorCircle, index: Int) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                CircleMark(name: circle.name, tint: circleTint(index))
                VStack(alignment: .leading, spacing: 4) {
                    Text(circle.name).font(.headline).foregroundStyle(ink)
                    Text("\(focusTitle(circle.focus, other: circle.other_focus)) · \(circle.visibility == .private ? "Private" : "Public")")
                        .font(.caption).foregroundStyle(muted)
                    Text(circle.purpose).font(.footnote).foregroundStyle(muted)
                    Text("\(circle.member_count) members\(circle.my_role.map { " · \($0.rawValue)" } ?? "")\(circle.my_state == "invited" ? " · Invitation pending" : "")")
                        .font(.caption2.weight(.medium)).foregroundStyle(muted)
                }
                Spacer(minLength: 0)
            }
            HStack {
                if circle.my_state == "member" {
                    Button("Open circle") { Task { await openCircle(circle.circle_id) } }
                        .buttonStyle(.borderedProminent).tint(CosignTheme.purple)
                } else if circle.my_state == "invited" {
                    Label("Invitation pending", systemImage: "envelope")
                        .font(.footnote.weight(.semibold)).foregroundStyle(muted)
                } else if circle.can_join {
                    Button("Join circle") {
                        Task {
                            let result = await submit(.circle(.join, circleID: circle.circle_id),
                                success: "You joined the Circle.")
                            if let id = result?.circleID { await openCircle(id) }
                        }
                    }.buttonStyle(.borderedProminent).tint(CosignTheme.purple)
                        .disabled(isActionLocked)
                } else if circle.visibility == .public {
                    Label("Unlock at 25%", systemImage: "lock.fill")
                        .font(.footnote.weight(.semibold)).foregroundStyle(muted)
                }
                Spacer()
            }
        }
        .padding(13).background(canvas, in: RoundedRectangle(cornerRadius: 14))
    }

    private var privacyCard: some View {
        VStack(alignment: .leading, spacing: 5) {
            Label("Safety and privacy", systemImage: "hand.raised.fill")
                .font(.subheadline.weight(.semibold)).foregroundStyle(ink)
            Text("Private circles are invitation-only. Invitations require an accepted, unblocked friendship. Circle messages stay inside their Circle. You can report a member or message for staff review.")
                .font(.caption).foregroundStyle(muted)
            Text("Push delivery is not connected.").font(.caption2).foregroundStyle(muted)
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(12)
        .background(canvas, in: RoundedRectangle(cornerRadius: 13))
    }

    private var roomContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            Button { selectedCircleID = nil; room = nil } label: {
                Label("All circles", systemImage: "chevron.left")
                    .font(.footnote.weight(.semibold))
            }.buttonStyle(.plain).foregroundStyle(accent).frame(minHeight: 44, alignment: .leading)
            if roomLoading {
                loadingCard("Loading Circle room…")
            } else if roomFailed || room == nil {
                errorCard("This Circle room could not load.", retry: {
                    if let selectedCircleID { Task { await loadRoom(selectedCircleID) } }
                })
            } else if let room {
                HStack(alignment: .top, spacing: 11) {
                    CircleMark(name: room.name, tint: accent, size: 48)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(room.name).font(.title3.weight(.bold)).foregroundStyle(ink)
                        Text("\(focusTitle(room.focus, other: room.other_focus)) · \(room.member_count) members · \(room.visibility == .private ? "Private" : "Public")")
                            .font(.caption).foregroundStyle(muted)
                        Text(room.purpose).font(.footnote).foregroundStyle(muted)
                    }
                }
                if room.state == "closed" {
                    Label("This Circle is closed. You can read its history, but no one can post.", systemImage: "lock.fill")
                        .font(.footnote).foregroundStyle(muted).padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(canvas, in: RoundedRectangle(cornerRadius: 12))
                }
                if let notice { actionNotice(notice) }
                if visibleChannels.isEmpty {
                    errorCard("No Circle channels are available.", retry: {
                        Task { await loadRoom(room.circle_id) }
                    })
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 7) {
                            ForEach(visibleChannels) { channel in
                                Button(channel.title) { selectedChannelID = channel.channel_id }
                                    .buttonStyle(.bordered)
                                    .tint(selectedChannelID == channel.channel_id ? CosignTheme.purple : .gray)
                                    .accessibilityAddTraits(selectedChannelID == channel.channel_id ? .isSelected : [])
                            }
                        }
                    }
                    messagePanel(room)
                    if canManage && room.state == "active" { channelControls(room) }
                    if canInvite && room.state == "active" { inviteControl(room) }
                    membersPanel(room)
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
        }
        .padding(14)
        .background(surface, in: RoundedRectangle(cornerRadius: 18))
    }

    @ViewBuilder private func messagePanel(_ room: CreatorCircleRoom) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if let selectedChannel {
                Text(selectedChannel.title).font(.headline).foregroundStyle(ink)
            }
            if messagesLoading {
                loadingCard("Loading messages…")
            } else if messagesFailed {
                errorCard("Messages could not load.", retry: { Task { await loadMessages() } })
            } else if messages.isEmpty {
                infoCard(title: "This section is ready.", text: "Start a useful conversation with the Circle.")
            } else {
                if messageCursor != nil {
                    Button(loadingOlder ? "Loading older messages…" : olderFailed ? "Try loading older messages" : "Load older messages") {
                        Task { await loadOlderMessages() }
                    }
                    .font(.footnote.weight(.semibold)).disabled(loadingOlder || isActionLocked)
                }
                ForEach(messages) { message in
                    messageCard(message, circle: room)
                }
            }
            if canPost, let selectedChannel {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Message in \(selectedChannel.title)").font(.caption.weight(.semibold)).foregroundStyle(muted)
                    HStack(alignment: .bottom, spacing: 8) {
                        TextField("Write a message…", text: $messageDraft, axis: .vertical)
                            .lineLimit(1...4).textFieldStyle(.roundedBorder)
                            .disabled(isActionLocked).accessibilityLabel("Circle message")
                        Button(busy && pending?.operation == .sendMessage ? "Sending…" : "Send") {
                            let body = messageDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard let channel = selectedChannelID, !body.isEmpty else { return }
                            Task {
                                if await submit(.message(circleID: room.circle_id, channelID: channel, body: body),
                                    success: "Message sent.") != nil {
                                    messageDraft = ""
                                }
                            }
                        }
                        .buttonStyle(.borderedProminent).tint(CosignTheme.purple)
                        .disabled(isActionLocked || messageDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                    Text("Keep messages respectful. Limit 1,200 characters.")
                        .font(.caption2).foregroundStyle(muted)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12).background(canvas, in: RoundedRectangle(cornerRadius: 14))
    }

    private func messageCard(_ message: CreatorCircleMessage, circle: CreatorCircleRoom) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(message.display_name).font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                Text("@\(message.handle)").font(.caption).foregroundStyle(muted)
                Spacer(minLength: 0)
                if !message.is_redacted {
                    Menu {
                        Button("Report message", systemImage: "flag") {
                            activeSheet = .report(circleID: circle.circle_id, profileID: nil, messageID: message.message_id)
                        }
                        if canManage {
                            Button("Remove message", systemImage: "trash", role: .destructive) {
                                confirmation = .redact(circle.circle_id, message.message_id)
                            }
                        }
                    } label: {
                        Image(systemName: "ellipsis").frame(width: 44, height: 44)
                    }.accessibilityLabel("Message actions")
                }
            }
            Text(message.body).font(.body).foregroundStyle(ink).textSelection(.enabled)
            Text(Self.timestamp(message.sent_at)).font(.caption2).foregroundStyle(muted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(11).background(surface, in: RoundedRectangle(cornerRadius: 12))
    }

    private func channelControls(_ room: CreatorCircleRoom) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("Channel management").font(.headline).foregroundStyle(ink)
            HStack {
                TextField("New channel name", text: $channelName)
                    .textFieldStyle(.roundedBorder).textInputAutocapitalization(.words)
                Button("Add") {
                    let name = channelName.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard (2...32).contains(name.count) else { return }
                    Task {
                        if await submit(.channel(circleID: room.circle_id, name: name), success: "Channel created.") != nil {
                            channelName = ""
                        }
                    }
                }.buttonStyle(.bordered).disabled(isActionLocked || channels.count >= 20
                    || channelName.trimmingCharacters(in: .whitespacesAndNewlines).count < 2)
            }
            if selectedChannel?.kind == "custom", selectedChannel?.state == "active" {
                Button("Archive channel", role: .destructive) {
                    guard let channelID = selectedChannelID else { return }
                    Task {
                        _ = await submit(.action(.archiveChannel, circleID: room.circle_id,
                            channelID: channelID), success: "Channel archived.")
                    }
                }.disabled(isActionLocked)
            }
        }
        .padding(12).background(canvas, in: RoundedRectangle(cornerRadius: 14))
    }

    private func inviteControl(_ room: CreatorCircleRoom) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Invite an accepted friend").font(.headline).foregroundStyle(ink)
            HStack {
                TextField("@username", text: $inviteHandle)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .textFieldStyle(.roundedBorder).accessibilityLabel("Friend's Cosign username")
                Button("Invite") { Task { await inviteFriend(room) } }
                    .buttonStyle(.bordered).disabled(isActionLocked || inviteHandle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            Text("Invitations go only to accepted Cosign friends.").font(.caption).foregroundStyle(muted)
            if let inviteNotice { Text(inviteNotice).font(.caption).foregroundStyle(muted).accessibilityAddTraits(.updatesFrequently) }
        }
        .padding(12).background(canvas, in: RoundedRectangle(cornerRadius: 14))
    }

    private func membersPanel(_ room: CreatorCircleRoom) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("Members").font(.headline).foregroundStyle(ink)
                Text("\(room.member_count)").font(.caption).foregroundStyle(muted)
                Spacer()
                Button("Refresh") { Task { await loadRoom(room.circle_id) } }
                    .font(.caption.weight(.semibold)).disabled(isActionLocked)
            }
            ForEach(members) { member in
                VStack(alignment: .leading, spacing: 7) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(member.display_name).font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                            Text("@\(member.handle) · \(member.role.rawValue)").font(.caption).foregroundStyle(muted)
                        }
                        Spacer()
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
                        }.accessibilityLabel("Actions for @\(member.handle)")
                    }
                    Divider()
                }
            }
        }
        .padding(12).background(canvas, in: RoundedRectangle(cornerRadius: 14))
    }

    private var createSheet: some View {
        NavigationStack {
            Form {
                Section("Circle") {
                    TextField("Circle name", text: $circleName).textInputAutocapitalization(.words)
                        .accessibilityLabel("Circle name")
                    Picker("Focus", selection: $circleFocus) {
                        ForEach(CreatorCircleFocus.allCases) { focus in Text(focus.title).tag(focus) }
                    }
                    if circleFocus == .other {
                        TextField("Describe the focus", text: $otherFocus)
                            .textInputAutocapitalization(.sentences)
                    }
                    TextField("What will members learn or do together?", text: $circlePurpose, axis: .vertical)
                        .lineLimit(3...6).accessibilityLabel("Circle purpose")
                }
                Section("Privacy") {
                    Picker("Who can join?", selection: $visibility) {
                        Text("Public — eligible Creators can join").tag(CreatorCircleVisibility.public)
                        Text("Private — invitation only").tag(CreatorCircleVisibility.private)
                    }
                    Picker("Who can invite friends?", selection: $invitePolicy) {
                        Text("Owner and moderators").tag("managers_only")
                        Text("Any Circle member").tag("members")
                    }
                }
                Section("Preview") {
                    Text(circleName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Your circle name" : circleName)
                        .font(.headline)
                    Text("\(circleFocus.title)\(circleFocus == .other && !otherFocus.isEmpty ? " · \(otherFocus)" : "") · \(visibility == .private ? "Private · invitation only" : "Public")")
                        .font(.caption).foregroundStyle(muted)
                    Text(circlePurpose.isEmpty ? "Your Circle purpose will appear here." : circlePurpose)
                        .font(.footnote)
                }
            }
            .navigationTitle("Create a circle")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { activeSheet = nil }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(busy ? "Creating…" : "Create") {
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
                    .disabled(isActionLocked || !(3...48).contains(circleName.trimmingCharacters(in: .whitespacesAndNewlines).count)
                        || !(1...240).contains(circlePurpose.trimmingCharacters(in: .whitespacesAndNewlines).count)
                        || (circleFocus == .other && !(2...60).contains(otherFocus.trimmingCharacters(in: .whitespacesAndNewlines).count)))
                }
            }
        }
        .presentationDetents([.large])
    }

    private var isActionLocked: Bool { busy || pending != nil }

    private func accessCard(_ value: CreatorCircleAccess) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("Rank access").font(.subheadline.weight(.semibold)).foregroundStyle(ink)
            if value.configuration_available, value.milestones_total > 0 {
                ProgressView(value: Double(value.milestones_completed), total: Double(value.milestones_total))
                    .tint(CosignTheme.purple)
                Text("\(value.milestones_completed) of \(value.milestones_total) rank milestones completed")
                    .font(.caption).foregroundStyle(muted)
                Text("Join at 25% · Create at 50% of configured rank milestones")
                    .font(.caption2).foregroundStyle(muted)
            } else {
                Text("Circle access is unavailable while rank rules are being configured.")
                    .font(.footnote).foregroundStyle(muted)
            }
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(canvas, in: RoundedRectangle(cornerRadius: 13))
    }

    @ViewBuilder private func actionNotice(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(message).font(.footnote).foregroundStyle(actionFailed ? .red : ink)
                .frame(maxWidth: .infinity, alignment: .leading)
            if pending != nil {
                HStack {
                    Button(busy ? "Checking…" : "Retry same action") {
                        Task { _ = await retryPending() }
                    }
                    .buttonStyle(.borderedProminent).tint(CosignTheme.purple).disabled(busy)
                    Text("The saved request ID keeps this retry safe.")
                        .font(.caption2).foregroundStyle(muted)
                }
            }
        }
        .padding(11).background(actionFailed ? Color.red.opacity(0.08) : canvas,
                                in: RoundedRectangle(cornerRadius: 12))
        .accessibilityElement(children: .contain)
    }

    private func loadingCard(_ title: String) -> some View {
        HStack(spacing: 9) { ProgressView(); Text(title).font(.footnote).foregroundStyle(muted) }
            .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
            .padding(.horizontal, 12).background(canvas, in: RoundedRectangle(cornerRadius: 12))
    }

    private func errorCard(_ title: String, retry: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.footnote).foregroundStyle(ink)
            Button("Try again", action: retry).font(.footnote.weight(.semibold))
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(12)
        .background(Color.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
    }

    private func infoCard(title: String, text: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(ink)
            Text(text).font(.footnote).foregroundStyle(muted)
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(12)
        .background(canvas, in: RoundedRectangle(cornerRadius: 12))
    }

    private func initialize() async {
        do {
            let client = try CosignBackend.client
            userID = try await client.auth.user().id
            if let userID, let saved = try CreatorCircleActionAttemptStore.load(userID: userID) {
                pending = saved
                notice = "A previous Circle action may have reached Cosign. Retry the same action to confirm it."
                actionFailed = true
            }
            await loadDirectory()
        } catch {
            directoryLoading = false
            directoryFailed = true
        }
    }

    private func loadDirectory() async {
        directoryLoading = true
        directoryFailed = false
        do {
            async let nextAccess = CreatorCirclesService.access()
            async let nextCircles = CreatorCirclesService.directory()
            async let nextInvitations = CreatorCirclesService.invitations()
            let (a, c, i) = try await (nextAccess, nextCircles, nextInvitations)
            access = a; circles = c; invitations = i
        } catch {
            directoryFailed = true
        }
        directoryLoading = false
    }

    private func openCircle(_ circleID: UUID) async {
        if selectedCircleID != circleID {
            room = nil; channels = []; members = []; selectedChannelID = nil
            messages = []; messageCursor = nil
        }
        selectedCircleID = circleID
        await loadRoom(circleID)
    }

    private func loadRoom(_ circleID: UUID) async {
        roomLoading = true; roomFailed = false
        let previousChannelID = selectedChannelID
        do {
            async let nextRoom = CreatorCirclesService.room(circleID)
            async let nextChannels = CreatorCirclesService.channels(circleID)
            async let nextMembers = CreatorCirclesService.members(circleID)
            let (r, c, m) = try await (nextRoom, nextChannels, nextMembers)
            guard r.circle_id == circleID else { throw CreatorCircleServiceError.invalidResult }
            room = r; channels = c; members = m
            if !c.contains(where: { $0.channel_id == selectedChannelID && $0.state == "active" }) {
                selectedChannelID = c.first(where: { $0.kind == "main" && $0.state == "active" })?.channel_id
                    ?? c.first(where: { $0.state == "active" })?.channel_id
            }
            roomFailed = false
            if selectedChannelID == previousChannelID, selectedChannelID != nil {
                await loadMessages()
            }
        } catch {
            roomFailed = true
        }
        roomLoading = false
    }

    private func loadMessages() async {
        guard let circleID = selectedCircleID, let channelID = selectedChannelID else { return }
        messagesLoading = true; messagesFailed = false; olderFailed = false
        do {
            let page = try await CreatorCirclesService.messages(circleID: circleID, channelID: channelID)
            messages = Array(page.messages.reversed())
            messageCursor = page.nextCursor
        } catch { messagesFailed = true }
        messagesLoading = false
    }

    private func loadOlderMessages() async {
        guard let circleID = selectedCircleID, let channelID = selectedChannelID,
              let cursor = messageCursor, !loadingOlder else { return }
        loadingOlder = true; olderFailed = false
        do {
            let page = try await CreatorCirclesService.messages(circleID: circleID,
                channelID: channelID, before: cursor)
            let known = Set(messages.map(\.message_id))
            messages = page.messages.reversed().filter { !known.contains($0.message_id) } + messages
            messageCursor = page.nextCursor
        } catch { olderFailed = true }
        loadingOlder = false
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
        } catch {
            notice = "This device could not securely save the retry details, so the action was not sent."
            actionFailed = true
            return nil
        }
        return await dispatch(userID: userID, attempt: newAttempt, success: success)
    }

    private func retryPending() async -> CreatorCircleActionResult? {
        guard !busy, let userID, let pending else { return nil }
        busy = true
        defer { busy = false }
        return await dispatch(userID: userID, attempt: pending,
            success: "The saved Circle action was confirmed.")
    }

    private func dispatch(
        userID: UUID,
        attempt: CreatorCircleActionAttempt,
        success: String
    ) async -> CreatorCircleActionResult? {
        do {
            let result = try await CreatorCirclesService.perform(attempt)
            try? CreatorCircleActionAttemptStore.clear(userID: userID)
            pending = nil; notice = success; actionFailed = false
            await loadDirectory()
            if let selectedCircleID { await loadRoom(selectedCircleID) }
            return result
        } catch {
            if Self.isDefinitivelyRejected(error) {
                try? CreatorCircleActionAttemptStore.clear(userID: userID)
                pending = nil
                notice = Self.safeError(error)
                actionFailed = true
            } else {
                notice = "Cosign could not confirm this action. Retry the same saved action to check whether it went through."
                actionFailed = true
            }
            return nil
        }
    }

    private func inviteFriend(_ room: CreatorCircleRoom) async {
        guard !isActionLocked else { return }
        inviteNotice = nil
        do {
            let found = try await CreatorFriendsService.search(inviteHandle)
            guard let friend = found.first, friend.friendship_state == "friends" else {
                inviteNotice = "Circle invitations go to accepted Cosign friends. Connect in Friends first."
                return
            }
            if await submit(.relation(.invite, circleID: room.circle_id, profileID: friend.profile_id),
                success: "Invitation sent to @\(friend.handle).") != nil {
                inviteHandle = ""
            }
        } catch {
            inviteNotice = "That Creator could not be checked. Try again."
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
        case let .redact(circleID, messageID):
            attempt = .action(.redactMessage, circleID: circleID, messageID: messageID,
                reason: "circle_moderation")
            success = "Message removed."
        }
        let result = await submit(attempt, success: success)
        if result != nil {
            switch action {
            case .close, .leave: selectedCircleID = nil; room = nil
            case .remove, .transfer, .redact: break
            }
        }
    }

    private static func isDefinitivelyRejected(_ error: Error) -> Bool {
        if let error = error as? CreatorCircleServiceError, case .invalidCommand = error { return true }
        guard let error = error as? PostgrestError else { return false }
        return ["22023", "23505", "23514", "42501", "54000", "55000", "P0001", "28000"]
            .contains(error.code)
    }

    private static func safeError(_ error: Error) -> String {
        guard let error = error as? PostgrestError else {
            return "This action was rejected. Check your access and try again."
        }
        return switch error.code {
        case "42501": "This action is not available for your rank or Circle membership."
        case "23505": "A Circle with that detail already exists. Refresh and try again."
        case "22023", "23514": "Check the Circle details and try again."
        case "55000": "Circle access is not available while rank rules are being configured."
        case "54000": "This Circle has reached its current limit."
        default: "This action was rejected. Check your access and try again."
        }
    }

    private func focusTitle(_ focus: CreatorCircleFocus, other: String?) -> String {
        focus == .other ? (other ?? "Other") : focus.title
    }

    private func circleTint(_ index: Int) -> Color {
        [CosignTheme.purple, Color(red: 0.12, green: 0.50, blue: 0.49),
         Color(red: 0.73, green: 0.36, blue: 0.22), Color(red: 0.35, green: 0.48, blue: 0.31)][index % 4]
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
    var body: some View {
        Text(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(1).uppercased())
            .font(.system(size: size * 0.4, weight: .bold))
            .foregroundStyle(.white).frame(width: size, height: size)
            .background(tint, in: RoundedRectangle(cornerRadius: size * 0.3))
            .accessibilityHidden(true)
    }
}

private struct CreatorCircleReportSheet: View {
    let circleID: UUID
    let profileID: UUID?
    let messageID: UUID?
    let retryAvailable: Bool
    let busy: Bool
    let onRetry: () async -> Bool
    let onSubmit: (String, String) async -> Bool
    @Environment(\.dismiss) private var dismiss
    @State private var category = "harassment"
    @State private var details = ""
    @State private var sending = false
    @State private var error: String?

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
                }
                Section("Details") {
                    TextField("What happened?", text: $details, axis: .vertical)
                        .lineLimit(3...7).accessibilityLabel("Private report details")
                    Text("Your report goes to the Cosign safety review queue. Do not include passwords or payment information.")
                        .font(.caption).foregroundStyle(.secondary)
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
                if let error { Text(error).font(.footnote).foregroundStyle(.red) }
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
                    .disabled(sending || details.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        || details.unicodeScalars.count > 1200 || retryAvailable || busy)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
