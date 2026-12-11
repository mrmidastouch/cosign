#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
service="$repo_root/ios/Cosign/Sources/BrandTeamMembersService.swift"
view="$repo_root/ios/Cosign/Sources/BrandTeamMembersView.swift"
access_view="$repo_root/ios/Cosign/Sources/BrandWorkspaceMemberAccessView.swift"
access_migration="$repo_root/supabase/migrations/20261102001200_brand_member_scoped_access.sql"
entry="$repo_root/ios/Cosign/Sources/ProfileEditorView.swift"
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-brand-team-members.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM
policy="$test_dir/BrandTeamMembersPolicy.swift"

python3 - "$service" "$view" "$access_view" "$entry" "$policy" "$access_migration" <<'PY'
from pathlib import Path
import sys

service_path, view_path, access_path, entry_path, policy_path, access_migration_path = map(Path, sys.argv[1:])
service = service_path.read_text()
view = view_path.read_text()
access = access_path.read_text()
entry = entry_path.read_text()

def declaration(source: str, marker: str) -> str:
    start = source.index(marker)
    opening = source.index("{", start)
    depth = 0
    index = opening
    in_string = False
    escaped = False
    line_comment = False
    block_comment = False
    while index < len(source):
        char = source[index]
        following = source[index + 1] if index + 1 < len(source) else ""
        if line_comment:
            if char == "\n":
                line_comment = False
        elif block_comment:
            if char == "*" and following == "/":
                block_comment = False
                index += 1
        elif in_string:
            if escaped:
                escaped = False
            elif char == "\\":
                escaped = True
            elif char == '"':
                in_string = False
        elif char == "/" and following == "/":
            line_comment = True
            index += 1
        elif char == "/" and following == "*":
            block_comment = True
            index += 1
        elif char == '"':
            in_string = True
        elif char == "{":
            depth += 1
        elif char == "}":
            depth -= 1
            if depth == 0:
                return source[start:index + 1]
        index += 1
    raise AssertionError(f"Unclosed Swift declaration: {marker}")

model = declaration(service, "struct BrandTeamMemberEntry: Decodable")
snapshot = declaration(service, "struct BrandTeamMemberSnapshot: Equatable")
policy = declaration(service, "enum BrandTeamMembersPolicy {")
access_attempt = declaration(access, "struct BrandWorkspaceMemberAccessAttempt: Codable, Equatable")
policy_path.write_text("\n\n".join(("import Foundation", model, snapshot, policy, access_attempt)) + "\n")
invitation_result = declaration(service, "struct BrandTeamMemberInvitationResult: Equatable")
assert "BrandTeamMembersPolicy.isValidEmail(email)" in invitation_result, \
    "Invitation result validation must share the roster email contract."

owned_workspaces = declaration(service, "    static func loadOwnedWorkspaces(")
for requirement in (
    'requestContext(expectedActorID: expectedActorID)',
    '.from("brand_workspaces")',
    '.select("id,profile:profiles(display_name),owner:brand_memberships!inner(user_id)")',
    '.eq("created_by_user_id", value: expectedActorID.uuidString)',
    '.eq("owner.user_id", value: expectedActorID.uuidString)',
    '.eq("owner.role", value: "owner")',
    '.is("owner.revoked_at", value: nil)',
    '.order("id")',
    '.range(from: workspaces.count, to: workspaces.count + pageSize - 1)',
):
    assert requirement in owned_workspaces, f"Ownership lookup must keep its exact scope: {requirement}"
owner_check = 'verifyOwner(context, expectedActorID: expectedActorID)'
first_owner_check = owned_workspaces.index(owner_check)
owner_read = owned_workspaces.index('context.requestClient')
last_owner_check = owned_workspaces.rindex(owner_check)
assert first_owner_check < owner_read < last_owner_check < owned_workspaces.index('workspaces.append'), \
    "Each ownership page must use the actor-pinned client and be verified before it affects the result."

load = declaration(service, "    static func load(workspaceID: UUID,")
assert 'requestContext(expectedActorID: expectedActorID)' in load, \
    "An exact Team route must keep its initiating actor when loading workspace access."
assert '.from("brand_memberships")' in load and \
       '.eq("workspace_id", value: workspaceID.uuidString)' in load and \
       '.eq("user_id", value: context.actorUserID.uuidString)' in load, \
    "Load only the current account's own membership in the selected workspace."
assert "BrandTeamMembersPolicy.membershipMatches(" in load and \
       "verifyOwner(context, expectedActorID: context.actorUserID)" in load, \
    "Validate the returned membership and reject account changes during the read."

list_team = declaration(service, "    static func list(workspaceID: UUID")
send = declaration(service, "    static func sendInvitation(")
accept = declaration(service, "    static func acceptInvitation(")
cancel = declaration(service, "    static func cancelInvitation(")
change_role = declaration(service, "    static func setMemberRole(")
remove = declaration(service, "    static func removeMember(")
assert '.rpc("list_brand_workspace_team"' in list_team
assert '"brand-team-invitations"' in send and 'action = "send"' in service
assert '"brand-team-invitations"' in accept and 'action = "accept"' in service
assert '.rpc("cancel_brand_workspace_invitation"' in cancel
assert '.rpc("set_brand_workspace_member_role"' in change_role
assert '.rpc("remove_brand_workspace_member"' in remove
for action in (load, list_team, send, accept, cancel, change_role, remove):
    assert "context.requestClient" in action, \
        "Every private Team read and action must use the initiating session's pinned client."
request_context = declaration(service, "private static func requestContext(")
assert "CosignBackend.client(accessToken: session.accessToken)" in request_context and \
       "authClient.auth.currentSession?.user.id" in request_context and \
       "sessionMatchesExpectedActor" in request_context, \
    "Pin the initiating token and reject an account switch using the active local session."
verify_owner = declaration(service, "private static func verifyOwner(")
assert "context.actorUserID == expectedActorID" in verify_owner and \
       "context.authClient.auth.currentSession?.user.id == expectedActorID" in verify_owner, \
    "Reject every Team result when the active Supabase owner changed during the request."

assert 'BrandTeamMembersView(workspaceID: workspaceID, appearance: appearance)' in entry and \
       '.accessibilityIdentifier("brand-profile.team-members")' in entry, \
    "Expose the route from Brand workspace settings."
view_load = declaration(view, "@MainActor private func load(")
assert 'let requestedWorkspaceID = workspaceID' in view_load and \
       'workspaceID: requestedWorkspaceID, expectedActorID: expectedActorID' in view_load and \
       'requestedWorkspaceID == workspaceID' in view_load, \
    "The Team sheet must load the selected workspace with the supplied actor and reject stale results."
assert 'private var appearanceScheme: ColorScheme?' in view and \
       'case .system: nil' in view and \
       '.preferredColorScheme(appearanceScheme)' in view, \
    "Team settings must inherit iOS appearance when the account is set to System."
member_details = declaration(view, "private func memberDetails(")
invitation_details = declaration(view, "private func invitationDetails(")
for name, details in (("member", member_details), ("invitation", invitation_details)):
    assert '.fixedSize(horizontal: false, vertical: true)' in details and \
           '.lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)' not in details, \
        f"Long {name} email addresses must wrap without a two-line cap at large text sizes."
for expected in (
    'title: "Invite a teammate"',
    'sectionHeading("Workspace access", title: "Invitations", count: invitationEntries.count)',
    'entries.filter(\\.isManageableInvitation)',
    'BrandTeamMembersService.sendInvitation(',
    'BrandTeamMembersService.acceptInvitation(',
    'SecureField("Paste invitation link"',
    'Email delivery failed. Send a new invitation to retry.',
    'BrandTeamMembersPolicy.preservesLastOwner(',
    'Label("Couldn’t refresh. Showing the last checked access.", systemImage: "arrow.clockwise")',
    'BrandTeamMembersPolicy.responseIsCurrent(',
    '.refreshable { await load() }',
    'await refreshTeamWhileActive()',
    'InAppNotificationRefreshPolicy.activeRefreshIntervalNanoseconds',
    'private func watchAuthChanges() async',
):
    assert expected in view, f"Missing Brand Team behavior: {expected}"
assert "private struct BrandTeamInviteAttempt: Codable, Equatable" in view
assert "kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly" in view
assert "attempt.workspaceID == workspaceID" in view and "attempt.actorUserID == actorUserID" in view
assert "BrandTeamInviteAttemptStore.load(" in view and "inviteEmail = attempt.email" in view, \
    "Restore an uncertain invite and its exact email after relaunch."
send_attempt = declaration(view, "@MainActor private func sendInvitation(email: String)")
assert send_attempt.index("BrandTeamInviteAttemptStore.save(attempt)") < \
       send_attempt.index("BrandTeamMembersService.sendInvitation("), \
    "Persist an invite idempotency key before the network request can have an uncertain result."
assert "if let inviteAttempt, inviteAttempt.email != normalized" in send_attempt, \
    "Never reuse a saved request id for a different invited email."
assert "clearSavedInviteAttempt(attempt, actorUserID: actorUserID)" in send_attempt, \
    "Clear the saved retry only after the service provides a terminal status."
assert ".disabled(inviteAttempt != nil || inviteAttemptRecoveryFailed)" in view, \
    "Keep the invitation target fixed while the result remains uncertain."
assert 'Invitations and role changes aren’t available yet.' not in view
assert 'Send a new invitation", systemImage: "paperplane"' in view

member_menu = declaration(view, "private func memberActionMenu(")
invitation_menu = declaration(view, "private func invitationActionMenu(")
for menu_name, menu, identifier in (
    ("member", member_menu, '.accessibilityIdentifier("brand.team.members.actions.'),
    ("invitation", invitation_menu, '.accessibilityIdentifier("brand.team.invitations.actions.'),
):
    assert ".frame(width: 44, height: 44)" in menu and \
           ".contentShape(Circle())" in menu and identifier in menu, \
        f"The {menu_name} action menu must retain its identifier and circular 44pt target."
assert 'Button("Make owner", systemImage: "person.badge.key")' in member_menu and \
       'confirm(entry, action: .setRole("owner"))' in member_menu and \
       '.disabled(loading || failed || busyEntryID != nil || sendingInvite || acceptingInvitation)' in member_menu, \
    "Owner role callbacks and the member-menu busy gate must remain intact."
assert 'Button("Send a new invitation", systemImage: "paperplane")' in invitation_menu and \
       'Task { await sendInvitation(email: email) }' in invitation_menu and \
       '.disabled(loading || failed || busyEntryID != nil || acceptingInvitation)' in invitation_menu, \
    "Invitation retry callback and the invitation-menu busy gate must remain intact."

mutation_response = declaration(view, "@MainActor private func mutationResponseIsCurrent(")
assert "try? await BrandTeamMembersService.authenticatedActorID()" in mutation_response and \
       "currentGeneration: ownerContextGeneration" in mutation_response, \
    "Mutation results must be checked against both the current workspace and authenticated account."
clear_scope = declaration(view, "private func clearTeamScopeState()")
for state in ("ownerContextGeneration += 1", "entries = []", 'inviteEmail = ""',
              "accessMember = nil", "notice = nil"):
    assert state in clear_scope, f"Clear {state} on scope change."
for boundary in ("private func resetForWorkspaceChange()", "private func resetForAuthChange(",
                 "private func adoptTeamAccess("):
    assert "clearTeamScopeState()" in declaration(view, boundary), \
        f"Invalidate private state and pending responses at {boundary}."
refresh_roster = declaration(view, "private func refreshRoster(")
assert "BrandTeamMembersService.list(" in refresh_roster and "access.confirmedByRoster(team)" in refresh_roster
denial = declaration(refresh_roster, "catch BrandTeamMembersError.ownerRequired")
assert "adoptTeamAccess(access.withoutRosterAccess())" in denial, \
    "A roster denial must clear private state in the current session."
access_sheet = declaration(view, ".sheet(item: $accessMember)")
assert "ownerScopeIsCurrent: !loading && !failed" in access_sheet
assert "if isOwner, let actorUserID, let memberID = entry.user_id" in access_sheet
roster_guard = declaration(access_sheet, "entries.contains(where:")
assert "current.user_id == memberID && current.isActiveMember" in roster_guard
assert 'current.role != "owner"' in roster_guard and 'current.role == entry.role' in roster_guard
assert "current.version == entry.version" in roster_guard
assert access_sheet.index("entries.contains(where:") < access_sheet.index("BrandWorkspaceMemberAccessView(")
for pin in ("workspaceID: workspaceID", "memberID: memberID", "teamVersion: entry.version", "expectedActorID: actorUserID"):
    assert pin in access_sheet
save_gate = declaration(access, "private var canSave:")
assert "ownerScopeIsCurrent && hasLoadedAccess && sessionMatchesOwner && loadedScope == scope" in save_gate
assert "!loading && !saving" in save_gate
editor_scope = declaration(access, "private var scope:")
assert ".init(workspaceID: workspaceID, memberID: memberID, actorID: expectedActorID)" in editor_scope
assert "== expectedActorID" in declaration(access, "private var sessionMatchesOwner:")
assert ".task(id: scope) { await load() }" in access and ".onDisappear { accessGeneration += 1 }" in access
editor_read = declaration(access, "@MainActor private func load()")
assert editor_read.index("hasLoadedAccess = false") < editor_read.index("await BrandWorkspaceMemberAccessService.load(") < \
       editor_read.index("hasLoadedAccess = true"), "Save requires a successful access read."
assert "guard ownerScopeIsCurrent, sessionMatchesOwner, !Task.isCancelled else { return }" in editor_read
read_fence = "request == accessGeneration, requestedScope == scope, sessionMatchesOwner, !Task.isCancelled"
assert editor_read.count(read_fence) == 2
scope_member = editor_read.index("guard let record = records.first(where: { $0.member_user_id == requestedScope.memberID })")
restore_attempt = editor_read.index("BrandWorkspaceMemberAccessAttemptStore.load(requestedScope)")
assert scope_member < editor_read.index("guard record.team_version == teamVersion") < restore_attempt
assert "return" in editor_read[scope_member:restore_attempt]
assert editor_read.index("loadedScope = requestedScope") < editor_read.index("hasLoadedAccess = true")
assert editor_read.index("pendingAttempt = nil") < editor_read.index("await BrandWorkspaceMemberAccessService.load(")
assert '"brand.team.access.retry"' in access
access_service = declaration(access, "enum BrandWorkspaceMemberAccessService {")
access_clients = declaration(access_service, "private static func requestClients(")
assert "CosignBackend.client(accessToken: session.accessToken)" in access_clients
assert "session.user.id == expectedActorID" in access_clients and "auth.auth.currentSession?.user.id == expectedActorID" in access_clients
for operation in ("static func load(", "static func save("):
    service_call = declaration(access_service, operation)
    assert service_call.index("requestClients(expectedActorID:") < service_call.index(".rpc(") < \
           service_call.index("auth.auth.currentSession?.user.id == expectedActorID"), \
        "Pin access calls to the initiating account and verify it after the response."
service_save = declaration(access_service, "static func save(")
assert "guard attempt.isValid" in service_save and "let expectedActorID = attempt.scope.actorID" in service_save
for argument, saved_value in (
    ("p_workspace_id", "scope.workspaceID"), ("p_member_user_id", "scope.memberID"),
    ("p_expected_team_version", "teamVersion"), ("p_expected_access_version", "accessVersion"),
    ("p_permissions", "permissions"), ("p_campaign_ids", "campaignIDs"), ("p_request_id", "requestID"),
):
    assert f"{argument}: attempt.{saved_value}" in service_save
assert "guard receipt.count == 1" in service_save
assert "attempt.matchesReceipt(memberID: receipt[0].member_user_id, version: receipt[0].access_version)" in service_save
editor_write = declaration(access, "@MainActor private func save()")
assert "let attempt = pendingAttempt ?? BrandWorkspaceMemberAccessAttempt(" in editor_write
assert "guard attempt.scope == scope else { return }" in editor_write
assert editor_write.index("BrandWorkspaceMemberAccessAttemptStore.save(attempt)") < editor_write.index("pendingAttempt = attempt") < \
       editor_write.index("try await BrandWorkspaceMemberAccessService.save(attempt)")
success = editor_write[editor_write.index("try await BrandWorkspaceMemberAccessService.save(attempt)"):]
assert success.index("guard isCurrentAttempt(attempt, generation: request)") < success.index("BrandWorkspaceMemberAccessAttemptStore.clear(attempt)") < success.index("didSave = true")
failed = success.split("} catch {", 1)[1]
assert failed.index("guard isCurrentAttempt(attempt, generation: request)") < failed.index("discardRejectedAttempt(attempt)")
assert failed.index("BrandWorkspaceMemberAccessAttempt.isVersionOrScopeRejection(") < failed.index("discardRejectedAttempt(attempt)")
retained = failed.split("} else if BrandTeamMembersError.mapped(from: error) == .ownerRequired", 1)[1]
assert "loadedScope = nil" in retained and "Retry to use the saved request" in retained
assert "clear(attempt)" not in retained and "pendingAttempt = nil" not in retained
attempt_fence = declaration(access, "private func isCurrentAttempt(")
for requirement in ("generation == accessGeneration", "attempt.scope == scope", "pendingAttempt == attempt", "sessionMatchesOwner", "!Task.isCancelled"):
    assert requirement in attempt_fence
discard = declaration(access, "private func discardRejectedAttempt(")
assert discard.index("BrandWorkspaceMemberAccessAttemptStore.clear(attempt)") < discard.index("pendingAttempt = nil")
assert "hasLoadedAccess = false" in discard and "loadedScope = nil" in discard
editable_body = declaration(access, "var body: some View {")
assert "if pendingAttempt != nil {" in editable_body and "} else {\n                                editableAccess" in editable_body

store = declaration(access, "private enum BrandWorkspaceMemberAccessAttemptStore {")
store_query = declaration(store, "private static func query(")
assert 'Bundle.main.object(forInfoDictionaryKey: "COSIGN_SUPABASE_URL")' in store_query
assert '[backend, scope.workspaceID.uuidString, scope.memberID.uuidString, scope.actorID.uuidString]' in store_query
assert 'kSecAttrAccount as String: account' in store_query and 'kSecClassGenericPassword' in store_query
store_load = declaration(store, "static func load(")
assert "attempt.scope == scope, attempt.isValid" in store_load
store_save = declaration(store, "static func save(")
assert "JSONEncoder().encode(attempt)" in store_save and "kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly" in store_save
assert "SecItemAdd(" in store_save and "guard try load(attempt.scope) == attempt" in store_save
assert "SecItemUpdate(" not in store and "kSecAttrSynchronizable" not in store
store_clear = declaration(store, "static func clear(")
assert store_clear.index("guard saved == attempt") < store_clear.index("SecItemDelete(")

access_sql = access_migration_path.read_text().split("create function public.set_brand_workspace_member_access(", 1)[1].split("\n$$;", 1)[0]
replay = access_sql.index("return query select v_saved.member_user_id, v_saved.result_version;")
assert access_sql.index("raise exception 'brand_workspace_owner_required'") < replay
for message in ("brand_workspace_team_version_changed", "brand_workspace_access_version_changed",
                "brand_workspace_access_member_unavailable", "brand_workspace_access_campaign_unavailable"):
    assert replay < access_sql.index(f"raise exception '{message}'"), \
        "A terminal rejection can clear a local attempt only when exact committed receipts take precedence."

send_attempt = declaration(view, "@MainActor private func sendInvitation(email: String)")
accept_attempt = declaration(view, "@MainActor private func acceptInvitation()")
manage_attempt = declaration(view, "@MainActor private func perform(_ action: BrandTeamActionConfirmation)")
for action in (send_attempt, accept_attempt, manage_attempt):
    assert "let requestOwnerContext = ownerContextGeneration" in action, \
        "Each team mutation must retain the owner/workspace context that initiated it."
    assert action.count("guard await mutationResponseIsCurrent(") >= 2, \
        "Both successful and failed mutation completions must reject stale contexts."
assert manage_attempt.count("guard await mutationResponseIsCurrent(") == 3, \
    "Ownership transfer must recheck the owner before applying its receipt and before shared feedback."
assert send_attempt.index("BrandTeamMembersService.sendInvitation(") < \
       send_attempt.index("guard await mutationResponseIsCurrent(") < \
       send_attempt.index("switch result.status"), \
    "Invitation status and retry state may only update after owner-context verification."
assert accept_attempt.index("BrandTeamMembersService.acceptInvitation(") < \
       accept_attempt.index("guard await mutationResponseIsCurrent(") < \
       accept_attempt.index('inviteLink = ""'), \
    "Acceptance feedback and token cleanup may only update after owner-context verification."
assert manage_attempt.index("BrandTeamMembersService.cancelInvitation(") < \
       manage_attempt.index("guard await mutationResponseIsCurrent(") < \
       manage_attempt.index('notice = "Invitation for'), \
    "Roster action feedback may only update after owner-context verification."

print("Native Brand Team invite, acceptance, roster, and owner-action checks passed.")
print("Member access restores the exact device-only attempt and clears it only after a scoped receipt or terminal rejection.")
PY

swift_compiler=$(xcrun --find swiftc)
macos_sdk=$(xcrun --sdk macosx --show-sdk-path)
macos_version=$(xcrun --sdk macosx --show-sdk-version)
host_arch=$(uname -m)
"$swift_compiler" \
  -sdk "$macos_sdk" \
  -target "$host_arch-apple-macosx$macos_version" \
  -module-cache-path "$test_dir/module-cache" \
  "$policy" \
  "$repo_root/ios/Cosign/Tests/BrandTeamMembersPolicyTests.swift" \
  -o "$test_dir/brand-team-members-policy-tests"
"$test_dir/brand-team-members-policy-tests"

"$swift_compiler" -frontend -parse "$service" "$view" "$access_view" "$entry"
