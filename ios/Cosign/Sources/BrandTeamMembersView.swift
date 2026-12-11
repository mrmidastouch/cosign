import SwiftUI
import Security

private struct BrandTeamInviteAttempt: Codable, Equatable {
    let workspaceID: UUID
    let actorUserID: UUID
    let email: String
    let requestID: UUID
}

private enum BrandTeamInviteAttemptStoreError: Error {
    case unavailable(OSStatus)
    case invalidSavedAttempt
}

// Keep only an uncertain owner/workspace invitation retry in device-only Keychain.
private enum BrandTeamInviteAttemptStore {
    private static let service = "com.cosign.brand-team-invite-attempt"

    private static func query(workspaceID: UUID, actorUserID: UUID) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: "\(workspaceID.uuidString.lowercased()):\(actorUserID.uuidString.lowercased())"]
    }

    static func load(workspaceID: UUID, actorUserID: UUID) throws -> BrandTeamInviteAttempt? {
        var request = query(workspaceID: workspaceID, actorUserID: actorUserID)
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else {
            throw BrandTeamInviteAttemptStoreError.unavailable(status)
        }
        guard let data = item as? Data,
              let attempt = try? JSONDecoder().decode(BrandTeamInviteAttempt.self, from: data),
              attempt.workspaceID == workspaceID,
              attempt.actorUserID == actorUserID,
              attempt.email == attempt.email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              attempt.requestID != UUID(uuidString: "00000000-0000-0000-0000-000000000000"),
              BrandTeamMemberInvitationResult.isValidEmail(attempt.email) else {
            throw BrandTeamInviteAttemptStoreError.invalidSavedAttempt
        }
        return attempt
    }

    static func save(_ attempt: BrandTeamInviteAttempt) throws {
        guard attempt.email == attempt.email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              BrandTeamMemberInvitationResult.isValidEmail(attempt.email),
              attempt.requestID != UUID(uuidString: "00000000-0000-0000-0000-000000000000") else {
            throw BrandTeamInviteAttemptStoreError.invalidSavedAttempt
        }
        if let saved = try load(workspaceID: attempt.workspaceID, actorUserID: attempt.actorUserID) {
            guard saved == attempt else { throw BrandTeamInviteAttemptStoreError.invalidSavedAttempt }
            return
        }
        let base = query(workspaceID: attempt.workspaceID, actorUserID: attempt.actorUserID)
        var add = base
        add[kSecValueData as String] = try JSONEncoder().encode(attempt)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(add as CFDictionary, nil)
        if status == errSecDuplicateItem {
            guard try load(workspaceID: attempt.workspaceID, actorUserID: attempt.actorUserID) == attempt else {
                throw BrandTeamInviteAttemptStoreError.invalidSavedAttempt
            }
            return
        }
        guard status == errSecSuccess else { throw BrandTeamInviteAttemptStoreError.unavailable(status) }
    }

    static func clear(workspaceID: UUID, actorUserID: UUID, requestID: UUID) throws {
        guard let saved = try load(workspaceID: workspaceID, actorUserID: actorUserID) else { return }
        guard saved.requestID == requestID else { throw BrandTeamInviteAttemptStoreError.invalidSavedAttempt }
        let status = SecItemDelete(query(workspaceID: workspaceID, actorUserID: actorUserID) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw BrandTeamInviteAttemptStoreError.unavailable(status)
        }
    }
}

private struct BrandWorkspaceOwnershipTransferAttempt: Codable, Equatable {
    let workspaceID: UUID
    let actorUserID: UUID
    let targetUserID: UUID
    let expectedMemberVersion: Int64
    let requestID: UUID
}

private enum BrandWorkspaceOwnershipTransferAttemptStore {
    private static let service = "com.cosign.brand-workspace-transfer-attempt"

    private static func query(workspaceID: UUID, actorUserID: UUID) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: "\(workspaceID.uuidString.lowercased()):\(actorUserID.uuidString.lowercased())"]
    }

    static func load(workspaceID: UUID, actorUserID: UUID) throws -> BrandWorkspaceOwnershipTransferAttempt? {
        var request = query(workspaceID: workspaceID, actorUserID: actorUserID)
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess,
              let data = item as? Data,
              let attempt = try? JSONDecoder().decode(BrandWorkspaceOwnershipTransferAttempt.self, from: data),
              attempt.workspaceID == workspaceID,
              attempt.actorUserID == actorUserID,
              attempt.targetUserID != actorUserID,
              attempt.expectedMemberVersion > 0,
              attempt.requestID != UUID(uuidString: "00000000-0000-0000-0000-000000000000") else {
            throw BrandTeamMembersError.invalidRequest
        }
        return attempt
    }

    static func save(_ attempt: BrandWorkspaceOwnershipTransferAttempt) throws {
        guard attempt.targetUserID != attempt.actorUserID,
              attempt.expectedMemberVersion > 0 else {
            throw BrandTeamMembersError.invalidRequest
        }
        if let saved = try load(workspaceID: attempt.workspaceID, actorUserID: attempt.actorUserID) {
            guard saved.targetUserID == attempt.targetUserID,
                  saved.requestID == attempt.requestID else {
                throw BrandTeamMembersError.transferRequestConflict
            }
            var update: [String: Any] = [:]
            update[kSecValueData as String] = try JSONEncoder().encode(attempt)
            let status = SecItemUpdate(
                query(workspaceID: attempt.workspaceID, actorUserID: attempt.actorUserID) as CFDictionary,
                update as CFDictionary
            )
            guard status == errSecSuccess else { throw BrandTeamMembersError.unavailable }
            return
        }
        var add = query(workspaceID: attempt.workspaceID, actorUserID: attempt.actorUserID)
        add[kSecValueData as String] = try JSONEncoder().encode(attempt)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(add as CFDictionary, nil)
        guard status == errSecSuccess else { throw BrandTeamMembersError.unavailable }
    }

    static func clear(workspaceID: UUID, actorUserID: UUID, requestID: UUID) throws {
        guard let saved = try load(workspaceID: workspaceID, actorUserID: actorUserID) else { return }
        guard saved.requestID == requestID else { throw BrandTeamMembersError.transferRequestConflict }
        let status = SecItemDelete(query(workspaceID: workspaceID, actorUserID: actorUserID) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw BrandTeamMembersError.unavailable
        }
    }
}

private enum BrandTeamActionKind {
    case cancelInvitation
    case removeMember
    case setRole(String)
    case transferOwnership
}

private struct BrandTeamActionConfirmation: Identifiable {
    let entry: BrandTeamMemberEntry
    let kind: BrandTeamActionKind

    var id: String { "\(entry.entry_type.rawValue):\(entry.entry_id.uuidString):\(actionName)" }
    var actionName: String {
        switch kind {
        case .cancelInvitation: "cancel"
        case .removeMember: "remove"
        case let .setRole(role): "role-\(role)"
        case .transferOwnership: "transfer-ownership"
        }
    }
    var title: String {
        switch kind {
        case .cancelInvitation: "Cancel this invitation?"
        case .removeMember: "Remove this team member?"
        case let .setRole(role): role == "owner" ? "Make this member an owner?" : "Change this owner to a member?"
        case .transferOwnership: "Transfer this Brand workspace?"
        }
    }
    var buttonTitle: String {
        switch kind {
        case .cancelInvitation: "Cancel invitation"
        case .removeMember: "Remove member"
        case let .setRole(role): role == "owner" ? "Make owner" : "Make member"
        case .transferOwnership: "Transfer ownership"
        }
    }
    var isDestructive: Bool {
        switch kind {
        case .cancelInvitation, .removeMember, .transferOwnership: true
        case .setRole: false
        }
    }
    var message: String {
        switch kind {
        case .cancelInvitation:
            "The current invitation link will stop working. You can send a new invitation later."
        case .removeMember:
            "This account will lose access to the Brand workspace."
        case let .setRole(role):
            role == "owner"
                ? "Owners can invite teammates and change workspace access."
                : "This account will keep workspace access as a member."
        case .transferOwnership:
            "The Brand profile and workspace will move to \(entry.email ?? "this teammate"). They must have a verified email and active Brand access. You’ll remain on the team as a member. Sign in again before transferring ownership."
        }
    }
}

struct BrandTeamMembersView: View {
    let workspaceID: UUID
    let appearance: CosignAppearance
    var expectedActorID: UUID? = nil

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.scenePhase) private var scenePhase
    @State private var snapshot: BrandTeamMemberSnapshot?
    @State private var actorUserID: UUID?
    @State private var entries: [BrandTeamMemberEntry] = []
    @State private var loading = true
    @State private var refreshError: BrandTeamMembersError?
    @State private var message: String?
    @State private var notice: String?
    @State private var generation = 0
    @State private var ownerContextGeneration = 0
    @State private var hasLoadedTeam = false
    @State private var inviteEmail = ""
    @State private var inviteAttempt: BrandTeamInviteAttempt?
    @State private var inviteAttemptRecoveryFailed = false
    @State private var sendingInvite = false
    @State private var busyEntryID: UUID?
    @State private var inviteLink = ""
    @State private var acceptingInvitation = false
    @State private var confirmation: BrandTeamActionConfirmation?
    @State private var accessMember: BrandTeamMemberEntry?
    @State private var ownershipTransferAttempt: BrandWorkspaceOwnershipTransferAttempt?
    @State private var ownershipTransferAttemptRecoveryFailed = false
    @State private var resolvingOwnershipTransfer = false

    private var dark: Bool { colorScheme == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var accent: Color {
        dark ? CosignTheme.darkAppearanceAccent : CosignTheme.appearanceAccent
    }
    private var appearanceScheme: ColorScheme? {
        switch appearance {
        case .light: .light
        case .dark: .dark
        case .system: nil
        }
    }
    private var isOwner: Bool { snapshot?.canManageTeam == true }
    private var canInviteMembers: Bool { snapshot?.canReadRoster == true }
    private var failed: Bool { refreshError != nil }
    private var activeOwnerCount: Int { BrandTeamMembersPolicy.activeOwnerCount(in: entries) }
    private var parsedInvitationToken: String? {
        BrandTeamMembersPolicy.invitationToken(from: inviteLink)
    }

    var body: some View {
        ZStack {
            CosignWorkspaceBackground(isDark: dark)
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Button { dismiss() } label: {
                        Label("Back to settings", systemImage: "chevron.left")
                            .font(.subheadline.weight(.semibold))
                            .frame(minHeight: 44)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(accent)

                    CosignWorkspacePageHeading(
                        title: "Team members",
                        detail: "Manage access to this Brand workspace.",
                        isDark: dark
                    )

                    if loading && snapshot == nil {
                        loadingPanel
                    } else if failed && (snapshot == nil || (isOwner && !hasLoadedTeam)) {
                        failurePanel
                    } else if let snapshot {
                        if failed { staleNotice }
                        accessContent(snapshot)
                    } else {
                        unavailablePanel
                    }

                    if let notice { messagePanel(notice, symbol: "checkmark.circle.fill", isError: false) }
                    if let message { messagePanel(message, symbol: "exclamationmark.circle.fill", isError: true) }
                }
                .frame(maxWidth: CosignTheme.workspaceContentMaxWidth, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .padding(.horizontal, CosignTheme.mobileContentInset)
                .padding(.top, 18)
                .padding(.bottom, 32)
            }
            .scrollIndicators(.hidden)
            .refreshable { await load() }
        }
        .preferredColorScheme(appearanceScheme)
        .task(id: "\(workspaceID)-\(scenePhase == .active)") { await refreshTeamWhileActive() }
        .task { await watchAuthChanges() }
        .onChange(of: workspaceID) { _, _ in
            resetForWorkspaceChange()
        }
        .sheet(item: $accessMember) { entry in
            Group {
                if isOwner, let actorUserID, let memberID = entry.user_id,
                   entries.contains(where: { current in
                       current.user_id == memberID && current.isActiveMember && current.role != "owner" &&
                           current.role == entry.role &&
                           current.version == entry.version
                   }) {
                    BrandWorkspaceMemberAccessView(
                        workspaceID: workspaceID,
                        memberID: memberID,
                        memberEmail: entry.email,
                        teamVersion: entry.version,
                        expectedActorID: actorUserID,
                        ownerScopeIsCurrent: !loading && !failed,
                        appearance: appearance
                    )
                } else {
                    Text("This teammate’s access changed. Close this page and check Team members.")
                        .padding(24)
                }
            }
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
        }
        .confirmationDialog(
            confirmation?.title ?? "Manage team access",
            isPresented: Binding(
                get: { confirmation != nil },
                set: { if !$0 { confirmation = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let confirmation {
                if confirmation.isDestructive {
                    Button(confirmation.buttonTitle, role: .destructive) {
                        Task { await perform(confirmation) }
                    }
                } else {
                    Button(confirmation.buttonTitle) {
                        Task { await perform(confirmation) }
                    }
                }
            }
            Button("Cancel", role: .cancel) { confirmation = nil }
        } message: {
            if let confirmation { Text(confirmation.message) }
        }
    }

    @ViewBuilder private func accessContent(_ snapshot: BrandTeamMemberSnapshot) -> some View {
        if snapshot.role == nil || snapshot.isRevoked {
            unavailablePanel
            acceptInvitationPanel
        } else if isOwner {
            invitePanel
            rosterPanel
            invitationsPanel
            if ownershipTransferAttempt != nil || ownershipTransferAttemptRecoveryFailed {
                ownershipTransferRecoveryPanel
            }
            acceptInvitationPanel
        } else if let role = snapshot.role {
            currentAccessPanel(role: role)
            if snapshot.canReadRoster {
                invitePanel
                invitationsPanel
            }
            if ownershipTransferAttempt != nil || ownershipTransferAttemptRecoveryFailed {
                ownershipTransferRecoveryPanel
            }
            acceptInvitationPanel
        }
    }

    private var ownershipTransferRecoveryPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(ownershipTransferAttemptRecoveryFailed
                 ? "Transfer retry needs attention"
                 : "Ownership transfer pending confirmation")
                .font(.headline)
                .foregroundStyle(ink)
            Text(ownershipTransferAttemptRecoveryFailed
                 ? "The saved request couldn’t be restored. Refresh workspace access before starting another transfer."
                 : "A saved transfer request may have completed. Check it with the same request so the result is confirmed safely.")
                .font(.subheadline)
                .foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
            if ownershipTransferAttemptRecoveryFailed {
                Button {
                    Task { await load(preserveFeedback: true) }
                } label: {
                    Text(loading ? "Refreshing…" : "Refresh workspace access")
                        .font(.subheadline.weight(.semibold))
                }
                .disabled(loading)
                .frame(minHeight: 44)
            } else {
                Button {
                    Task { await resolveSavedOwnershipTransfer() }
                } label: {
                    Text(resolvingOwnershipTransfer ? "Checking transfer…" : "Check transfer status")
                        .font(.subheadline.weight(.semibold))
                }
                .disabled(resolvingOwnershipTransfer)
                .frame(minHeight: 44)
            }
        }
        .padding(18)
        .teamMembersSurface(isDark: dark)
        .accessibilityIdentifier("brand.team-members.transfer-recovery")
    }

    private var loadingPanel: some View {
        HStack(spacing: 11) {
            ProgressView().tint(accent)
            Text("Checking workspace access…")
                .font(.subheadline)
                .foregroundStyle(muted)
        }
        .frame(maxWidth: .infinity, minHeight: 100, alignment: .leading)
        .padding(.horizontal, 18)
        .teamMembersSurface(isDark: dark)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.updatesFrequently)
    }

    private var failurePanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Team access couldn’t load", systemImage: "exclamationmark.triangle")
                .font(.headline)
                .foregroundStyle(ink)
            Text((refreshError ?? .unavailable).userMessage)
                .font(.subheadline)
                .foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                Task { await load() }
            } label: {
                Label(loading ? "Retrying…" : "Try again", systemImage: "arrow.clockwise")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 46)
            }
            .buttonStyle(.borderedProminent)
            .tint(accent)
            .disabled(loading)
            .accessibilityIdentifier("brand.team-members.retry")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .teamMembersSurface(isDark: dark)
    }

    private var staleNotice: some View {
        Label("Couldn’t refresh. Showing the last checked access.", systemImage: "arrow.clockwise")
            .font(.caption.weight(.medium))
            .foregroundStyle(muted)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
    }

    private func currentAccessPanel(role: String) -> some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack(spacing: 12) {
                Image(systemName: "person.crop.circle.fill")
                    .font(.system(size: 32))
                    .foregroundStyle(accent)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Your access")
                        .font(.headline.weight(.semibold))
                        .foregroundStyle(ink)
                    Text("Current account")
                        .font(.caption)
                        .foregroundStyle(muted)
                }
                Spacer(minLength: 8)
                roleBadge(role)
            }
            Rectangle()
                .fill(dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder)
                .frame(height: 1)
                .accessibilityHidden(true)
            Text(snapshot?.canInviteMembers == true
                 ? "You can invite teammates. Workspace owners manage roles and other permissions."
                 : "Only an active workspace owner can invite teammates or change access.")
                .font(.subheadline)
                .foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(18)
        .teamMembersSurface(isDark: dark)
        .accessibilityIdentifier("brand.team-members.current-access")
    }

    private var invitePanel: some View {
        VStack(alignment: .leading, spacing: 13) {
            sectionHeading("Workspace access", title: "Invite a teammate", count: nil)
            Text("Invitations go to a verified email address and expire after seven days.")
                .font(.subheadline)
                .foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 8) {
                Text("Email address")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(ink)
                TextField("teammate@company.com", text: $inviteEmail)
                    .textContentType(.emailAddress)
                    .keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .textFieldStyle(.plain)
                    .padding(.horizontal, 14)
                    .frame(minHeight: 50)
                    .background(dark ? CosignTheme.darkSoftSurface : CosignTheme.softSurface,
                                in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder, lineWidth: 1)
                    }
                    .disabled(inviteAttempt != nil || inviteAttemptRecoveryFailed)
                    .accessibilityIdentifier("brand.team-members.invite-email")
                Button {
                    Task { await sendInvitation(email: inviteEmail) }
                } label: {
                    HStack {
                        if sendingInvite { ProgressView().tint(dark ? CosignTheme.darkCanvas : .white) }
                        Text(inviteButtonTitle)
                        Spacer()
                        Image(systemName: "arrow.up.right")
                    }
                    .font(.headline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .padding(.horizontal, 16)
                    .foregroundStyle(dark ? CosignTheme.darkCanvas : .white)
                    .background(accent, in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(loading || failed || sendingInvite || busyEntryID != nil || inviteAttemptRecoveryFailed
                          || (inviteAttempt != nil && inviteAttempt?.email != normalizedInviteEmail)
                          || !isValidInviteEmail(inviteEmail))
                .opacity(sendingInvite || busyEntryID != nil || inviteAttemptRecoveryFailed
                         || (inviteAttempt != nil && inviteAttempt?.email != normalizedInviteEmail)
                         || !isValidInviteEmail(inviteEmail) ? 0.58 : 1)
                .accessibilityIdentifier("brand.team-members.send-invitation")
            }
            if inviteAttemptRecoveryFailed {
                Text("An invitation retry could not be restored. Refresh team access before sending another invite.")
                    .font(.footnote)
                    .foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text("New teammates join as members. You can change their role after they accept.")
                .font(.caption)
                .foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(18)
        .teamMembersSurface(isDark: dark)
    }

    private var rosterPanel: some View {
        VStack(alignment: .leading, spacing: 13) {
            sectionHeading("Workspace roster", title: "Members", count: memberEntries.count)
            if memberEntries.isEmpty {
                Text("No members were returned for this workspace.")
                    .font(.subheadline)
                    .foregroundStyle(muted)
            } else {
                VStack(spacing: 0) {
                    ForEach(memberEntries) { entry in
                        memberRow(entry)
                        if entry.id != memberEntries.last?.id {
                            Divider().overlay(dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder)
                        }
                    }
                }
            }
        }
        .padding(18)
        .teamMembersSurface(isDark: dark)
        .accessibilityIdentifier("brand.team-members.roster")
    }

    private var invitationsPanel: some View {
        VStack(alignment: .leading, spacing: 13) {
            sectionHeading("Workspace access", title: "Invitations", count: invitationEntries.count)
            if invitationEntries.isEmpty {
                Text("No invitations need attention.")
                    .font(.subheadline)
                    .foregroundStyle(muted)
            } else {
                VStack(spacing: 0) {
                    ForEach(invitationEntries) { entry in
                        invitationRow(entry)
                        if entry.id != invitationEntries.last?.id {
                            Divider().overlay(dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder)
                        }
                    }
                }
            }
        }
        .padding(18)
        .teamMembersSurface(isDark: dark)
        .accessibilityIdentifier("brand.team-members.invitations")
    }

    private var acceptInvitationPanel: some View {
        VStack(alignment: .leading, spacing: 13) {
            sectionHeading("Received an invite?", title: "Join a Brand workspace", count: nil)
            BrandTeamInvitationForm(link: $inviteLink, accepting: acceptingInvitation,
                                    blocked: busyEntryID != nil) {
                Task { await acceptInvitation() }
            }
        }
        .padding(18)
        .teamMembersSurface(isDark: dark)
        .accessibilityIdentifier("brand.team-members.acceptance")
    }

    private var unavailablePanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Workspace access unavailable", systemImage: "person.crop.circle.badge.questionmark")
                .font(.headline)
                .foregroundStyle(ink)
            Text(snapshot?.isRevoked == true
                 ? "This account no longer has access to this workspace."
                 : "This account has no active membership in this workspace.")
                .font(.subheadline)
                .foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
            Button("Check again") { Task { await load() } }
                .font(.subheadline.weight(.semibold))
                .frame(minHeight: 44)
                .accessibilityHint("Checks this account’s workspace membership again.")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .teamMembersSurface(isDark: dark)
    }

    @ViewBuilder
    private func memberRow(_ entry: BrandTeamMemberEntry) -> some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 8) {
                    memberDetails(entry)
                    if entry.isActiveMember && isOwner {
                        HStack {
                            Spacer(minLength: 0)
                            memberActionMenu(entry)
                        }
                    }
                }
            } else {
                HStack(alignment: .top, spacing: 12) {
                    memberDetails(entry)
                    Spacer(minLength: 0)
                    if entry.isActiveMember && isOwner {
                        memberActionMenu(entry)
                    }
                }
            }
        }
        .padding(.vertical, 13)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("brand.team.members.row.\(entry.entry_id.uuidString.lowercased())")
    }

    private func memberDetails(_ entry: BrandTeamMemberEntry) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(entry.user_id == actorUserID ? "You" : entry.email ?? "Member account")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(ink)
                .fixedSize(horizontal: false, vertical: true)
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 5) {
                    roleBadge(entry.role)
                    Text("Joined \(formatDate(entry.created_at))")
                        .font(.caption)
                        .foregroundStyle(muted)
                }
            } else {
                HStack(spacing: 6) {
                    roleBadge(entry.role)
                    Text("· Joined \(formatDate(entry.created_at))")
                        .font(.caption)
                        .foregroundStyle(muted)
                }
            }
            if entry.status != "active" {
                Text(statusTitle(entry.status))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(muted)
            }
        }
    }

    @ViewBuilder
    private func invitationRow(_ entry: BrandTeamMemberEntry) -> some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 8) {
                    invitationDetails(entry)
                    HStack {
                        Spacer(minLength: 0)
                        invitationActionMenu(entry)
                    }
                }
            } else {
                HStack(alignment: .top, spacing: 12) {
                    invitationDetails(entry)
                    Spacer(minLength: 0)
                    invitationActionMenu(entry)
                }
            }
        }
        .padding(.vertical, 13)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("brand.team.invitations.row.\(entry.entry_id.uuidString.lowercased())")
    }

    private func invitationDetails(_ entry: BrandTeamMemberEntry) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(entry.email ?? "Email unavailable")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(ink)
                .fixedSize(horizontal: false, vertical: true)
            Text("\(statusTitle(entry.status)) · Sent \(formatDate(entry.created_at))")
                .font(.caption)
                .foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
            if entry.status == "delivery_failed" {
                Text("Email delivery failed. Send a new invitation to retry.")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(dark ? CosignTheme.darkWarningInk : CosignTheme.warningInk)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let expires = entry.expires_at {
                Text("Expires \(formatDate(expires))")
                    .font(.caption)
                    .foregroundStyle(muted)
            }
        }
    }

    private func memberActionMenu(_ entry: BrandTeamMemberEntry) -> some View {
        Menu {
            if isOwner {
                if entry.role == "owner" {
                    Button("Make member", systemImage: "person") {
                        confirm(entry, action: .setRole("member"))
                    }
                    .disabled(BrandTeamMembersPolicy.preservesLastOwner(
                        targetRole: entry.role,
                        targetStatus: entry.status,
                        activeOwnerCount: activeOwnerCount
                    ))
                } else {
                    if entry.role == "editor" {
                        Button("Make member", systemImage: "person") {
                            confirm(entry, action: .setRole("member"))
                        }
                    }
                    Button("Make owner", systemImage: "person.badge.key") {
                        confirm(entry, action: .setRole("owner"))
                    }
                    Button("Manage access", systemImage: "slider.horizontal.3") {
                        accessMember = entry
                    }
                }
                if entry.user_id != actorUserID {
                    Button("Transfer workspace ownership", systemImage: "person.2.badge.key") {
                        confirm(entry, action: .transferOwnership)
                    }
                }
                Divider()
                Button("Remove from workspace", systemImage: "person.crop.circle.badge.xmark", role: .destructive) {
                    confirm(entry, action: .removeMember)
                }
                .disabled(BrandTeamMembersPolicy.preservesLastOwner(
                    targetRole: entry.role,
                    targetStatus: entry.status,
                    activeOwnerCount: activeOwnerCount
                ))
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.headline.weight(.semibold))
                .foregroundStyle(accent)
                .frame(width: 44, height: 44)
                .background(accent.opacity(dark ? 0.16 : 0.1), in: Circle())
                .contentShape(Circle())
        }
        .disabled(loading || failed || busyEntryID != nil || sendingInvite || acceptingInvitation)
        .accessibilityLabel("Actions for \(entry.user_id == actorUserID ? "your account" : entry.email ?? "team member")")
        .accessibilityIdentifier("brand.team.members.actions.\(entry.entry_id.uuidString.lowercased())")
    }

    private func invitationActionMenu(_ entry: BrandTeamMemberEntry) -> some View {
        Menu {
            if let email = entry.email {
                Button("Send a new invitation", systemImage: "paperplane") {
                    if let inviteAttempt, inviteAttempt.email != email.lowercased() {
                        message = "Check the previous invitation status before inviting someone else."
                        return
                    }
                    inviteEmail = email
                    Task { await sendInvitation(email: email) }
                }
                .disabled(sendingInvite || busyEntryID != nil)
            }
            if entry.status != "expired" {
                Button("Cancel invitation", systemImage: "xmark.circle", role: .destructive) {
                    confirm(entry, action: .cancelInvitation)
                }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.headline.weight(.semibold))
                .foregroundStyle(accent)
                .frame(width: 44, height: 44)
                .background(accent.opacity(dark ? 0.16 : 0.1), in: Circle())
                .contentShape(Circle())
        }
        .disabled(loading || failed || busyEntryID != nil || acceptingInvitation)
        .accessibilityLabel("Actions for invitation to \(entry.email ?? "this address")")
        .accessibilityIdentifier("brand.team.invitations.actions.\(entry.entry_id.uuidString.lowercased())")
    }

    private func roleBadge(_ role: String) -> some View {
        Text(BrandTeamMembersPolicy.roleTitle(role))
            .font(.caption.weight(.semibold))
            .foregroundStyle(accent)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(accent.opacity(dark ? 0.16 : 0.1), in: Capsule())
            .accessibilityLabel("Workspace role")
            .accessibilityValue(BrandTeamMembersPolicy.roleTitle(role))
    }

    private func sectionHeading(_ eyebrow: String, title: String, count: Int?) -> some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 5) {
                Text(eyebrow.uppercased())
                    .font(.caption2.weight(.bold))
                    .tracking(1.1)
                    .foregroundStyle(accent)
                Text(title)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(ink)
                    .accessibilityAddTraits(.isHeader)
            }
            Spacer(minLength: 8)
            if let count {
                Text("\(count)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(muted)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(dark ? CosignTheme.darkSoftSurface : CosignTheme.softSurface, in: Capsule())
                    .accessibilityLabel("\(count) \(title.lowercased())")
            }
        }
    }

    private func messagePanel(_ text: String, symbol: String, isError: Bool) -> some View {
        Label(text, systemImage: symbol)
            .font(.subheadline.weight(isError ? .medium : .regular))
            .foregroundStyle(isError
                ? (dark ? CosignTheme.darkWarningInk : CosignTheme.warningInk)
                : (dark ? CosignTheme.darkSuccessInk : CosignTheme.successInk))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(15)
            .teamMembersSurface(isDark: dark)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(isError ? .isStaticText : .updatesFrequently)
            .accessibilityIdentifier(isError ? "brand.team-members.error" : "brand.team-members.notice")
    }

    private var inviteButtonTitle: String {
        if sendingInvite { return "Sending invitation…" }
        if let inviteAttempt, inviteAttempt.email == normalizedInviteEmail { return "Check send status" }
        return "Send invitation"
    }

    private var normalizedInviteEmail: String {
        inviteEmail.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private var memberEntries: [BrandTeamMemberEntry] {
        entries.filter { $0.entry_type == .member }
    }

    private var invitationEntries: [BrandTeamMemberEntry] {
        entries.filter(\.isManageableInvitation)
    }

    private func isValidInviteEmail(_ email: String) -> Bool {
        BrandTeamMemberInvitationResult.isValidEmail(
            email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        )
    }

    private func statusTitle(_ status: String) -> String {
        switch status {
        case "active": "Active"
        case "revoked": "Removed"
        case "sending": "Sending"
        case "pending": "Invitation sent"
        case "delivery_failed": "Email not delivered"
        case "expired": "Expired"
        default: "Unavailable"
        }
    }

    private func formatDate(_ value: String) -> String {
        guard BrandTeamMembersPolicy.validTimestamp(value) else { return "Date unavailable" }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        guard let date = fractional.date(from: value) ?? ISO8601DateFormatter().date(from: value) else {
            return "Date unavailable"
        }
        return date.formatted(date: .abbreviated, time: .omitted)
    }

    @MainActor private func load(preserveFeedback: Bool = false) async {
        generation += 1
        let request = generation
        let requestedWorkspaceID = workspaceID
        loading = true
        refreshError = nil
        if !preserveFeedback { message = nil }
        defer {
            if request == generation { loading = false }
        }

        do {
            let loaded = try await BrandTeamMembersService.load(
                workspaceID: requestedWorkspaceID, expectedActorID: expectedActorID
            )
            guard request == generation, requestedWorkspaceID == workspaceID,
                  !Task.isCancelled else { return }
            let currentActorID = try await BrandTeamMembersService.authenticatedActorID()
            guard request == generation, !Task.isCancelled else { return }
            guard BrandTeamMembersPolicy.responseIsCurrent(
                expectedWorkspaceID: loaded.workspaceID,
                currentWorkspaceID: workspaceID,
                expectedActorID: loaded.actorUserID,
                currentActorID: currentActorID,
                requestGeneration: request,
                currentGeneration: generation,
                isCancelled: Task.isCancelled
            ) else {
                resetForAuthChange(activeActorID: currentActorID)
                refreshError = .actorChanged
                loading = false
                return
            }

            if snapshot != loaded {
                // A membership/capability change can happen between reads.
                // Publish owner and invite controls after the scoped roster confirms them.
                adoptTeamAccess(loaded.withoutRosterAccess())
            }
            if loaded.canReadRoster {
                try await refreshRoster(loaded, request: request)
            }
            guard request == generation, actorUserID == loaded.actorUserID,
                  !Task.isCancelled else { return }
            do {
                ownershipTransferAttempt = try BrandWorkspaceOwnershipTransferAttemptStore.load(
                    workspaceID: requestedWorkspaceID,
                    actorUserID: loaded.actorUserID
                )
                ownershipTransferAttemptRecoveryFailed = false
            } catch {
                ownershipTransferAttempt = nil
                ownershipTransferAttemptRecoveryFailed = true
                message = "A workspace ownership transfer retry could not be restored. Keep this screen open and refresh before trying again."
            }
        } catch {
            guard request == generation, requestedWorkspaceID == workspaceID,
                  !Task.isCancelled else { return }
            let mapped = (error as? BrandTeamMembersError) ?? .unavailable
            if mapped == .authRequired || mapped == .actorChanged {
                resetForAuthChange(activeActorID: nil)
            } else if mapped == .ownerRequired, let snapshot {
                adoptTeamAccess(snapshot.withoutRosterAccess())
            }
            refreshError = mapped
        }
    }

    @MainActor private func refreshTeamWhileActive() async {
        while scenePhase == .active, !Task.isCancelled {
            await load(preserveFeedback: true)
            do {
                try await Task.sleep(
                    nanoseconds: InAppNotificationRefreshPolicy.activeRefreshIntervalNanoseconds
                )
            } catch { return }
        }
    }

    @MainActor private func refreshRoster(_ access: BrandTeamMemberSnapshot, request: Int) async throws {
        do {
            let team = try await BrandTeamMembersService.list(
                workspaceID: access.workspaceID, expectedActorID: access.actorUserID
            )
            let currentActorID = try await BrandTeamMembersService.authenticatedActorID()
            guard request == generation, access.workspaceID == workspaceID,
                  currentActorID == access.actorUserID,
                  !Task.isCancelled else { return }
            guard let confirmed = access.confirmedByRoster(team) else {
                adoptTeamAccess(access.withoutRosterAccess())
                throw BrandTeamMembersError.invalidMembership
            }
            adoptTeamAccess(confirmed)
            entries = confirmed.canManageTeam ? team : team.filter {
                $0.entry_type == .invitation || $0.user_id == confirmed.actorUserID
            }
            hasLoadedTeam = true
            do {
                if let attempt = try BrandTeamInviteAttemptStore.load(
                    workspaceID: access.workspaceID, actorUserID: access.actorUserID
                ) {
                    inviteAttempt = attempt
                    inviteEmail = attempt.email
                } else {
                    inviteAttempt = nil
                }
                inviteAttemptRecoveryFailed = false
            } catch {
                inviteAttempt = nil
                inviteAttemptRecoveryFailed = true
                message = "An invitation retry could not be restored. Refresh team access before sending another invite."
            }
        } catch BrandTeamMembersError.ownerRequired {
            guard request == generation, access.workspaceID == workspaceID,
                  actorUserID == access.actorUserID, !Task.isCancelled else { return }
            adoptTeamAccess(access.withoutRosterAccess())
        }
    }

    @MainActor private func adoptTeamAccess(_ access: BrandTeamMemberSnapshot) {
        if snapshot != access { clearTeamScopeState() }
        snapshot = access
        actorUserID = access.actorUserID
    }

    @MainActor private func sendInvitation(email: String) async {
        guard let actorUserID, canInviteMembers, !loading, !failed,
              !sendingInvite, busyEntryID == nil else { return }
        let requestOwnerContext = ownerContextGeneration
        let requestWorkspaceID = workspaceID
        let normalized = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard isValidInviteEmail(normalized) else {
            message = BrandTeamMembersError.invalidRequest.userMessage
            return
        }
        if let inviteAttempt, inviteAttempt.email != normalized {
            message = "Check the previous invitation status before inviting someone else."
            return
        }
        let attempt = (inviteAttempt?.email == normalized ? inviteAttempt : nil)
            ?? BrandTeamInviteAttempt(
                workspaceID: workspaceID,
                actorUserID: actorUserID,
                email: normalized,
                requestID: UUID()
            )
        do {
            try BrandTeamInviteAttemptStore.save(attempt)
            inviteAttemptRecoveryFailed = false
        } catch {
            message = "This invitation couldn’t be saved for a safe retry, so it was not sent. Try again."
            return
        }
        inviteAttempt = attempt
        sendingInvite = true
        defer {
            if requestOwnerContext == ownerContextGeneration,
               requestWorkspaceID == workspaceID,
               actorUserID == self.actorUserID {
                sendingInvite = false
            }
        }
        message = nil
        notice = nil
        do {
            let result = try await BrandTeamMembersService.sendInvitation(
                workspaceID: requestWorkspaceID,
                email: normalized,
                requestID: attempt.requestID,
                expectedActorID: actorUserID
            )
            guard await mutationResponseIsCurrent(
                requestOwnerContext,
                workspaceID: requestWorkspaceID,
                actorID: actorUserID
            ) else { return }
            switch result.status {
            case "sent":
                notice = "Invitation sent to \(normalized). It expires in seven days."
                if clearSavedInviteAttempt(attempt, actorUserID: actorUserID) {
                    inviteAttempt = nil
                    inviteEmail = ""
                } else {
                    inviteAttempt = attempt
                    notice = "Invitation sent. Its status is confirmed; refresh before sending another invite."
                }
            case "already_sent", "sending":
                notice = "An invitation for \(normalized) is already being sent or is awaiting acceptance."
                if result.status == "sending" {
                    inviteAttempt = attempt
                } else if clearSavedInviteAttempt(attempt, actorUserID: actorUserID) {
                    inviteAttempt = nil
                } else {
                    inviteAttempt = attempt
                    notice = "The invitation is already active. Refresh before sending another invite."
                }
            default:
                notice = "Invitation status: \(result.status.replacingOccurrences(of: "_", with: " "))."
                if clearSavedInviteAttempt(attempt, actorUserID: actorUserID) {
                    inviteAttempt = nil
                } else {
                    inviteAttempt = attempt
                    notice = "Invitation status was checked. Refresh before sending another invite."
                }
            }
            await load(preserveFeedback: true)
        } catch {
            guard await mutationResponseIsCurrent(
                requestOwnerContext,
                workspaceID: requestWorkspaceID,
                actorID: actorUserID
            ) else { return }
            let mapped = (error as? BrandTeamMembersError) ?? .unavailable
            message = mapped.userMessage
            if mapped == .deliveryFailed || mapped == .invalidRequest
                || mapped == .accountRoleConflict || mapped == .alreadyMember {
                if clearSavedInviteAttempt(attempt, actorUserID: actorUserID) {
                    inviteAttempt = nil
                }
            }
            await load(preserveFeedback: true)
        }
    }

    @MainActor private func clearSavedInviteAttempt(
        _ attempt: BrandTeamInviteAttempt, actorUserID: UUID
    ) -> Bool {
        do {
            try BrandTeamInviteAttemptStore.clear(
                workspaceID: workspaceID,
                actorUserID: actorUserID,
                requestID: attempt.requestID
            )
            return true
        } catch {
            return false
        }
    }

    @MainActor private func acceptInvitation() async {
        guard let actorUserID, !acceptingInvitation, busyEntryID == nil,
              let token = parsedInvitationToken else { return }
        let requestOwnerContext = ownerContextGeneration
        let requestWorkspaceID = workspaceID
        acceptingInvitation = true
        defer {
            if requestOwnerContext == ownerContextGeneration,
               requestWorkspaceID == workspaceID,
               actorUserID == self.actorUserID {
                acceptingInvitation = false
            }
        }
        message = nil
        notice = nil
        do {
            let accepted = try await BrandTeamMembersService.acceptInvitation(
                token: token,
                expectedActorID: actorUserID
            )
            guard await mutationResponseIsCurrent(
                requestOwnerContext,
                workspaceID: requestWorkspaceID,
                actorID: actorUserID
            ) else { return }
            inviteLink = ""
            if accepted.workspaceID == requestWorkspaceID {
                notice = "Invitation accepted. This account now has access to the Brand workspace."
                await load(preserveFeedback: true)
            } else {
                notice = "Invitation accepted. Switch to the invited workspace from the Brand workspace selector to continue."
            }
        } catch {
            guard await mutationResponseIsCurrent(
                requestOwnerContext,
                workspaceID: requestWorkspaceID,
                actorID: actorUserID
            ) else { return }
            message = ((error as? BrandTeamMembersError) ?? .unavailable).userMessage
        }
    }

    private func confirm(_ entry: BrandTeamMemberEntry, action: BrandTeamActionKind) {
        confirmation = BrandTeamActionConfirmation(entry: entry, kind: action)
    }

    @MainActor private func perform(_ action: BrandTeamActionConfirmation) async {
        guard let actorUserID, isOwner, !loading, !failed, busyEntryID == nil else { return }
        let requestOwnerContext = ownerContextGeneration
        let requestWorkspaceID = workspaceID
        confirmation = nil
        busyEntryID = action.entry.entry_id
        defer {
            if requestOwnerContext == ownerContextGeneration,
               requestWorkspaceID == workspaceID,
               actorUserID == self.actorUserID {
                busyEntryID = nil
            }
        }
        message = nil
        notice = nil
        do {
            switch action.kind {
            case .cancelInvitation:
                try await BrandTeamMembersService.cancelInvitation(
                    action.entry, workspaceID: requestWorkspaceID,
                    requestID: UUID(), expectedActorID: actorUserID
                )
            case .removeMember:
                try await BrandTeamMembersService.removeMember(
                    action.entry, workspaceID: requestWorkspaceID,
                    requestID: UUID(), expectedActorID: actorUserID
                )
            case let .setRole(role):
                try await BrandTeamMembersService.setMemberRole(
                    action.entry, role: role, workspaceID: requestWorkspaceID,
                    requestID: UUID(), expectedActorID: actorUserID
                )
            case .transferOwnership:
                guard let targetID = action.entry.user_id else {
                    throw BrandTeamMembersError.invalidRequest
                }
                let attempt = try makeOwnershipTransferAttempt(
                    targetUserID: targetID,
                    expectedMemberVersion: action.entry.version,
                    workspaceID: requestWorkspaceID,
                    actorUserID: actorUserID
                )
                ownershipTransferAttempt = attempt
                let receipt = try await BrandTeamMembersService.transferOwnership(
                    targetUserID: targetID,
                    expectedMemberVersion: attempt.expectedMemberVersion,
                    workspaceID: requestWorkspaceID,
                    requestID: attempt.requestID,
                    expectedActorID: actorUserID
                )
                guard await mutationResponseIsCurrent(
                    requestOwnerContext,
                    workspaceID: requestWorkspaceID,
                    actorID: actorUserID
                ) else { return }
                try BrandWorkspaceOwnershipTransferAttemptStore.clear(
                    workspaceID: requestWorkspaceID,
                    actorUserID: actorUserID,
                    requestID: attempt.requestID
                )
                ownershipTransferAttempt = nil
                ownershipTransferAttemptRecoveryFailed = false
                adoptTeamAccess(BrandTeamMemberSnapshot(
                    workspaceID: requestWorkspaceID,
                    actorUserID: actorUserID,
                    role: "member",
                    isRevoked: false,
                    canInviteMembers: false
                ))
                notice = receipt.status == "already_transferred"
                    ? "This ownership transfer was already completed. You now have member access."
                    : "Workspace ownership was transferred. You now have member access."
                await load(preserveFeedback: true)
                return
            }
            guard await mutationResponseIsCurrent(
                requestOwnerContext,
                workspaceID: requestWorkspaceID,
                actorID: actorUserID
            ) else { return }
            switch action.kind {
            case .cancelInvitation:
                notice = "Invitation for \(action.entry.email ?? "this address") was cancelled."
            case .removeMember:
                notice = "\(action.entry.email ?? "Member") no longer has workspace access."
            case let .setRole(role):
                notice = "\(action.entry.email ?? "Member") is now a \(role)."
            case .transferOwnership:
                break
            }
            await load(preserveFeedback: true)
        } catch {
            guard await mutationResponseIsCurrent(
                requestOwnerContext,
                workspaceID: requestWorkspaceID,
                actorID: actorUserID
            ) else { return }
            let mapped = (error as? BrandTeamMembersError) ?? .unavailable
            var retryClearFailed = false
            if case .transferOwnership = action.kind,
               mapped.guaranteesOwnershipTransferDidNotCommit,
               let attempt = ownershipTransferAttempt {
                retryClearFailed = !clearSavedOwnershipTransferAttempt(attempt)
            }
            message = retryClearFailed
                ? "The transfer did not complete, but its saved retry could not be cleared. Refresh workspace access before trying again."
                : mapped.userMessage
            await load(preserveFeedback: true)
        }
    }

    private func makeOwnershipTransferAttempt(
        targetUserID: UUID,
        expectedMemberVersion: Int64,
        workspaceID: UUID,
        actorUserID: UUID
    ) throws -> BrandWorkspaceOwnershipTransferAttempt {
        let attempt: BrandWorkspaceOwnershipTransferAttempt
        if let saved = try BrandWorkspaceOwnershipTransferAttemptStore.load(
            workspaceID: workspaceID,
            actorUserID: actorUserID
        ) {
            guard saved.targetUserID == targetUserID else {
                throw BrandTeamMembersError.transferRequestConflict
            }
            // Keep the idempotency key while refreshing only the version used
            // when the original request has not committed yet.
            attempt = BrandWorkspaceOwnershipTransferAttempt(
                workspaceID: workspaceID,
                actorUserID: actorUserID,
                targetUserID: targetUserID,
                expectedMemberVersion: expectedMemberVersion,
                requestID: saved.requestID
            )
        } else {
            attempt = BrandWorkspaceOwnershipTransferAttempt(
                workspaceID: workspaceID,
                actorUserID: actorUserID,
                targetUserID: targetUserID,
                expectedMemberVersion: expectedMemberVersion,
                requestID: UUID()
            )
        }
        try BrandWorkspaceOwnershipTransferAttemptStore.save(attempt)
        ownershipTransferAttemptRecoveryFailed = false
        return attempt
    }

    @MainActor private func clearSavedOwnershipTransferAttempt(
        _ attempt: BrandWorkspaceOwnershipTransferAttempt
    ) -> Bool {
        do {
            try BrandWorkspaceOwnershipTransferAttemptStore.clear(
                workspaceID: attempt.workspaceID,
                actorUserID: attempt.actorUserID,
                requestID: attempt.requestID
            )
            ownershipTransferAttempt = nil
            ownershipTransferAttemptRecoveryFailed = false
            return true
        } catch {
            return false
        }
    }

    @MainActor private func resolveSavedOwnershipTransfer() async {
        guard let actorUserID, let attempt = ownershipTransferAttempt,
              !resolvingOwnershipTransfer, attempt.actorUserID == actorUserID,
              attempt.workspaceID == workspaceID else { return }
        let requestOwnerContext = ownerContextGeneration
        let requestWorkspaceID = workspaceID
        resolvingOwnershipTransfer = true
        defer {
            if requestOwnerContext == ownerContextGeneration { resolvingOwnershipTransfer = false }
        }
        message = nil
        do {
            let receipt = try await BrandTeamMembersService.transferOwnership(
                targetUserID: attempt.targetUserID,
                expectedMemberVersion: attempt.expectedMemberVersion,
                workspaceID: attempt.workspaceID,
                requestID: attempt.requestID,
                expectedActorID: actorUserID
            )
            guard await mutationResponseIsCurrent(
                requestOwnerContext, workspaceID: requestWorkspaceID, actorID: actorUserID
            ) else { return }
            try BrandWorkspaceOwnershipTransferAttemptStore.clear(
                workspaceID: attempt.workspaceID,
                actorUserID: actorUserID,
                requestID: attempt.requestID
            )
            ownershipTransferAttempt = nil
            adoptTeamAccess(BrandTeamMemberSnapshot(
                workspaceID: attempt.workspaceID,
                actorUserID: actorUserID,
                role: "member",
                isRevoked: false,
                canInviteMembers: false
            ))
            notice = receipt.status == "already_transferred"
                ? "The ownership transfer was completed. You now have member access."
                : "Workspace ownership was transferred. You now have member access."
            await load(preserveFeedback: true)
        } catch {
            guard await mutationResponseIsCurrent(
                requestOwnerContext, workspaceID: requestWorkspaceID, actorID: actorUserID
            ) else { return }
            let mapped = (error as? BrandTeamMembersError) ?? .unavailable
            var retryClearFailed = false
            if mapped.guaranteesOwnershipTransferDidNotCommit {
                retryClearFailed = !clearSavedOwnershipTransferAttempt(attempt)
            }
            message = retryClearFailed
                ? "The transfer did not complete, but its saved retry could not be cleared. Refresh workspace access before trying again."
                : mapped.userMessage
            if mapped.guaranteesOwnershipTransferDidNotCommit {
                await load(preserveFeedback: true)
            }
        }
    }

    @MainActor private func mutationResponseIsCurrent(
        _ requestOwnerContext: Int,
        workspaceID requestWorkspaceID: UUID,
        actorID requestActorID: UUID
    ) async -> Bool {
        guard BrandTeamMembersPolicy.responseIsCurrent(
            expectedWorkspaceID: requestWorkspaceID,
            currentWorkspaceID: workspaceID,
            expectedActorID: requestActorID,
            currentActorID: actorUserID,
            requestGeneration: requestOwnerContext,
            currentGeneration: ownerContextGeneration,
            isCancelled: Task.isCancelled
        ) else { return false }

        let authenticatedActorID = try? await BrandTeamMembersService.authenticatedActorID()
        return BrandTeamMembersPolicy.responseIsCurrent(
            expectedWorkspaceID: requestWorkspaceID,
            currentWorkspaceID: workspaceID,
            expectedActorID: requestActorID,
            currentActorID: authenticatedActorID,
            requestGeneration: requestOwnerContext,
            currentGeneration: ownerContextGeneration,
            isCancelled: Task.isCancelled
        ) && actorUserID == requestActorID
    }

    @MainActor private func watchAuthChanges() async {
        guard let client = try? CosignBackend.client else { return }
        for await (event, session) in client.auth.authStateChanges {
            guard !Task.isCancelled else { return }
            guard event != .initialSession else { continue }
            let nextActorID = session?.user.id
            guard nextActorID != actorUserID else { continue }
            resetForAuthChange(activeActorID: nextActorID)
            if nextActorID != nil { await load() }
        }
    }

    @MainActor private func resetForWorkspaceChange() {
        generation += 1
        clearTeamScopeState()
        snapshot = nil
        actorUserID = nil
        loading = true
        refreshError = nil
    }

    @MainActor private func resetForAuthChange(activeActorID: UUID?) {
        generation += 1
        clearTeamScopeState()
        snapshot = nil
        actorUserID = activeActorID
        loading = activeActorID != nil
        refreshError = nil
    }

    @MainActor private func clearTeamScopeState() {
        ownerContextGeneration += 1
        entries = []
        message = nil
        notice = nil
        hasLoadedTeam = false
        inviteEmail = ""
        inviteLink = ""
        inviteAttempt = nil
        inviteAttemptRecoveryFailed = false
        sendingInvite = false
        busyEntryID = nil
        acceptingInvitation = false
        confirmation = nil
        accessMember = nil
        ownershipTransferAttempt = nil
        ownershipTransferAttemptRecoveryFailed = false
        resolvingOwnershipTransfer = false
    }
}

private struct BrandTeamInvitationForm: View {
    @Binding var link: String
    let accepting: Bool
    var blocked = false
    let onAccept: () -> Void

    @Environment(\.colorScheme) private var colorScheme

    private var dark: Bool { colorScheme == .dark }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var accent: Color { dark ? CosignTheme.darkAppearanceAccent : CosignTheme.appearanceAccent }
    private var canAccept: Bool {
        !blocked && !accepting && BrandTeamMembersPolicy.invitationToken(from: link) != nil
    }

    var body: some View {
        Text("Paste your invitation link while signed in with the verified email address it was sent to.")
            .font(.subheadline)
            .foregroundStyle(muted)
            .fixedSize(horizontal: false, vertical: true)
        SecureField("Paste invitation link", text: $link)
            .textContentType(.URL)
            .keyboardType(.URL)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .padding(.horizontal, 14)
            .frame(minHeight: 50)
            .background(dark ? CosignTheme.darkSoftSurface : CosignTheme.softSurface,
                        in: RoundedRectangle(cornerRadius: 14))
            .overlay {
                RoundedRectangle(cornerRadius: 14)
                    .strokeBorder(dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder, lineWidth: 1)
            }
            .accessibilityIdentifier("brand.team-members.invitation-link")
        Button(action: onAccept) {
            HStack {
                if accepting { ProgressView().tint(accent).accessibilityHidden(true) }
                Text(accepting ? "Accepting invitation…" : "Accept invitation")
                Spacer()
                Image(systemName: "arrow.right").accessibilityHidden(true)
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(accent)
            .frame(maxWidth: .infinity, minHeight: 46)
            .padding(.horizontal, 15)
            .background(accent.opacity(dark ? 0.16 : 0.1), in: Capsule())
            .overlay { Capsule().strokeBorder(accent.opacity(0.22), lineWidth: 1) }
        }
        .buttonStyle(.plain)
        .disabled(!canAccept)
        .opacity(canAccept ? 1 : 0.56)
        .accessibilityIdentifier("brand.team-members.accept-invitation")
    }
}

struct BrandWorkspaceInvitationJoinView: View {
    let expectedActorID: UUID
    let onAccepted: (UUID) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @State private var link = ""
    @State private var accepting = false
    @State private var failure: BrandTeamMembersError?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    BrandTeamInvitationForm(link: $link, accepting: accepting) {
                        Task { await accept() }
                    }
                    if let failure {
                        Text(message(for: failure))
                            .font(.footnote)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("onboarding.brand-invitation.error")
                    }
                }
                .padding(18)
                .teamMembersSurface(isDark: colorScheme == .dark)
                .frame(maxWidth: 560)
                .padding(20)
                .frame(maxWidth: .infinity)
            }
            .background(CosignWorkspaceBackground(isDark: colorScheme == .dark))
            .navigationTitle("Join a Brand workspace")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Back") { dismiss() }.disabled(accepting)
                }
            }
        }
        .interactiveDismissDisabled(accepting)
        .task {
            guard let client = try? CosignBackend.client else { return }
            for await _ in client.auth.authStateChanges {
                guard !Task.isCancelled else { return }
                guard client.auth.currentSession?.user.id == expectedActorID else {
                    link = ""
                    dismiss()
                    return
                }
            }
        }
    }

    @MainActor private func accept() async {
        guard !accepting, BrandTeamMembersService.onboardingInvitationAvailable,
              let token = BrandTeamMembersPolicy.invitationToken(from: link) else { return }
        accepting = true
        failure = nil
        defer { accepting = false }
        do {
            let result = try await BrandTeamMembersService.acceptInvitation(
                token: token, expectedActorID: expectedActorID
            )
            guard (try? CosignBackend.client.auth.currentSession?.user.id) == expectedActorID else { return }
            link = ""
            onAccepted(result.workspaceID)
        } catch {
            failure = (error as? BrandTeamMembersError) ?? .unavailable
        }
    }

    private func message(for error: BrandTeamMembersError) -> String {
        switch error {
        case .invalidRequest: "Check the invitation link and try again."
        case .providerNotConfigured, .unavailable: "The invitation couldn’t be accepted. Try again."
        default: error.userMessage
        }
    }
}

private extension View {
    func teamMembersSurface(isDark: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        return self
            .background(
                isDark
                    ? AnyShapeStyle(CosignTheme.darkSurface)
                    : AnyShapeStyle(CosignTheme.contentGlassWash),
                in: shape
            )
            .overlay {
                shape.strokeBorder(
                    isDark
                        ? AnyShapeStyle(CosignTheme.darkSoftBorder)
                        : AnyShapeStyle(CosignTheme.contentGlassBorder),
                    lineWidth: 1
                )
            }
    }
}
