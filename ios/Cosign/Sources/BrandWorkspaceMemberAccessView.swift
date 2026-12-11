import SwiftUI
import Supabase
import Security

struct BrandWorkspaceMemberAccessRecord: Decodable, Identifiable {
    let member_user_id: UUID
    let email: String?
    let can_view_campaigns: Bool
    let can_edit_campaigns: Bool
    let can_review_applications: Bool
    let can_approve_deliverables: Bool
    let can_message_creators: Bool
    let can_view_budget: Bool
    let can_manage_spend: Bool
    let can_invite_members: Bool
    let campaign_ids: [UUID]
    let access_version: Int64
    let team_version: Int64

    var id: UUID { member_user_id }

    var permissions: [String: Bool] {
        [
            "can_view_campaigns": can_view_campaigns,
            "can_edit_campaigns": can_edit_campaigns,
            "can_review_applications": can_review_applications,
            "can_approve_deliverables": can_approve_deliverables,
            "can_message_creators": can_message_creators,
            "can_view_budget": can_view_budget,
            "can_manage_spend": can_manage_spend,
            "can_invite_members": can_invite_members
        ]
    }
}

struct BrandWorkspaceCampaignAccessTarget: Decodable, Identifiable {
    let campaign_id: UUID
    let title: String?
    let campaign_type: String
    let campaign_state: String

    var id: UUID { campaign_id }
    var displayTitle: String { title?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? "Untitled campaign" }
}

struct BrandWorkspaceMemberAccessAttempt: Codable, Equatable {
    struct Scope: Codable, Hashable {
        let workspaceID: UUID
        let memberID: UUID
        let actorID: UUID
    }

    static let emptyPermissions = Dictionary(uniqueKeysWithValues: [
        "can_view_campaigns", "can_edit_campaigns", "can_review_applications",
        "can_approve_deliverables", "can_message_creators", "can_view_budget",
        "can_manage_spend", "can_invite_members"
    ].map { ($0, false) })

    let scope: Scope
    let teamVersion: Int64
    let accessVersion: Int64
    let permissions: [String: Bool]
    let campaignIDs: [UUID]
    let requestID: UUID

    var isValid: Bool {
        teamVersion > 0 && (0..<Int64.max).contains(accessVersion) &&
            Set(permissions.keys) == Set(Self.emptyPermissions.keys) &&
            campaignIDs.count <= 100 && Set(campaignIDs).count == campaignIDs.count
    }

    func matchesReceipt(memberID: UUID, version: Int64) -> Bool {
        isValid && memberID == scope.memberID && version == accessVersion + 1
    }

    static func isVersionOrScopeRejection(code: String?, message: String) -> Bool {
        switch (code, message) {
        case ("40001", "brand_workspace_team_version_changed"), ("40001", "brand_workspace_access_version_changed"),
             ("42501", "brand_workspace_access_member_unavailable"), ("42501", "brand_workspace_access_campaign_unavailable"):
            true
        default: false
        }
    }
}

@MainActor private enum BrandWorkspaceMemberAccessAttemptStore {
    enum StoreError: Error { case unavailable, conflictingAttempt }

    private static func query(_ scope: BrandWorkspaceMemberAccessAttempt.Scope) throws -> [String: Any] {
        guard let backend = Bundle.main.object(forInfoDictionaryKey: "COSIGN_SUPABASE_URL") as? String,
              !backend.isEmpty else { throw StoreError.unavailable }
        let account = [backend, scope.workspaceID.uuidString, scope.memberID.uuidString, scope.actorID.uuidString]
            .joined(separator: "|")
        return [kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: "com.cosign.brand-member-access-attempt",
                kSecAttrAccount as String: account]
    }

    static func load(_ scope: BrandWorkspaceMemberAccessAttempt.Scope) throws -> BrandWorkspaceMemberAccessAttempt? {
        var request = try query(scope)
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data,
              let attempt = try? JSONDecoder().decode(BrandWorkspaceMemberAccessAttempt.self, from: data),
              attempt.scope == scope, attempt.isValid else { throw StoreError.unavailable }
        return attempt
    }

    static func save(_ attempt: BrandWorkspaceMemberAccessAttempt) throws {
        guard attempt.isValid else { throw StoreError.unavailable }
        var item = try query(attempt.scope)
        item[kSecValueData as String] = try JSONEncoder().encode(attempt)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(item as CFDictionary, nil)
        if status == errSecDuplicateItem {
            guard try load(attempt.scope) == attempt else { throw StoreError.conflictingAttempt }
        } else if status != errSecSuccess {
            throw StoreError.unavailable
        }
    }

    static func clear(_ attempt: BrandWorkspaceMemberAccessAttempt) throws {
        guard let saved = try load(attempt.scope) else { return }
        guard saved == attempt else { throw StoreError.conflictingAttempt }
        let status = SecItemDelete(try query(attempt.scope) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw StoreError.unavailable }
    }
}

private struct BrandWorkspaceAccessListParameters: Encodable {
    let p_workspace_id: UUID
}

private struct BrandWorkspaceAccessSaveParameters: Encodable {
    let p_workspace_id: UUID
    let p_member_user_id: UUID
    let p_expected_team_version: Int64
    let p_expected_access_version: Int64
    let p_permissions: [String: Bool]
    let p_campaign_ids: [UUID]
    let p_request_id: UUID
}

private struct BrandWorkspaceAccessSaveReceipt: Decodable {
    let member_user_id: UUID
    let access_version: Int64
}

enum BrandWorkspaceMemberAccessService {
    private static func requestClients(
        expectedActorID: UUID
    ) async throws -> (auth: SupabaseClient, request: SupabaseClient) {
        let auth = try CosignBackend.client
        let session = try await auth.auth.session
        guard session.user.id == expectedActorID,
              auth.auth.currentSession?.user.id == expectedActorID else {
            throw BrandTeamMembersError.actorChanged
        }
        return (auth, try CosignBackend.client(accessToken: session.accessToken))
    }

    static func load(
        workspaceID: UUID,
        expectedActorID: UUID
    ) async throws -> ([BrandWorkspaceMemberAccessRecord], [BrandWorkspaceCampaignAccessTarget]) {
        let (auth, request) = try await requestClients(expectedActorID: expectedActorID)
        let access: [BrandWorkspaceMemberAccessRecord] = try await request
            .rpc("list_brand_workspace_member_access", params: BrandWorkspaceAccessListParameters(
                p_workspace_id: workspaceID
            ))
            .execute()
            .value
        let campaigns: [BrandWorkspaceCampaignAccessTarget] = try await request
            .rpc("list_brand_workspace_campaign_access_targets", params: BrandWorkspaceAccessListParameters(
                p_workspace_id: workspaceID
            ))
            .execute()
            .value
        guard auth.auth.currentSession?.user.id == expectedActorID else {
            throw BrandTeamMembersError.actorChanged
        }
        guard access.count <= 500, campaigns.count <= 500,
              Set(access.map(\.member_user_id)).count == access.count,
              Set(campaigns.map(\.campaign_id)).count == campaigns.count,
              access.allSatisfy({ $0.access_version >= 0 && $0.team_version > 0 }) else {
            throw BrandTeamMembersError.invalidMembership
        }
        return (access, campaigns)
    }

    static func save(_ attempt: BrandWorkspaceMemberAccessAttempt) async throws {
        guard attempt.isValid else { throw BrandTeamMembersError.invalidRequest }
        let expectedActorID = attempt.scope.actorID
        let (auth, request) = try await requestClients(expectedActorID: expectedActorID)
        let receipt: [BrandWorkspaceAccessSaveReceipt] = try await request
            .rpc("set_brand_workspace_member_access", params: BrandWorkspaceAccessSaveParameters(
                p_workspace_id: attempt.scope.workspaceID,
                p_member_user_id: attempt.scope.memberID,
                p_expected_team_version: attempt.teamVersion,
                p_expected_access_version: attempt.accessVersion,
                p_permissions: attempt.permissions,
                p_campaign_ids: attempt.campaignIDs,
                p_request_id: attempt.requestID
            ))
            .execute()
            .value
        guard receipt.count == 1,
              attempt.matchesReceipt(memberID: receipt[0].member_user_id, version: receipt[0].access_version) else {
            throw BrandTeamMembersError.invalidMembership
        }
        guard auth.auth.currentSession?.user.id == expectedActorID else {
            throw BrandTeamMembersError.actorChanged
        }
    }
}

struct BrandWorkspaceMemberAccessView: View {
    let workspaceID: UUID
    let memberID: UUID
    let memberEmail: String?
    let teamVersion: Int64
    let expectedActorID: UUID
    let ownerScopeIsCurrent: Bool
    let appearance: CosignAppearance

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @State private var accessVersion: Int64 = 0
    @State private var campaignTargets: [BrandWorkspaceCampaignAccessTarget] = []
    @State private var selectedCampaignIDs = Set<UUID>()
    @State private var permissions = BrandWorkspaceMemberAccessAttempt.emptyPermissions
    @State private var hasLoadedAccess = false
    @State private var loadedScope: BrandWorkspaceMemberAccessAttempt.Scope?
    @State private var pendingAttempt: BrandWorkspaceMemberAccessAttempt?
    @State private var accessGeneration = 0
    @State private var loading = true
    @State private var saving = false
    @State private var errorMessage: String?
    @State private var didSave = false

    private var dark: Bool { colorScheme == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var accent: Color { dark ? CosignTheme.darkAppearanceAccent : CosignTheme.appearanceAccent }
    private var appearanceScheme: ColorScheme? {
        switch appearance {
        case .light: .light
        case .dark: .dark
        case .system: nil
        }
    }
    private var hasCampaignScope: Bool {
        ["can_view_campaigns", "can_edit_campaigns", "can_review_applications",
         "can_approve_deliverables", "can_message_creators", "can_view_budget",
         "can_manage_spend"].contains { permissions[$0] == true }
    }
    private var scope: BrandWorkspaceMemberAccessAttempt.Scope {
        .init(workspaceID: workspaceID, memberID: memberID, actorID: expectedActorID)
    }
    private var sessionMatchesOwner: Bool {
        (try? CosignBackend.client.auth.currentSession?.user.id) == expectedActorID
    }
    private var canSave: Bool {
        ownerScopeIsCurrent && hasLoadedAccess && sessionMatchesOwner && loadedScope == scope && !loading && !saving &&
            (pendingAttempt != nil || (selectedCampaignIDs.count <= 100 && (!hasCampaignScope || !selectedCampaignIDs.isEmpty)))
    }

    var body: some View {
        NavigationStack {
            ZStack {
                CosignWorkspaceBackground(isDark: dark)
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        CosignWorkspacePageHeading(
                            title: "Member access",
                            detail: sessionMatchesOwner && ownerScopeIsCurrent ? memberEmail : nil,
                            isDark: dark
                        )
                        if !sessionMatchesOwner || !ownerScopeIsCurrent {
                            Text("Workspace access is unavailable. Reopen Team members to check your access.")
                                .font(.subheadline).foregroundStyle(muted)
                        } else if loading {
                            ProgressView("Loading access…")
                                .frame(maxWidth: .infinity, minHeight: 140)
                                .memberAccessSurface(isDark: dark)
                        } else if hasLoadedAccess, loadedScope == scope {
                            if pendingAttempt != nil {
                                Text("An access update is awaiting confirmation. Retry to send the same request.")
                                    .font(.subheadline).foregroundStyle(muted)
                                    .accessibilityIdentifier("brand.team.access.pending")
                            } else {
                                editableAccess
                            }
                            Button(action: save) {
                                HStack {
                                    Spacer()
                                    if saving { ProgressView().tint(.white) }
                                    Text(saving ? "Saving…" : (pendingAttempt == nil ? "Save access" : "Retry access update"))
                                        .font(.subheadline.weight(.semibold))
                                    Spacer()
                                }
                                .frame(minHeight: 48)
                                .foregroundStyle(.white)
                                .background(accent, in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .disabled(!canSave)
                            .opacity(canSave ? 1 : 0.58)
                            .accessibilityIdentifier("brand.team.access.save")
                        } else {
                            Button("Retry loading access") { Task { await load() } }
                                .buttonStyle(.bordered)
                                .frame(minHeight: 44)
                                .accessibilityIdentifier("brand.team.access.retry")
                        }
                        if sessionMatchesOwner && ownerScopeIsCurrent, let errorMessage {
                            Label(errorMessage, systemImage: "exclamationmark.circle.fill")
                                .font(.subheadline)
                                .foregroundStyle(dark ? CosignTheme.darkWarningInk : CosignTheme.warningInk)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .frame(maxWidth: CosignTheme.workspaceContentMaxWidth, alignment: .leading)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .padding(.horizontal, CosignTheme.mobileContentInset)
                    .padding(.vertical, 20)
                }
                .scrollIndicators(.hidden)
            }
            .navigationTitle("Access")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Close") { dismiss() }
                        .disabled(saving)
                }
            }
            .alert("Access update confirmed", isPresented: $didSave) {
                Button("Done") { dismiss() }
            } message: {
                Text("The workspace recorded this request. Reopen Member access to see current permissions.")
            }
        }
        .preferredColorScheme(appearanceScheme)
        .task(id: scope) { await load() }
        .onDisappear { accessGeneration += 1 }
    }

    @ViewBuilder private var editableAccess: some View {
        permissionSection("Campaigns", detail: "Control which campaigns this teammate can open or edit.") {
            permissionToggle("View assigned campaigns", key: "can_view_campaigns")
            permissionToggle("Edit campaign briefs", key: "can_edit_campaigns")
        }
        permissionSection("Creator work", detail: "Review applicants, approve delivery, and message Creators.") {
            permissionToggle("Review applications", key: "can_review_applications")
            permissionToggle("Approve deliverables", key: "can_approve_deliverables")
            permissionToggle("Message Creators", key: "can_message_creators")
        }
        permissionSection("Budget", detail: "These permissions cover campaign budgets and spend only. Stripe payment methods stay with the account owner.") {
            permissionToggle("View campaign budget", key: "can_view_budget")
            permissionToggle("Manage campaign spend", key: "can_manage_spend")
        }
        permissionSection("Team", detail: "Workspace owners always retain full access.") {
            permissionToggle("Invite teammates", key: "can_invite_members")
        }
        campaignSection
        if hasCampaignScope && selectedCampaignIDs.isEmpty {
            Label("Select at least one campaign for these permissions.", systemImage: "info.circle")
                .font(.footnote)
                .foregroundStyle(muted)
        }
    }

    private var campaignSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Campaign assignments")
                    .font(.headline)
                    .foregroundStyle(ink)
                Text("Only selected campaigns are available to this teammate.")
                    .font(.subheadline)
                    .foregroundStyle(muted)
            }
            if campaignTargets.isEmpty {
                Text("No campaigns in this workspace yet. You can assign campaigns after creating one.")
                    .font(.subheadline)
                    .foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(campaignTargets) { campaign in
                    Button {
                        if selectedCampaignIDs.contains(campaign.id) {
                            selectedCampaignIDs.remove(campaign.id)
                        } else {
                            selectedCampaignIDs.insert(campaign.id)
                        }
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: selectedCampaignIDs.contains(campaign.id)
                                  ? "checkmark.circle.fill" : "circle")
                                .font(.title3)
                                .foregroundStyle(selectedCampaignIDs.contains(campaign.id) ? accent : muted)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(campaign.displayTitle)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(ink)
                                    .multilineTextAlignment(.leading)
                                Text("\(campaign.campaign_type.replacingOccurrences(of: "_", with: " ").capitalized) · \(campaign.campaign_state.replacingOccurrences(of: "_", with: " ").capitalized)")
                                    .font(.caption)
                                    .foregroundStyle(muted)
                            }
                            Spacer(minLength: 0)
                        }
                        .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("brand.team.access.campaign.\(campaign.id.uuidString.lowercased())")
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .memberAccessSurface(isDark: dark)
    }

    private func permissionSection<Content: View>(
        _ title: String,
        detail: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline).foregroundStyle(ink)
                Text(detail).font(.subheadline).foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .memberAccessSurface(isDark: dark)
    }

    private func permissionToggle(_ title: String, key: String) -> some View {
        Toggle(title, isOn: Binding(
            get: { permissions[key] == true },
            set: { enabled in
                permissions[key] = enabled
                if key == "can_view_campaigns", !enabled {
                    selectedCampaignIDs.removeAll()
                    for scopedKey in [
                        "can_edit_campaigns", "can_review_applications",
                        "can_approve_deliverables", "can_message_creators",
                        "can_view_budget", "can_manage_spend"
                    ] {
                        permissions[scopedKey] = false
                    }
                } else if enabled && key == "can_manage_spend" {
                    permissions["can_view_budget"] = true
                    permissions["can_view_campaigns"] = true
                } else if enabled && key != "can_invite_members" {
                    permissions["can_view_campaigns"] = true
                } else if key == "can_view_budget", !enabled {
                    permissions["can_manage_spend"] = false
                }
            }
        ))
        .font(.subheadline.weight(.medium))
        .tint(accent)
        .accessibilityIdentifier("brand.team.access.permission.\(key)")
    }

    @MainActor private func load() async {
        accessGeneration += 1
        let request = accessGeneration
        let requestedScope = scope
        loading = true
        saving = false
        hasLoadedAccess = false
        loadedScope = nil
        pendingAttempt = nil
        errorMessage = nil
        defer {
            if request == accessGeneration { loading = false }
        }
        guard ownerScopeIsCurrent, sessionMatchesOwner, !Task.isCancelled else { return }
        do {
            let (records, campaigns) = try await BrandWorkspaceMemberAccessService.load(
                workspaceID: workspaceID,
                expectedActorID: expectedActorID
            )
            guard request == accessGeneration, requestedScope == scope, sessionMatchesOwner, !Task.isCancelled else { return }
            guard let record = records.first(where: { $0.member_user_id == requestedScope.memberID }) else {
                errorMessage = "This teammate is no longer available for workspace access changes."
                return
            }
            guard record.team_version == teamVersion else { throw BrandTeamMembersError.versionChanged }
            pendingAttempt = try BrandWorkspaceMemberAccessAttemptStore.load(requestedScope)
            accessVersion = record.access_version
            permissions = record.permissions
            selectedCampaignIDs = Set(record.campaign_ids)
            campaignTargets = campaigns
            loadedScope = requestedScope
            hasLoadedAccess = true
        } catch {
            guard request == accessGeneration, requestedScope == scope, sessionMatchesOwner, !Task.isCancelled else { return }
            errorMessage = error is BrandWorkspaceMemberAccessAttemptStore.StoreError
                ? "The saved access request couldn’t be read. Retry loading access."
                : BrandTeamMembersError.mapped(from: error).userMessage
        }
    }

    @MainActor private func save() {
        guard canSave else { return }
        let attempt = pendingAttempt ?? BrandWorkspaceMemberAccessAttempt(
            scope: scope, teamVersion: teamVersion, accessVersion: accessVersion, permissions: permissions,
            campaignIDs: selectedCampaignIDs.sorted { $0.uuidString < $1.uuidString }, requestID: UUID()
        )
        guard attempt.scope == scope else { return }
        do {
            try BrandWorkspaceMemberAccessAttemptStore.save(attempt)
        } catch {
            pendingAttempt = try? BrandWorkspaceMemberAccessAttemptStore.load(scope)
            errorMessage = "The access update couldn’t be saved on this device. Try again."
            return
        }
        pendingAttempt = attempt
        let request = accessGeneration
        saving = true
        errorMessage = nil
        Task {
            defer {
                if request == accessGeneration { saving = false }
            }
            do {
                try await BrandWorkspaceMemberAccessService.save(attempt)
                guard isCurrentAttempt(attempt, generation: request) else { return }
                try BrandWorkspaceMemberAccessAttemptStore.clear(attempt)
                pendingAttempt = nil
                hasLoadedAccess = false
                loadedScope = nil
                didSave = true
            } catch {
                guard isCurrentAttempt(attempt, generation: request) else { return }
                if let server = error as? PostgrestError,
                   BrandWorkspaceMemberAccessAttempt.isVersionOrScopeRejection(code: server.code, message: server.message) {
                    discardRejectedAttempt(attempt)
                } else if BrandTeamMembersError.mapped(from: error) == .ownerRequired {
                    hasLoadedAccess = false
                    loadedScope = nil
                    errorMessage = BrandTeamMembersError.ownerRequired.userMessage
                } else {
                    errorMessage = "Cosign couldn’t confirm this access update. Retry to use the saved request."
                }
            }
        }
    }

    private func isCurrentAttempt(_ attempt: BrandWorkspaceMemberAccessAttempt, generation: Int) -> Bool {
        generation == accessGeneration && attempt.scope == scope && pendingAttempt == attempt &&
            sessionMatchesOwner && !Task.isCancelled
    }

    private func discardRejectedAttempt(_ attempt: BrandWorkspaceMemberAccessAttempt) {
        do {
            try BrandWorkspaceMemberAccessAttemptStore.clear(attempt)
            pendingAttempt = nil
            hasLoadedAccess = false
            loadedScope = nil
            errorMessage = "Team access changed. Reopen this teammate from Team members before trying again."
        } catch {
            errorMessage = "The saved update couldn’t be cleared on this device. Retry access update."
        }
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}

private extension View {
    func memberAccessSurface(isDark: Bool) -> some View {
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
