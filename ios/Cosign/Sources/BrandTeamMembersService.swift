import Foundation
import Supabase

struct BrandTeamMemberSnapshot: Equatable {
    let workspaceID: UUID
    let actorUserID: UUID
    let role: String?
    let isRevoked: Bool
    let canInviteMembers: Bool

    var canReadRoster: Bool { role != nil && !isRevoked && canInviteMembers }
    var canManageTeam: Bool {
        canReadRoster && BrandTeamMembersPolicy.canManage(role: role, isRevoked: isRevoked)
    }

    func withoutRosterAccess() -> Self {
        Self(workspaceID: workspaceID, actorUserID: actorUserID, role: role,
             isRevoked: isRevoked, canInviteMembers: false)
    }

    func confirmedByRoster(_ entries: [BrandTeamMemberEntry]) -> Self? {
        guard canReadRoster,
              let actor = entries.first(where: { $0.isActiveMember && $0.user_id == actorUserID }) else {
            return nil
        }
        return Self(workspaceID: workspaceID, actorUserID: actorUserID, role: actor.role,
                    isRevoked: false, canInviteMembers: true)
    }
}

struct BrandTeamMemberEntry: Decodable, Equatable, Identifiable {
    enum Kind: String, Decodable { case member, invitation }

    let entry_type: Kind
    let entry_id: UUID
    let user_id: UUID?
    let email: String?
    let role: String
    let status: String
    let created_at: String
    let expires_at: String?
    let version: Int64

    var id: UUID { entry_id }
    var isActiveMember: Bool { entry_type == .member && status == "active" }
    var isManageableInvitation: Bool {
        // The owner list returns active invites as `sending`/`pending`, and
        // maps expired active invites to `expired`. Keep expired entries
        // visible so the owner can resend them from the invitation menu.
        entry_type == .invitation && ["sending", "pending", "delivery_failed", "expired"].contains(status)
    }
    var isPendingInvitation: Bool {
        entry_type == .invitation && ["sending", "pending", "delivery_failed"].contains(status)
    }
}

private struct BrandTeamMembershipRow: Decodable {
    let workspace_id: UUID
    let user_id: UUID
    let role: String
    let revoked_at: String?
}

private struct BrandTeamCapabilityParameters: Encodable {
    let p_workspace_id: UUID
}

private struct BrandTeamCapabilityRow: Decodable {
    let can_invite_members: Bool
}

private struct BrandTeamListParameters: Encodable {
    let p_workspace_id: UUID
}

private struct BrandTeamInvitationSendRequest: Encodable {
    let action = "send"
    let workspace_id: UUID
    let email: String
    let request_id: UUID
}

private struct BrandTeamInvitationAcceptRequest: Encodable {
    let action = "accept"
    let token: String
}

private struct BrandTeamCancelInvitationParameters: Encodable {
    let p_workspace_id: UUID
    let p_invitation_id: UUID
    let p_expected_version: Int64
    let p_request_id: UUID
}

private struct BrandTeamMemberRoleParameters: Encodable {
    let p_workspace_id: UUID
    let p_member_user_id: UUID
    let p_role: String
    let p_expected_version: Int64
    let p_request_id: UUID
}

private struct BrandWorkspaceOwnershipTransferParameters: Encodable {
    let p_workspace_id: UUID
    let p_new_owner_user_id: UUID
    let p_expected_member_version: Int64
    let p_request_id: UUID
}

private struct BrandTeamRemoveMemberParameters: Encodable {
    let p_workspace_id: UUID
    let p_member_user_id: UUID
    let p_expected_version: Int64
    let p_request_id: UUID
}

private struct BrandTeamInvitationResponse: Decodable {
    let status: String
    let invitation_id: UUID
    let expires_at: String
}

private struct BrandTeamAcceptResponse: Decodable {
    let status: String
    let invitation_id: UUID
    let workspace_id: UUID
}

private struct BrandTeamMutationReceipt: Decodable {
    let invitation_id: UUID?
    let member_user_id: UUID?
    let status: String?
    let role: String?
    let version: Int64
}

struct BrandWorkspaceOwnershipTransferReceipt: Decodable {
    let status: String
    let workspace_id: UUID
    let previous_owner_user_id: UUID
    let new_owner_user_id: UUID
    let previous_owner_version: Int64
    let new_owner_version: Int64
}

private struct BrandTeamErrorResponse: Decodable {
    let error: String?
    let invitation_id: UUID?
}

enum BrandTeamMembersError: Error, Equatable {
    case unavailable
    case invalidMembership
    case actorChanged
    case invalidRequest
    case authRequired
    case ownerRequired
    case providerNotConfigured
    case deliveryFailed
    case emailMismatch
    case accountRoleConflict
    case alreadyMember
    case versionChanged
    case lastOwner
    case recentAuthenticationRequired
    case transferTargetUnavailable
    case transferRequestConflict
    case requestConflict
    case invitationUnavailable

    /// These errors are raised before the transfer transaction commits. The
    /// device can discard its saved idempotency attempt and let the owner
    /// correct the issue or reauthenticate before starting a fresh transfer.
    var guaranteesOwnershipTransferDidNotCommit: Bool {
        switch self {
        case .invalidRequest, .authRequired, .ownerRequired,
             .versionChanged, .recentAuthenticationRequired,
             .transferTargetUnavailable:
            true
        case .unavailable, .invalidMembership, .actorChanged,
             .providerNotConfigured, .deliveryFailed, .emailMismatch,
             .accountRoleConflict, .alreadyMember, .lastOwner,
             .transferRequestConflict, .requestConflict, .invitationUnavailable:
            false
        }
    }

    var userMessage: String {
        switch self {
        case .unavailable:
            "Team access couldn’t load. Try again."
        case .invalidMembership:
            "Team access couldn’t be verified. Try again."
        case .actorChanged:
            "Your sign-in changed. Reload team access."
        case .invalidRequest:
            "Check the email address and try again."
        case .authRequired:
            "Sign in again to manage this Brand workspace."
        case .ownerRequired:
            "Only an active workspace owner can manage team access."
        case .providerNotConfigured:
            "Invitation email is not available right now. Try again later."
        case .deliveryFailed:
            "The invitation email could not be delivered. Send a new invitation to retry."
        case .emailMismatch:
            "Sign in with the verified email address that received this invitation."
        case .accountRoleConflict:
            "This Cosign account is set up as a Creator or staff account and can’t join a Brand workspace."
        case .alreadyMember:
            "This account already has access to this workspace."
        case .versionChanged:
            "Team access changed since you opened this page. Refresh and try again."
        case .lastOwner:
            "This workspace needs at least one active owner."
        case .recentAuthenticationRequired:
            "Sign in again, then retry the ownership transfer."
        case .transferTargetUnavailable:
            "Choose an active teammate with a verified email and a Brand account."
        case .transferRequestConflict:
            "This transfer request could not be confirmed. Refresh the team list before trying again."
        case .requestConflict:
            "This action could not be confirmed. Refresh the team list before trying again."
        case .invitationUnavailable:
            "This invitation is unavailable. Ask the workspace owner to send a new one."
        }
    }

    static func mapped(from error: Error) -> Self {
        if let known = error as? Self { return known }
        if let auth = error as? AuthError,
           [.sessionNotFound, .sessionExpired, .refreshTokenNotFound].contains(auth.errorCode) {
            return .authRequired
        }
        if let postgrest = error as? PostgrestError {
            let message = "\(postgrest.message) \(postgrest.details ?? "")".lowercased()
            return map(code: postgrest.code, message: message)
        }
        if let functionError = error as? FunctionsError,
           case let .httpError(_, data) = functionError,
           let response = try? JSONDecoder().decode(BrandTeamErrorResponse.self, from: data) {
            return map(code: nil, message: response.error ?? "")
        }
        return .unavailable
    }

    private static func map(code: String?, message: String) -> Self {
        switch message {
        case let value where value.contains("authentication_required") || value.contains("auth_required"):
            .authRequired
        case let value where value.contains("brand_workspace_owner_required") || value.contains("owner_required"):
            .ownerRequired
        case let value where value.contains("brand_workspace_invitation_email_mismatch") || value.contains("email_mismatch"):
            .emailMismatch
        case let value where value.contains("account_role_conflict"):
            .accountRoleConflict
        case let value where value.contains("brand_workspace_member_already_active") || value.contains("already_a_member"):
            .alreadyMember
        case let value where value.contains("brand_workspace_team_version_changed") || value.contains("version_changed"):
            .versionChanged
        case let value where value.contains("brand_workspace_last_owner_required") || value.contains("last_owner"):
            .lastOwner
        case let value where value.contains("brand_workspace_transfer_reauthentication_required"):
            .recentAuthenticationRequired
        case let value where value.contains("brand_workspace_transfer_target_unavailable"):
            .transferTargetUnavailable
        case let value where value.contains("brand_workspace_transfer_request_conflict"):
            .transferRequestConflict
        case let value where value.contains("brand_workspace_invitation_request_conflict") || value.contains("request_conflict"):
            .requestConflict
        case let value where value.contains("brand_workspace_invitation_unavailable") || value.contains("invalid_invitation"):
            .invitationUnavailable
        case let value where value.contains("delivery_failed"):
            .deliveryFailed
        case let value where value.contains("provider_not_configured"):
            .providerNotConfigured
        case let value where value.contains("invalid_brand_workspace") || value.contains("invalid_request"):
            .invalidRequest
        default:
            switch code {
            case "28000", "PGRST301", "PGRST302", "PGRST303": .authRequired
            case "42501": .ownerRequired
            case "40001": .versionChanged
            default: .unavailable
            }
        }
    }
}

enum BrandTeamMembersPolicy {
    static func membershipMatches(
        requestedWorkspaceID: UUID,
        requestedActorID: UUID,
        membershipWorkspaceID: UUID,
        membershipActorID: UUID
    ) -> Bool {
        requestedWorkspaceID == membershipWorkspaceID &&
            requestedActorID == membershipActorID
    }

    static func responseIsCurrent(
        expectedWorkspaceID: UUID,
        currentWorkspaceID: UUID,
        expectedActorID: UUID,
        currentActorID: UUID?,
        requestGeneration: Int,
        currentGeneration: Int,
        isCancelled: Bool
    ) -> Bool {
        !isCancelled && expectedWorkspaceID == currentWorkspaceID &&
            expectedActorID == currentActorID &&
            requestGeneration == currentGeneration
    }

    static func roleTitle(_ role: String) -> String {
        switch role.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "owner": "Owner"
        case "member": "Member"
        case "editor": "Editor"
        default: "Workspace member"
        }
    }

    static func invitationToken(from input: String) -> String? {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if isValidInvitationToken(value) { return value }
        guard let url = URLComponents(string: value),
              url.path == "/app/brand/team",
              let workspace = url.queryItems?.first(where: { $0.name == "workspace" })?.value,
              UUID(uuidString: workspace) != nil,
              let fragment = url.fragment else { return nil }
        let token = URLComponents(string: "?\(fragment)")?.queryItems?
            .first(where: { $0.name == "token" })?.value
        return token.flatMap { isValidInvitationToken($0) ? $0 : nil }
    }

    static func isValidInvitationToken(_ token: String) -> Bool {
        token.range(of: "^[A-Za-z0-9_-]{43}$", options: .regularExpression) != nil
    }

    static func canManage(role: String?, isRevoked: Bool) -> Bool {
        role?.lowercased() == "owner" && !isRevoked
    }

    static func activeOwnerCount(in entries: [BrandTeamMemberEntry]) -> Int {
        entries.filter { $0.isActiveMember && $0.role == "owner" }.count
    }

    static func preservesLastOwner(
        targetRole: String, targetStatus: String, activeOwnerCount: Int
    ) -> Bool {
        targetRole == "owner" && targetStatus == "active" && activeOwnerCount <= 1
    }

    static func validTeamEntries(_ entries: [BrandTeamMemberEntry]) -> Bool {
        guard entries.count <= 500,
              Set(entries.map(\.entry_id)).count == entries.count else { return false }
        return entries.allSatisfy { entry in
            entry.version > 0 && validTimestamp(entry.created_at)
                && (entry.expires_at.map(validTimestamp) ?? true)
                && isValidRosterEntry(entry)
        }
    }

    private static func isValidRosterEntry(_ entry: BrandTeamMemberEntry) -> Bool {
        switch entry.entry_type {
        case .member:
            return entry.user_id != nil
                && ["owner", "member", "editor"].contains(entry.role)
                && ["active", "revoked"].contains(entry.status)
                && entry.expires_at == nil
        case .invitation:
            guard entry.user_id == nil,
                  entry.role == "member",
                  ["sending", "pending", "delivery_failed", "expired"].contains(entry.status),
                  let email = entry.email,
                  isNormalizedInvitationEmail(email),
                  let expiresAt = entry.expires_at else { return false }
            return validTimestamp(expiresAt)
        }
    }

    static func isValidEmail(_ email: String) -> Bool {
        email.unicodeScalars.count <= 320
            && email.range(of: "^[^\\s@]+@[^\\s@]+\\.[^\\s@]+$", options: .regularExpression) != nil
    }

    static func isNormalizedInvitationEmail(_ email: String) -> Bool {
        email == email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            && isValidEmail(email)
    }

    static func validTimestamp(_ value: String) -> Bool {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: value) != nil || ISO8601DateFormatter().date(from: value) != nil
    }
}

private struct BrandTeamRequestContext {
    let authClient: SupabaseClient
    let requestClient: SupabaseClient
    let actorUserID: UUID
}

struct BrandOwnedWorkspace: Decodable, Identifiable {
    private struct Profile: Decodable {
        let display_name: String
    }

    let id: UUID
    private let profile: Profile?

    var displayName: String {
        if let name = profile?.display_name.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
            return name
        }
        return "Brand workspace \(id.uuidString.prefix(8))"
    }
}

enum BrandTeamMembersService {
    static var onboardingInvitationAvailable: Bool {
        !CosignBackend.isProduction
            && CosignBackend.deskEnabled(previewFlag: "COSIGN_ENABLE_BRAND_DESK_PREVIEW")
    }

    static func authenticatedActorID() async throws -> UUID {
        do {
            return try await CosignBackend.client.auth.session.user.id
        } catch {
            throw BrandTeamMembersError.mapped(from: error)
        }
    }

    static func loadOwnedWorkspaces(expectedActorID: UUID) async throws -> [BrandOwnedWorkspace] {
        let context = try await requestContext(expectedActorID: expectedActorID)
        var workspaces: [BrandOwnedWorkspace] = []
        let pageSize = 100
        do {
            while true {
                try Task.checkCancellation()
                try await verifyOwner(context, expectedActorID: expectedActorID)
                let page: [BrandOwnedWorkspace] = try await context.requestClient
                    .from("brand_workspaces")
                    .select("id,profile:profiles(display_name),owner:brand_memberships!inner(user_id)")
                    .eq("created_by_user_id", value: expectedActorID.uuidString)
                    .eq("owner.user_id", value: expectedActorID.uuidString)
                    .eq("owner.role", value: "owner")
                    .is("owner.revoked_at", value: nil)
                    .order("id")
                    .range(from: workspaces.count, to: workspaces.count + pageSize - 1)
                    .execute()
                    .value
                try await verifyOwner(context, expectedActorID: expectedActorID)
                workspaces.append(contentsOf: page)
                if page.count < pageSize { break }
            }
            guard Set(workspaces.map(\.id)).count == workspaces.count else {
                throw BrandTeamMembersError.invalidMembership
            }
            return workspaces.sorted { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }
        } catch {
            throw BrandTeamMembersError.mapped(from: error)
        }
    }

    static func load(workspaceID: UUID, expectedActorID: UUID? = nil) async throws -> BrandTeamMemberSnapshot {
        let context = try await requestContext(expectedActorID: expectedActorID)
        do {
            let membership: BrandTeamMembershipRow? = try await context.requestClient
                .from("brand_memberships")
                .select("workspace_id,user_id,role,revoked_at")
                .eq("workspace_id", value: workspaceID.uuidString)
                .eq("user_id", value: context.actorUserID.uuidString)
                .maybeSingle()
                .execute()
                .value
            let capabilities: [BrandTeamCapabilityRow] = try await context.requestClient
                .rpc("get_brand_workspace_team_capabilities", params: BrandTeamCapabilityParameters(
                    p_workspace_id: workspaceID
                ))
                .execute()
                .value
            try await verifyOwner(context, expectedActorID: context.actorUserID)

            if let membership,
               !BrandTeamMembersPolicy.membershipMatches(
                    requestedWorkspaceID: workspaceID,
                    requestedActorID: context.actorUserID,
                    membershipWorkspaceID: membership.workspace_id,
                    membershipActorID: membership.user_id
               ) {
                throw BrandTeamMembersError.invalidMembership
            }

            return BrandTeamMemberSnapshot(
                workspaceID: workspaceID,
                actorUserID: context.actorUserID,
                role: membership?.role,
                isRevoked: membership?.revoked_at != nil,
                canInviteMembers: capabilities.first?.can_invite_members ?? false
            )
        } catch {
            throw BrandTeamMembersError.mapped(from: error)
        }
    }

    static func list(workspaceID: UUID, expectedActorID: UUID) async throws -> [BrandTeamMemberEntry] {
        let context = try await requestContext(expectedActorID: expectedActorID)
        do {
            let entries: [BrandTeamMemberEntry] = try await context.requestClient
                .rpc("list_brand_workspace_team", params: BrandTeamListParameters(
                    p_workspace_id: workspaceID
                ))
                .execute()
                .value
            guard BrandTeamMembersPolicy.validTeamEntries(entries) else {
                throw BrandTeamMembersError.invalidMembership
            }
            try await verifyOwner(context, expectedActorID: expectedActorID)
            return entries
        } catch {
            throw BrandTeamMembersError.mapped(from: error)
        }
    }

    static func sendInvitation(
        workspaceID: UUID, email: String, requestID: UUID, expectedActorID: UUID
    ) async throws -> BrandTeamMemberInvitationResult {
        let normalizedEmail = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard BrandTeamMemberInvitationResult.isValidEmail(normalizedEmail) else {
            throw BrandTeamMembersError.invalidRequest
        }
        let context = try await requestContext(expectedActorID: expectedActorID)
        do {
            let result: BrandTeamInvitationResponse = try await context.requestClient.functions.invoke(
                "brand-team-invitations",
                options: .init(body: BrandTeamInvitationSendRequest(
                    workspace_id: workspaceID,
                    email: normalizedEmail,
                    request_id: requestID
                ))
            )
            guard ["sent", "already_sent", "sending", "expired", "cancelled", "superseded", "accepted"].contains(result.status),
                  BrandTeamMembersPolicy.validTimestamp(result.expires_at) else {
                throw BrandTeamMembersError.unavailable
            }
            try await verifyOwner(context, expectedActorID: expectedActorID)
            return BrandTeamMemberInvitationResult(
                status: result.status,
                invitationID: result.invitation_id,
                expiresAt: result.expires_at
            )
        } catch {
            throw BrandTeamMembersError.mapped(from: error)
        }
    }

    static func acceptInvitation(token: String, expectedActorID: UUID) async throws -> (invitationID: UUID, workspaceID: UUID) {
        guard BrandTeamMembersPolicy.isValidInvitationToken(token) else {
            throw BrandTeamMembersError.invalidRequest
        }
        let context = try await requestContext(expectedActorID: expectedActorID)
        do {
            let result: BrandTeamAcceptResponse = try await context.requestClient.functions.invoke(
                "brand-team-invitations",
                options: .init(body: BrandTeamInvitationAcceptRequest(token: token))
            )
            guard result.status == "accepted" else {
                throw BrandTeamMembersError.actorChanged
            }
            try await verifyOwner(context, expectedActorID: expectedActorID)
            return (result.invitation_id, result.workspace_id)
        } catch {
            throw BrandTeamMembersError.mapped(from: error)
        }
    }

    static func cancelInvitation(
        _ entry: BrandTeamMemberEntry, workspaceID: UUID,
        requestID: UUID, expectedActorID: UUID
    ) async throws {
        guard entry.entry_type == .invitation, entry.isPendingInvitation else {
            throw BrandTeamMembersError.invalidRequest
        }
        let context = try await requestContext(expectedActorID: expectedActorID)
        do {
            let rows: [BrandTeamMutationReceipt] = try await context.requestClient
                .rpc("cancel_brand_workspace_invitation", params: BrandTeamCancelInvitationParameters(
                    p_workspace_id: workspaceID,
                    p_invitation_id: entry.entry_id,
                    p_expected_version: entry.version,
                    p_request_id: requestID
                ))
                .execute()
                .value
            guard rows.first?.invitation_id == entry.entry_id,
                  rows.first?.status == "cancelled",
                  rows.first?.version ?? 0 > entry.version else {
                throw BrandTeamMembersError.actorChanged
            }
            try await verifyOwner(context, expectedActorID: expectedActorID)
        } catch {
            throw BrandTeamMembersError.mapped(from: error)
        }
    }

    static func setMemberRole(
        _ entry: BrandTeamMemberEntry, role: String, workspaceID: UUID,
        requestID: UUID, expectedActorID: UUID
    ) async throws {
        guard entry.entry_type == .member, entry.isActiveMember,
              ["owner", "member"].contains(role), let memberID = entry.user_id else {
            throw BrandTeamMembersError.invalidRequest
        }
        let context = try await requestContext(expectedActorID: expectedActorID)
        do {
            let rows: [BrandTeamMutationReceipt] = try await context.requestClient
                .rpc("set_brand_workspace_member_role", params: BrandTeamMemberRoleParameters(
                    p_workspace_id: workspaceID,
                    p_member_user_id: memberID,
                    p_role: role,
                    p_expected_version: entry.version,
                    p_request_id: requestID
                ))
                .execute()
                .value
            guard rows.first?.member_user_id == memberID,
                  rows.first?.role == role,
                  rows.first?.version ?? 0 >= entry.version else {
                throw BrandTeamMembersError.actorChanged
            }
            try await verifyOwner(context, expectedActorID: expectedActorID)
        } catch {
            throw BrandTeamMembersError.mapped(from: error)
        }
    }

    static func transferOwnership(
        targetUserID: UUID, expectedMemberVersion: Int64,
        workspaceID: UUID, requestID: UUID, expectedActorID: UUID
    ) async throws -> BrandWorkspaceOwnershipTransferReceipt {
        guard targetUserID != expectedActorID, expectedMemberVersion > 0 else {
            throw BrandTeamMembersError.invalidRequest
        }
        let context = try await requestContext(expectedActorID: expectedActorID)
        do {
            let rows: [BrandWorkspaceOwnershipTransferReceipt] = try await context.requestClient
                .rpc("transfer_brand_workspace_ownership", params: BrandWorkspaceOwnershipTransferParameters(
                    p_workspace_id: workspaceID,
                    p_new_owner_user_id: targetUserID,
                    p_expected_member_version: expectedMemberVersion,
                    p_request_id: requestID
                ))
                .execute()
                .value
            guard let receipt = rows.first,
                  ["transferred", "already_transferred"].contains(receipt.status),
                  receipt.workspace_id == workspaceID,
                  receipt.previous_owner_user_id == expectedActorID,
                  receipt.new_owner_user_id == targetUserID,
                  receipt.previous_owner_version > 0,
                  receipt.new_owner_version > 0 else {
                throw BrandTeamMembersError.actorChanged
            }
            let currentActorID = context.authClient.auth.currentSession?.user.id
            guard currentActorID == expectedActorID else {
                throw BrandTeamMembersError.actorChanged
            }
            return receipt
        } catch {
            throw BrandTeamMembersError.mapped(from: error)
        }
    }

    static func removeMember(
        _ entry: BrandTeamMemberEntry, workspaceID: UUID,
        requestID: UUID, expectedActorID: UUID
    ) async throws {
        guard entry.entry_type == .member, entry.isActiveMember,
              let memberID = entry.user_id else {
            throw BrandTeamMembersError.invalidRequest
        }
        let context = try await requestContext(expectedActorID: expectedActorID)
        do {
            let rows: [BrandTeamMutationReceipt] = try await context.requestClient
                .rpc("remove_brand_workspace_member", params: BrandTeamRemoveMemberParameters(
                    p_workspace_id: workspaceID,
                    p_member_user_id: memberID,
                    p_expected_version: entry.version,
                    p_request_id: requestID
                ))
                .execute()
                .value
            guard rows.first?.member_user_id == memberID,
                  rows.first?.status == "revoked",
                  rows.first?.version ?? 0 > entry.version else {
                throw BrandTeamMembersError.actorChanged
            }
            try await verifyOwner(context, expectedActorID: expectedActorID)
        } catch {
            throw BrandTeamMembersError.mapped(from: error)
        }
    }

    private static func requestContext(
        expectedActorID: UUID? = nil
    ) async throws -> BrandTeamRequestContext {
        do {
            let authClient = try CosignBackend.client
            let session = try await authClient.auth.session
            let sessionMatchesExpectedActor = expectedActorID.map { $0 == session.user.id } ?? true
            guard sessionMatchesExpectedActor else {
                throw BrandTeamMembersError.actorChanged
            }
            let requestClient = try CosignBackend.client(accessToken: session.accessToken)
            let currentActorID = authClient.auth.currentSession?.user.id
            guard currentActorID == session.user.id,
                  expectedActorID.map({ $0 == currentActorID }) ?? true else {
                throw BrandTeamMembersError.actorChanged
            }
            return BrandTeamRequestContext(
                authClient: authClient,
                requestClient: requestClient,
                actorUserID: session.user.id
            )
        } catch {
            throw BrandTeamMembersError.mapped(from: error)
        }
    }

    private static func verifyOwner(
        _ context: BrandTeamRequestContext,
        expectedActorID: UUID
    ) async throws {
        guard context.actorUserID == expectedActorID else {
            throw BrandTeamMembersError.actorChanged
        }
        do {
            guard context.authClient.auth.currentSession?.user.id == expectedActorID else {
                throw BrandTeamMembersError.actorChanged
            }
        } catch {
            throw BrandTeamMembersError.mapped(from: error)
        }
    }
}

struct BrandTeamMemberInvitationResult: Equatable {
    let status: String
    let invitationID: UUID
    let expiresAt: String

    static func isValidEmail(_ email: String) -> Bool {
        BrandTeamMembersPolicy.isValidEmail(email)
    }
}
