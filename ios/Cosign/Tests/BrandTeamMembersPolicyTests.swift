import Foundation

@main
enum BrandTeamMembersPolicyTests {
    static func main() {
        let workspace = UUID(uuidString: "10000000-0000-0000-0000-000000000001")!
        let otherWorkspace = UUID(uuidString: "10000000-0000-0000-0000-000000000002")!
        let owner = UUID(uuidString: "20000000-0000-0000-0000-000000000001")!
        let otherUser = UUID(uuidString: "20000000-0000-0000-0000-000000000002")!

        precondition(BrandTeamMembersPolicy.membershipMatches(
            requestedWorkspaceID: workspace,
            requestedActorID: owner,
            membershipWorkspaceID: workspace,
            membershipActorID: owner
        ), "Only the requested workspace and current account membership is accepted.")
        precondition(!BrandTeamMembersPolicy.membershipMatches(
            requestedWorkspaceID: workspace,
            requestedActorID: owner,
            membershipWorkspaceID: otherWorkspace,
            membershipActorID: owner
        ), "A membership from another workspace must be rejected.")
        precondition(!BrandTeamMembersPolicy.membershipMatches(
            requestedWorkspaceID: workspace,
            requestedActorID: owner,
            membershipWorkspaceID: workspace,
            membershipActorID: otherUser
        ), "A membership for another account must be rejected.")

        precondition(BrandTeamMembersPolicy.responseIsCurrent(
            expectedWorkspaceID: workspace,
            currentWorkspaceID: workspace,
            expectedActorID: owner,
            currentActorID: owner,
            requestGeneration: 3,
            currentGeneration: 3,
            isCancelled: false
        ), "The current route can apply its own membership response.")
        precondition(!BrandTeamMembersPolicy.responseIsCurrent(
            expectedWorkspaceID: workspace,
            currentWorkspaceID: workspace,
            expectedActorID: owner,
            currentActorID: otherUser,
            requestGeneration: 3,
            currentGeneration: 3,
            isCancelled: false
        ), "An account switch must reject the previous membership response.")
        precondition(!BrandTeamMembersPolicy.responseIsCurrent(
            expectedWorkspaceID: workspace,
            currentWorkspaceID: otherWorkspace,
            expectedActorID: owner,
            currentActorID: owner,
            requestGeneration: 3,
            currentGeneration: 3,
            isCancelled: false
        ), "A response from a prior workspace route must be rejected.")
        precondition(!BrandTeamMembersPolicy.responseIsCurrent(
            expectedWorkspaceID: workspace,
            currentWorkspaceID: workspace,
            expectedActorID: owner,
            currentActorID: owner,
            requestGeneration: 3,
            currentGeneration: 4,
            isCancelled: false
        ), "A superseded request must not replace fresh membership state.")
        precondition(!BrandTeamMembersPolicy.responseIsCurrent(
            expectedWorkspaceID: workspace,
            currentWorkspaceID: workspace,
            expectedActorID: owner,
            currentActorID: owner,
            requestGeneration: 7,
            currentGeneration: 8,
            isCancelled: false
        ), "A mutation started before an owner/workspace transition stays stale even if the same owner later returns.")
        precondition(!BrandTeamMembersPolicy.responseIsCurrent(
            expectedWorkspaceID: workspace,
            currentWorkspaceID: workspace,
            expectedActorID: owner,
            currentActorID: owner,
            requestGeneration: 3,
            currentGeneration: 3,
            isCancelled: true
        ), "Cancelled route requests cannot publish private workspace access.")

        precondition(BrandTeamMembersPolicy.roleTitle("owner") == "Owner")
        precondition(BrandTeamMembersPolicy.roleTitle("member") == "Member")
        precondition(BrandTeamMembersPolicy.roleTitle("future_role") == "Workspace member",
                     "Unknown role values should not be exposed as capabilities.")

        let invitationToken = String(repeating: "A", count: 43)
        precondition(BrandTeamMembersPolicy.isValidInvitationToken(invitationToken))
        precondition(!BrandTeamMembersPolicy.isValidInvitationToken(String(repeating: "A", count: 42)))
        precondition(BrandTeamMembersPolicy.invitationToken(
            from: "https://join-cosign.com/app/brand/team?workspace=10000000-0000-0000-0000-000000000001#token=\(invitationToken)"
        ) == invitationToken, "The native acceptance path extracts the token from the emailed fragment URL.")
        precondition(BrandTeamMembersPolicy.invitationToken(
            from: "https://join-cosign.com/app/brand/team?workspace=not-a-uuid#token=\(invitationToken)"
        ) == nil, "A token URL without a valid workspace scope is rejected.")

        let ownerEntry = BrandTeamMemberEntry(
            entry_type: .member, entry_id: UUID(), user_id: owner, email: "owner@example.com",
            role: "owner", status: "active", created_at: "2026-10-24T12:00:00Z",
            expires_at: nil, version: 1
        )
        let expiredInvitation = BrandTeamMemberEntry(
            entry_type: .invitation, entry_id: UUID(), user_id: nil, email: "invite@example.com",
            role: "member", status: "expired", created_at: "2026-10-17T12:00:00Z",
            expires_at: "2026-10-24T12:00:00Z", version: 2
        )
        precondition(expiredInvitation.isManageableInvitation,
                     "Expired invitations must remain visible so an owner can resend them.")
        precondition(!ownerEntry.isManageableInvitation,
                     "Roster members must not appear in the invitation list.")
        precondition(BrandTeamMembersPolicy.validTeamEntries([ownerEntry, expiredInvitation]),
                     "The reader's supported member and expired-invitation entries are accepted.")
        let revokedEditor = BrandTeamMemberEntry(
            entry_type: .member, entry_id: UUID(), user_id: otherUser, email: nil,
            role: "editor", status: "revoked", created_at: "2026-10-24T12:00:00Z",
            expires_at: nil, version: 3
        )
        precondition(BrandTeamMembersPolicy.validTeamEntries([revokedEditor]),
                     "Historical revoked editor memberships remain valid roster entries.")

        let ownerScope = BrandTeamMemberSnapshot(
            workspaceID: workspace, actorUserID: owner, role: "owner",
            isRevoked: false, canInviteMembers: true
        )
        precondition(ownerScope.canReadRoster && ownerScope.canManageTeam)
        precondition(ownerScope.confirmedByRoster([ownerEntry, expiredInvitation]) == ownerScope)
        let deniedScope = ownerScope.withoutRosterAccess()
        precondition(!deniedScope.canReadRoster && !deniedScope.canManageTeam)
        precondition(deniedScope.confirmedByRoster([ownerEntry]) == nil)
        precondition(ownerScope.confirmedByRoster([revokedEditor, expiredInvitation]) == nil)
        let demotedEntry = BrandTeamMemberEntry(
            entry_type: .member, entry_id: owner, user_id: owner, email: "owner@example.com",
            role: "member", status: "active", created_at: "2026-10-24T12:00:00Z",
            expires_at: nil, version: 2
        )
        let delegatedScope = ownerScope.confirmedByRoster([demotedEntry, expiredInvitation])
        precondition(delegatedScope?.role == "member" && delegatedScope?.canReadRoster == true &&
                     delegatedScope?.canManageTeam == false,
                     "A current roster can demote the captured owner while preserving delegated invitations.")
        let revokedScope = BrandTeamMemberSnapshot(
            workspaceID: workspace, actorUserID: otherUser, role: "editor",
            isRevoked: true, canInviteMembers: true
        )
        precondition(!revokedScope.canReadRoster && revokedScope.confirmedByRoster([revokedEditor]) == nil)

        let pendingMember = BrandTeamMemberEntry(
            entry_type: .member, entry_id: UUID(), user_id: owner, email: "owner@example.com",
            role: "member", status: "pending", created_at: "2026-10-24T12:00:00Z",
            expires_at: nil, version: 1
        )
        let invitationWithMemberState = BrandTeamMemberEntry(
            entry_type: .invitation, entry_id: UUID(), user_id: nil, email: "invite@example.com",
            role: "member", status: "active", created_at: "2026-10-24T12:00:00Z",
            expires_at: "2026-10-31T12:00:00Z", version: 1
        )
        let ownerInvitation = BrandTeamMemberEntry(
            entry_type: .invitation, entry_id: UUID(), user_id: nil, email: "invite@example.com",
            role: "owner", status: "pending", created_at: "2026-10-24T12:00:00Z",
            expires_at: "2026-10-31T12:00:00Z", version: 1
        )
        let invitationWithoutExpiry = BrandTeamMemberEntry(
            entry_type: .invitation, entry_id: UUID(), user_id: nil, email: "invite@example.com",
            role: "member", status: "pending", created_at: "2026-10-24T12:00:00Z",
            expires_at: nil, version: 1
        )
        let memberWithoutUser = BrandTeamMemberEntry(
            entry_type: .member, entry_id: UUID(), user_id: nil, email: nil,
            role: "member", status: "active", created_at: "2026-10-24T12:00:00Z",
            expires_at: nil, version: 1
        )
        let invitationWithUser = BrandTeamMemberEntry(
            entry_type: .invitation, entry_id: UUID(), user_id: otherUser, email: "invite@example.com",
            role: "member", status: "pending", created_at: "2026-10-24T12:00:00Z",
            expires_at: "2026-10-31T12:00:00Z", version: 1
        )
        let invitationWithoutEmail = BrandTeamMemberEntry(
            entry_type: .invitation, entry_id: UUID(), user_id: nil, email: nil,
            role: "member", status: "pending", created_at: "2026-10-24T12:00:00Z",
            expires_at: "2026-10-31T12:00:00Z", version: 1
        )
        let unnormalizedInvitation = BrandTeamMemberEntry(
            entry_type: .invitation, entry_id: UUID(), user_id: nil, email: " Invite@example.com ",
            role: "member", status: "pending", created_at: "2026-10-24T12:00:00Z",
            expires_at: "2026-10-31T12:00:00Z", version: 1
        )
        for malformedEntry in [pendingMember, invitationWithMemberState, ownerInvitation,
                               invitationWithoutExpiry, memberWithoutUser, invitationWithUser,
                               invitationWithoutEmail, unnormalizedInvitation] {
            precondition(!BrandTeamMembersPolicy.validTeamEntries([malformedEntry]),
                         "Impossible entry_type/status/role/email/expiry combinations must be rejected.")
        }
        precondition(!BrandTeamMembersPolicy.validTeamEntries([ownerEntry, ownerEntry]),
                     "Duplicate entry identifiers must be rejected.")
        precondition(BrandTeamMembersPolicy.isValidEmail("invite@example.com"))
        precondition(!BrandTeamMembersPolicy.isValidEmail("not-an-email"))
        precondition(!BrandTeamMembersPolicy.isNormalizedInvitationEmail("Invite@example.com"))
        precondition(BrandTeamMembersPolicy.activeOwnerCount(in: [ownerEntry]) == 1)
        precondition(BrandTeamMembersPolicy.preservesLastOwner(
            targetRole: ownerEntry.role, targetStatus: ownerEntry.status, activeOwnerCount: 1
        ), "The UI must protect the only active owner before offering a mutation.")
        precondition(!BrandTeamMembersPolicy.preservesLastOwner(
            targetRole: ownerEntry.role, targetStatus: ownerEntry.status, activeOwnerCount: 2
        ), "A workspace with another active owner may change this owner.")
        precondition(!BrandTeamMembersPolicy.preservesLastOwner(
            targetRole: "member", targetStatus: "active", activeOwnerCount: 1
        ))
        precondition(BrandTeamMembersPolicy.canManage(role: "owner", isRevoked: false))
        precondition(!BrandTeamMembersPolicy.canManage(role: "owner", isRevoked: true))
        precondition(!BrandTeamMembersPolicy.canManage(role: "member", isRevoked: false))
        memberAccessAttempts(workspace: workspace, actor: owner, member: otherUser)
    }

    private static func memberAccessAttempts(workspace: UUID, actor: UUID, member: UUID) {
        typealias Attempt = BrandWorkspaceMemberAccessAttempt
        let scope = Attempt.Scope(workspaceID: workspace, memberID: member, actorID: actor)
        let requestID = UUID()
        let campaignIDs = [UUID(), UUID()].sorted { $0.uuidString < $1.uuidString }
        let permissions = Attempt.emptyPermissions.merging(["can_view_campaigns": true]) { _, enabled in enabled }
        func attempt(
            scope: Attempt.Scope = scope, teamVersion: Int64 = 5, accessVersion: Int64 = 7,
            permissions: [String: Bool] = permissions, campaigns: [UUID] = campaignIDs, requestID: UUID = requestID
        ) -> Attempt {
            Attempt(scope: scope, teamVersion: teamVersion, accessVersion: accessVersion,
                    permissions: permissions, campaignIDs: campaigns, requestID: requestID)
        }

        let original = attempt()
        precondition(original.isValid && original.matchesReceipt(memberID: member, version: 8))
        precondition(!original.matchesReceipt(memberID: UUID(), version: 8))
        precondition(!original.matchesReceipt(memberID: member, version: 7))
        precondition(!original.matchesReceipt(memberID: member, version: 9))
        precondition(attempt(accessVersion: 0).matchesReceipt(memberID: member, version: 1))
        precondition(attempt(accessVersion: Int64.max - 1).matchesReceipt(memberID: member, version: Int64.max))
        precondition(!attempt(accessVersion: Int64.max).matchesReceipt(memberID: member, version: Int64.max))
        precondition(!attempt(teamVersion: 0).isValid && !attempt(accessVersion: -1).isValid)

        var wrongPermissions = permissions
        wrongPermissions["can_view_campaigns"] = nil
        precondition(!attempt(permissions: wrongPermissions).isValid)
        wrongPermissions["unrecognized_permission"] = true
        precondition(!attempt(permissions: wrongPermissions).isValid)
        precondition(!attempt(campaigns: [campaignIDs[0], campaignIDs[0]]).isValid)
        let manyCampaigns = (0..<101).map { _ in UUID() }
        precondition(attempt(campaigns: Array(manyCampaigns.prefix(100))).isValid)
        precondition(!attempt(campaigns: manyCampaigns).isValid)

        let restored = try! JSONDecoder().decode(Attempt.self, from: JSONEncoder().encode(original))
        precondition(restored == original, "An uncertain retry preserves its immutable scoped request")
        for differentScope in [
            Attempt.Scope(workspaceID: UUID(), memberID: member, actorID: actor),
            Attempt.Scope(workspaceID: workspace, memberID: UUID(), actorID: actor),
            Attempt.Scope(workspaceID: workspace, memberID: member, actorID: UUID()),
        ] {
            precondition(restored != attempt(scope: differentScope))
        }
        for differentAttempt in [attempt(teamVersion: 6), attempt(accessVersion: 8),
                                 attempt(permissions: Attempt.emptyPermissions), attempt(campaigns: []),
                                 attempt(requestID: UUID())] {
            precondition(restored != differentAttempt, "A field change must be distinguishable from the saved retry")
        }

        for (code, message) in [
            ("40001", "brand_workspace_team_version_changed"),
            ("40001", "brand_workspace_access_version_changed"),
            ("42501", "brand_workspace_access_member_unavailable"),
            ("42501", "brand_workspace_access_campaign_unavailable"),
        ] {
            precondition(Attempt.isVersionOrScopeRejection(code: code, message: message))
            precondition(!Attempt.isVersionOrScopeRejection(code: nil, message: message))
            precondition(!Attempt.isVersionOrScopeRejection(code: code, message: message + "_other"))
        }
        for (code, message) in [
            ("42501", "brand_workspace_owner_required"), ("42501", "permission_denied"),
            ("40001", "serialization_failure"), ("23505", "brand_workspace_access_request_conflict"),
            ("08006", "connection_failure"),
        ] {
            precondition(!Attempt.isVersionOrScopeRejection(code: code, message: message),
                         "An ambiguous, transient, or role denial must preserve the saved retry")
        }
        print("Brand member access scope, payload validation, exact version receipts, and retained-attempt policies passed.")
    }
}
