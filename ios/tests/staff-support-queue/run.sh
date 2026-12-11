#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../../.." && pwd)
view="$repo_root/ios/Cosign/Sources/StaffSupportQueueView.swift"
switch="$repo_root/ios/Cosign/Sources/StaffWorkspaceSwitchView.swift"
assurance="$repo_root/ios/Cosign/Sources/StaffSupportAssuranceView.swift"
backend="$repo_root/ios/Cosign/Sources/CosignBackend.swift"
migration="$repo_root/supabase/migrations/20261106000300_staff_integration_job_health.sql"
service="$repo_root/ios/Cosign/Sources/SupportTicketsService.swift"
attempt_store="$repo_root/ios/Cosign/Sources/SupportTicketAttemptStore.swift"
requester_view="$repo_root/ios/Cosign/Sources/SupportTicketsView.swift"
session_policy="$repo_root/ios/Cosign/Sources/StaffSensitiveSession.swift"
safety_reports="$repo_root/ios/Cosign/Sources/StaffCreatorSafetyReportsView.swift"
completion_disputes="$repo_root/ios/Cosign/Sources/StaffDealCompletionDisputesView.swift"
account_deletion="$repo_root/ios/Cosign/Sources/StaffAccountDeletionReviewView.swift"
product_analytics="$repo_root/ios/Cosign/Sources/StaffProductAnalyticsView.swift"
policy_tests="$repo_root/ios/tests/staff-support-queue/StaffSensitiveSessionPolicyTests.swift"
role_desk="$repo_root/ios/Cosign/Sources/RoleDeskViews.swift"
onboarding_start="$repo_root/ios/Cosign/Sources/OnboardingStartView.swift"
scoped_access_sql="$repo_root/supabase/tests/scoped_staff_support_access.sql"
scope_revalidation_sql="$repo_root/supabase/tests/staff_support_scope_revalidation.sql"
assurance_tests="$repo_root/ios/tests/staff-support-queue/StaffSupportAssuranceInstallTests.swift"
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-staff-support-queue.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM

xcrun swiftc -frontend -parse "$view" "$switch" "$assurance" "$backend" "$service" "$attempt_store" "$requester_view" \
    "$session_policy" "$safety_reports" "$completion_disputes" "$account_deletion" "$product_analytics" \
    "$role_desk" "$onboarding_start"

python3 - "$view" "$switch" "$migration" "$service" "$attempt_store" "$requester_view" \
    "$session_policy" "$safety_reports" "$completion_disputes" "$account_deletion" "$product_analytics" \
    "$role_desk" "$onboarding_start" "$scoped_access_sql" "$scope_revalidation_sql" \
    "$assurance" "$backend" "$assurance_tests" "$test_dir" <<'PY'
from pathlib import Path
import re
import sys

view_path, switch_path, migration_path, service_path, attempt_store_path, requester_view_path, \
session_policy_path, safety_reports_path, completion_disputes_path, account_deletion_path, \
product_analytics_path, role_desk_path, onboarding_start_path, scoped_access_sql_path, \
scope_revalidation_sql_path, assurance_path, backend_path, assurance_tests_path, test_dir = map(Path, sys.argv[1:])
view = view_path.read_text()
switch = switch_path.read_text()
assurance = assurance_path.read_text()
backend = backend_path.read_text()
migration = migration_path.read_text()
service = service_path.read_text()
attempt_store = attempt_store_path.read_text()
requester_view = requester_view_path.read_text()
session_policy = session_policy_path.read_text()
staff_sensitive_views = [
    safety_reports_path.read_text(),
    completion_disputes_path.read_text(),
    account_deletion_path.read_text(),
    product_analytics_path.read_text(),
]
role_desk = role_desk_path.read_text()
onboarding_start = onboarding_start_path.read_text()
scoped_access_sql = scoped_access_sql_path.read_text()
scope_revalidation_sql = scope_revalidation_sql_path.read_text()
staff_access_start = switch.index("private struct StaffAccessManagementView: View {")
staff_access = switch[staff_access_start:]
queue = view[:view.index("private struct StaffSupportCaseDetailView: View {")]
detail = view[view.index("private struct StaffSupportCaseDetailView: View {"):]
case_row_start = queue.index("private func caseRow(_ ticket: SupportTicket) -> some View {")
case_row_end = queue.index("private func retryPanel(_ message: String) -> some View {", case_row_start)
case_row = queue[case_row_start:case_row_end]
composer_start = requester_view.index("private var screenshotComposer: some View {")
composer_end = requester_view.index("@ViewBuilder\n    private var composeActions", composer_start)
screenshot_composer = requester_view[composer_start:composer_end]
owner_review_panel_start = detail.index("private var ownerReviewPanel: some View {")
owner_review_panel_end = detail.index("private var assignmentPanel: some View {", owner_review_panel_start)
owner_review_panel = detail[owner_review_panel_start:owner_review_panel_end]
owner_review_action_start = detail.index("private func markOwnerReviewComplete() async {")
owner_review_action_end = detail.index("@MainActor", owner_review_action_start)
owner_review_action = detail[owner_review_action_start:owner_review_action_end]

def swift_decl(source: str, marker: str) -> str:
    start = source.index(marker)
    opening = source.index("{", start)
    depth = 0
    for end in range(opening, len(source)):
        if source[end] == "{":
            depth += 1
        elif source[end] == "}":
            depth -= 1
            if depth == 0:
                return source[start:end + 1]
    raise AssertionError(f"Unclosed Swift declaration: {marker}")

queue_load = swift_decl(queue, "private func load(")
queue_scope = swift_decl(queue, "private func recheckQueueScope()")
queue_scope_current = swift_decl(queue, "private func queueScopeIsCurrent(")
queue_remove = swift_decl(queue, "private func removeUnavailableCase(")
detail_scope = swift_decl(detail, "private func recheckCaseScope()")
detail_scope_current = swift_decl(detail, "private func caseScopeIsCurrent(")
detail_close = swift_decl(detail, "private func closeCaseAfterAccessLoss()")
detail_access_policy = swift_decl(detail, "private func closeCaseIfAccessLost(")
detail_auth_watch = swift_decl(detail, "private func watchAuthChanges()")
detail_load_messages = swift_decl(detail, "private func loadMessages(")
detail_send_reply = swift_decl(detail, "private func sendReply()")
detail_transition = swift_decl(detail, "private func transition(to nextStatus:")
detail_review = swift_decl(detail, "private func markOwnerReviewComplete()")
detail_load_assignment = swift_decl(detail, "private func loadAssignmentControls()")
detail_save_assignment = swift_decl(detail, "private func saveAssignment()")
detail_assignment_context = swift_decl(detail, "private func assignmentContextIsCurrent(")
detail_reset_assignments = swift_decl(detail, "private func resetAssignmentControls()")
assignment_rpc = swift_decl(switch, "static func assign(")
scope_service = swift_decl(service, "static func currentStaffTicketScope(")

for source, label in ((queue, "staff queue"), (detail, "support case detail")):
    assert ".task { await watchAuthChanges() }" in source, \
        f"{label} must clear account-scoped private data when authentication changes."
    assert "for await (event, session) in client.auth.authStateChanges" in source
    assert "StaffSensitiveSessionRefreshPolicy.shouldInvalidatePrivateContent(" in source, \
        f"{label} must revalidate same-account MFA/session changes, not only user ID changes."
    assert "accessToken: session?.accessToken" in source

for source in staff_sensitive_views:
    assert "StaffSensitiveSessionRefreshPolicy.shouldInvalidatePrivateContent(" in source, \
        "Every sensitive staff surface must revalidate same-account MFA/session changes."
    assert "accessToken: session?.accessToken" in source

assert ".task { await watchAuthChanges() }" in staff_access
assert "StaffSensitiveSessionRefreshPolicy.shouldInvalidatePrivateContent(" in staff_access
assert "accessToken: session?.accessToken" in staff_access

assert "claims[\"aal\"] as? String" in session_policy
assert "return event != \"TOKEN_REFRESHED\"" not in session_policy

for required in (
    "requestGeneration += 1",
    "tickets = []",
    "cursor = nil",
    "hasMore = false",
    "selectedTicket = nil",
):
    assert required in queue, f"Owner changes must clear the staff queue: {required}"

for required in (
    "messages = []",
    "pendingReply = nil",
    "pendingTransition = nil",
    "draftReply = \"\"",
    "dismiss()",
):
    assert required in detail, f"Owner changes must clear and close the private case: {required}"

assert "SupportTicketsAvailability.ready" in queue
assert "SupportTicketsAvailability.ready" in detail
assert "SupportTicketsAvailability.previewReady" not in queue
assert "SupportTicketsAvailability.previewReady" not in detail
assert "StaffSupportQueueView(appearance: appearance)" in assurance

# Release selects a casework menu or the existing direct Support queue behind
# the assurance gate. Preview reaches Support through its existing sheet.
entry_view = swift_decl(switch, "struct StaffWorkspaceEntryView: View")
release_entry = swift_decl(entry_view, "if CosignBackend.isProduction {")
casework_gate = "if CreatorSafetyReportReviewAvailability.releaseReady || DealCompletionDisputeAvailability.staffReleaseReady {"
assert "StaffSupportAssuranceView(appearance: appearance, destination: .casework)" in swift_decl(release_entry, casework_gate)
assert "StaffSupportAssuranceView(appearance: appearance)" in swift_decl(release_entry, "else if SupportTicketsAvailability.ready {")
assert 'ContentUnavailableView("Staff tools unavailable"' in release_entry
assert "StaffWorkspaceSwitchView(appearance: appearance)" in entry_view
assert "StaffWorkspaceSwitchView(" not in release_entry
assert "StaffSupportQueueView(" not in entry_view

casework = swift_decl(switch, "struct StaffReleaseCaseworkView: View")
for gate, destination in (
    ("SupportTicketsAvailability.ready", "StaffSupportQueueView"),
    ("CreatorSafetyReportReviewAvailability.releaseReady", "StaffCreatorSafetyReportsView"),
    ("DealCompletionDisputeAvailability.staffReleaseReady", "StaffDealCompletionDisputesView"),
):
    assert f"{destination}(appearance: appearance)" in swift_decl(casework, f"if {gate} {{")
assert casework.count("NavigationLink(") == 3
for prohibited in ("StaffAccessManagementView", "PartnerAccessManagementView", "StaffAccountDeletionReviewView"):
    assert prohibited not in entry_view and prohibited not in casework

identity_loader = swift_decl(backend, "static func loadAccountSignupIdentities()")
staff_lookup = swift_decl(identity_loader, "if CosignBackend.staffWorkspaceSwitchEnabled {")
backend_configuration = swift_decl(backend, "enum CosignBackend {")
assert 'COSIGN_ENABLE_STAFF_WORKSPACE_SWITCH' in swift_decl(
    backend_configuration, "static var staffWorkspaceSwitchEnabled: Bool"
)
assert '.rpc("has_current_staff_account")' in staff_lookup
assert "hasStaffRole = false" in identity_loader
assert '.sheet(isPresented: $showingSupportQueue)' in switch
support_sheet = switch[switch.index('.sheet(isPresented: $showingSupportQueue)'):]
support_sheet = support_sheet[:support_sheet.index('.sheet(isPresented: $showingDeletionReview)')]
assert "StaffSupportAssuranceView(appearance: appearance)" in support_sheet
assert "if SupportTicketsAvailability.previewReady {" in switch[
    switch.index("showingSupportQueue"):
    switch.index('.sheet(isPresented: $showingSupportQueue)')
]
assert "case .staff:\n                StaffWorkspaceEntryView(appearance: appearance, onSignOutRequested: onSignOutRequested)" in role_desk
assert "identities.role == .staff" in role_desk
assert "case .staffWorkspace:\n                StaffWorkspaceEntryView(appearance: effectiveAppearance, onSignOutRequested: onSignOutRequested)" in onboarding_start
assert "case .staff:\n                stage = .staffWorkspace" in onboarding_start
assert switch.count("if SupportTicketsAvailability.previewReady {") >= 2
staff_switch_preview_start = switch.index("if SupportTicketsAvailability.previewReady {", switch.index("showingCompletionDisputes"))
staff_access_button = switch[staff_switch_preview_start:
                             switch.index('.accessibilityIdentifier("staffAccessManagement.open")', staff_switch_preview_start)]
assert "if SupportTicketsAvailability.previewReady {" in staff_access_button

# The queue appears only from the exact active identity after its saved Auth
# session is AAL2. It never treats a successful verify response alone as UI state.
assurance_body = swift_decl(assurance, "struct StaffSupportAssuranceView: View")
verified_body = swift_decl(assurance_body, "if case .verified(let identity) = sessionState")
assert "StaffSupportQueueView(appearance: appearance)" in verified_body
assert "StaffReleaseCaseworkView(appearance: appearance)" in verified_body
assert ".id(identity)" in verified_body
update_state = swift_decl(assurance_body, "private func updateState(from session: Session?)")
assert "let identity = EmailAuthService.recoveryIdentity(session)" in update_state
assert "if identity.sessionID == nil { next = .signedOut }" in update_state
assert "else if StaffSupportVerificationPolicy.isElevated(session) { next = .verified(identity) }" in update_state
assert "else { next = .needsCode(identity) }" in update_state
verify_service = swift_decl(assurance, "static func verify(code:")
assert verify_service.index("try Task.checkCancellation()") < verify_service.index(
    "guard try CosignBackend.installStaffAssurance(verified, expected: identity)"
), "Cancellation must stop before the persistent assurance install."
assert "EmailAuthService.recoveryIdentity(pinned) == identity" in verify_service
assert "verifiedTOTP(for: pinned.user).contains(where: { $0.id == factorID })" in verify_service

# Build a local executable from the exact AppAuthStorage, identity policy,
# AAL policy, and snapshot declarations. Only the Auth SDK types are simulated.
auth_storage = swift_decl(backend, "private final class AppAuthStorage: AuthLocalStorage")
email_pkce = swift_decl(backend, "enum NativeEmailPKCEContext")
email_callback_kind_source = (assurance_tests_path.parents[2] / "Cosign/Sources/NativeAuthCallbackURL.swift").read_text()
email_callback_kind = swift_decl(email_callback_kind_source, "enum NativeEmailAuthCallbackKind")
identity_policy = swift_decl(backend, "enum EmailRecoverySessionPolicy")
apple_policy = swift_decl(backend, "enum NativeAppleSessionRevocationPolicy")
snapshot = swift_decl(session_policy_path.read_text(), "struct StaffSensitiveSessionSnapshot")
verification_policy = swift_decl(assurance, "enum StaffSupportVerificationPolicy")
recovery_identity_method = swift_decl(backend, "static func recoveryIdentity(_ session: Session)")
harness_header = '''import CryptoKit
import Foundation

protocol AuthLocalStorage {
    func store(key: String, value: Data) throws
    func retrieve(key: String) throws -> Data?
    func remove(key: String) throws
}

struct UserIdentity: Codable, Equatable {
    let id: String
    let userId: UUID
    let provider: String
}

struct User: Codable, Equatable {
    let id: UUID
    var identities: [UserIdentity]? = nil
}

struct Session: Codable, Equatable {
    let accessToken: String
    let refreshToken: String
    let expiresAt: TimeInterval
    let user: User
    var isExpired: Bool { expiresAt <= Date().timeIntervalSince1970 }
}

enum EmailAuthService {
'''
harness_tail = '''
}

'''
harness = "\n".join([
    harness_header,
    recovery_identity_method,
    harness_tail,
    identity_policy,
    apple_policy,
    snapshot,
    verification_policy,
    email_callback_kind,
    email_pkce,
    auth_storage,
    assurance_tests_path.read_text(),
])
(test_dir / "StaffSupportAssuranceInstallTests.swift").write_text(harness)

# The source fixtures cover server-side AAL2 and exact assignment boundaries:
# assigned AAL2 staff can read their case, while AAL1 and unassigned staff cannot.
assert "set_config('request.jwt.claim.aal', 'aal1'" in scoped_access_sql
assert "set_config('request.jwt.claim.aal', 'aal2'" in scoped_access_sql
assert "AAL1 reviewer read the support queue" in scoped_access_sql
assert "AAL1 reviewer read case details" in scoped_access_sql
assert "AAL2 assigned reviewer could not read queue" in scoped_access_sql
assert "AAL2 assigned reviewer could not read detail" in scoped_access_sql
assert "Unassigned reviewer saw private cases" in scoped_access_sql
assert "AAL1 Staff session was not rejected" in scope_revalidation_sql
assert "Anonymous caller executed Staff scope function" in scope_revalidation_sql
assert "staff_support_ticket_assignments" in scope_revalidation_sql

# Normal authorized use: ordinary queue/case reads stay owner-scoped, while
# the periodic foreground monitor performs only the narrow scope RPC.
assert 'rpc("list_support_tickets"' in service
assert "SupportTicketsService.listForStaff(" in queue_load
assert "expectedOwnerID: requestedActor" in queue_load
assert "currentUserID() == requestedActor" in queue_load
assert "request == requestGeneration" in queue_load
assert "SupportTicketsService.messages(" in detail_load_messages
assert "expectedOwnerID: actorID" in detail_load_messages
assert 'rpc("get_my_staff_support_ticket_scope"' in scope_service
assert "p_ticket_ids: batch" in scope_service
assert "verifyOwner(context, expectedOwnerID: expectedOwnerID)" in scope_service
assert "allowed.isSubset(of: batch)" in scope_service
assert 'error.code == "PGRST202"' in scope_service and "return nil" in scope_service
assert "Task.sleep(for: .seconds(15))" in view
assert "await monitorSupportAccess(recheckQueueScope)" in queue
assert "await monitorSupportAccess(recheckCaseScope)" in detail
assert "guard scenePhase == .active else { return }" in queue
assert "guard scenePhase == .active else { return }" in detail
assert "SupportTicketsService.listForStaff(" not in queue_scope
assert "SupportTicketsService.messages(" not in queue_scope
assert "SupportTicketsService.currentStaffTicketScope(" in queue_scope
assert "SupportTicketsService.listForStaff(" not in detail_scope
assert "SupportTicketsService.messages(" not in detail_scope
assert "SupportTicketsService.currentStaffTicketScope(" in detail_scope
assert "guard let scope else { return false }" in queue_scope
assert "guard let scope else { return false }" in detail_scope

# A lost ticket scope removes just the exact row and closes its selected sheet;
# manager capability loss leaves the assigned case open but removes assignment UI.
assert "visibleIDs.subtracting(scope.ticket_ids)" in queue_scope
assert "tickets.removeAll { unavailableIDs.contains($0.ticket_id) }" in queue_scope
assert "unavailableIDs.contains(selectedTicket.ticket_id)" in queue_scope
assert "self.selectedTicket = nil" in queue_scope
assert "onAccessLost: removeUnavailableCase" in view
case_removal = queue[queue.index("private func removeUnavailableCase("):
                     queue.index("private func applyMutation(")]
assert case_removal.index("requestGeneration += 1") < case_removal.index("tickets.removeAll")
assert "isLoading = false" in case_removal and "isLoadingMore = false" in case_removal
assert "tickets.removeAll { $0.ticket_id == ticketID }" in queue_remove
assert "if selectedTicket?.ticket_id == ticketID { selectedTicket = nil }" in queue_remove
assert "scope.ticket_ids.contains(ticket.ticket_id)" in detail_scope
assert "closeCaseAfterAccessLoss()" in detail_scope
assert "if !scope.can_manage_assignments, canManageAssignments || isLoadingAssignmentControls" in detail_scope
assert "resetAssignmentControls()" in detail_scope
assert "return true" in detail_scope
assert "assignmentGeneration += 1" in detail_reset_assignments
assert "assignmentMembers = []" in detail_reset_assignments
assert "canManageAssignments = false" in detail_reset_assignments
assert "requestGeneration += 1" in detail_close
for field in ("messages = []", "messageCursor = nil", "hasMoreMessages = false", "dismiss()"):
    assert field in detail_close
for attempt_clear in ("clearReply(", "clearTransition(", "clearOwnerReview("):
    assert attempt_clear not in detail_close, "Access loss must preserve secure mutation attempts for recovery."

# Same-session auth changes, scope denials, and late responses are fenced by
# actor/generation state so they cannot repopulate or mutate the closed case.
assert "StaffSensitiveSessionRefreshPolicy.shouldInvalidatePrivateContent(" in detail_auth_watch
assert "closeCaseAfterAccessLoss()" in detail_auth_watch
assert "currentUserID() == ownerID" in queue_scope_current
assert "generation == requestGeneration" in queue_scope_current
assert "currentUserID() == ownerID" in detail_scope_current
assert "generation == requestGeneration" in detail_scope_current
for action in (detail_send_reply, detail_transition, detail_review):
    assert "guard !caseAccessLost, currentUserID() == actorID" in action
    assert "closeCaseIfAccessLost(serviceError)" in action
assert "guard assignmentContextIsCurrent(generation, ownerID: expectedOwnerID) else { return }" in detail_save_assignment
assert "!caseAccessLost && generation == assignmentGeneration" in detail_assignment_context
assert "SupportTicketAttemptStore.loadAssignment(" in detail_load_assignment
assert "pendingAssignment ?? StaffSupportAssignmentAttempt(" in detail_save_assignment
assert detail_save_assignment.index("SupportTicketAttemptStore.saveAssignment(") < \
       detail_save_assignment.index("CosignStaffAccessService.assign(attempt,"), \
    "The original assignment intent must be saved before dispatching it."
assert '.rpc("assign_support_ticket_if_current", params: CosignStaffAssignmentParameters(attempt: attempt))' in assignment_rpc
assert "self.assignmentState = result.state" in detail_save_assignment, \
    "The native route must display the current server assignment from a retry."
assert "error == .unavailable || error == .signedInAccountChanged" in detail_access_policy
member_row_start = switch.index("private func staffMemberRow(_ member: CosignStaffAccessMember)")
member_row_end = switch.index("private func capabilityPicker(", member_row_start)
member_row = switch[member_row_start:member_row_end]
assert '.frame(minWidth: 52, minHeight: 44)' in member_row and \
       '.accessibilityLabel("\\(expandedMemberID == member.user_id ? "Close" : "Edit") permissions for \\(member.email)")' in member_row, \
    "Staff member Edit/Done must retain its action label and meet a 44-point minimum target."

assert "@Environment(\\.dynamicTypeSize) private var dynamicTypeSize" in view, \
    "The Staff queue must adapt case rows to accessibility text sizes"
assert case_row.count("if dynamicTypeSize.isAccessibilitySize") >= 3, \
    "Staff queue subject/status, case/requester, and metadata need stacked accessibility layouts"
assert case_row.count(".fixedSize(horizontal: false, vertical: true)") >= 4, \
    "Accessibility-size case-row text must wrap vertically instead of truncating"
assert ".lineLimit(2)" in case_row and ".lineLimit(1)" in case_row, \
    "The compact standard-size Staff queue rows must retain their existing line limits"

case_header_start = detail.index("private var caseHeader: some View {")
case_header_end = detail.index("private var ownerReviewPanel: some View {", case_header_start)
case_header = detail[case_header_start:case_header_end]
assert "if dynamicTypeSize.isAccessibilitySize" in case_header and \
       "VStack(alignment: .leading, spacing: 5)" in case_header and \
       case_header.count(".fixedSize(horizontal: false, vertical: true)") >= 3, \
    "At accessibility sizes, the full ticket subject and status must stack and wrap vertically"
assert "HStack(alignment: .firstTextBaseline, spacing: 8)" in case_header and \
       ".fixedSize()" in case_header, \
    "Keep the existing compact subject/status header at standard sizes"

picker_start = screenshot_composer.index("PhotosPicker(")
picker_end = screenshot_composer.index("if isLoadingScreenshot", picker_start)
picker = screenshot_composer[picker_start:picker_end]
assert ".frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)" in picker and \
       ".contentShape(Rectangle())" in picker, \
    "The screenshot picker must have a full-width 44-point target"
remove_start = screenshot_composer.index("Button(\"Remove\")")
remove_end = screenshot_composer.index(".disabled(isBusy || pending != nil)", remove_start)
remove = screenshot_composer[remove_start:remove_end]
assert ".frame(minWidth: 44, minHeight: 44)" in remove and \
       ".contentShape(Rectangle())" in remove, \
    "The screenshot Remove control must have a 44-point target"
consent_start = screenshot_composer.index("Button {\n                screenshotConsent.toggle()")
consent_end = screenshot_composer.index("Text(\"One image, up to 2 MB.", consent_start)
consent = screenshot_composer[consent_start:consent_end]
assert ".frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)" in consent and \
       ".contentShape(Rectangle())" in consent, \
    "Screenshot consent must be a full-width 44-point target"
assert ".disabled(screenshotData == nil || isBusy || pending != nil)" in consent, \
    "Screenshot consent must stay disabled until an attachment is ready and the form is idle"

reply_start = service.index('    static func reply(\n')
reply_end = service.index('    static func transition(\n', reply_start)
reply = service[reply_start:reply_end]
assert "SupportTicketReplyResultPolicy.accepts(" in reply, \
    "A reply mutation must apply the tested active-status and version policy to its confirmed result"
assert "SupportTicketMutationVersionPolicy.canAdvance(expectedVersion: attempt.expectedVersion)" in reply, \
    "A reply must be rejected before RPC when its version cannot increment"
transition_start = service.index('    static func transition(\n')
transition_end = service.index('    static func transitionOwnerReview(\n', transition_start)
transition = service[transition_start:transition_end]
assert "SupportTicketTransitionResultPolicy.accepts(" in transition, \
    "A transition mutation must apply the tested requested-status and exact-version policy"
assert "SupportTicketMutationVersionPolicy.canAdvance(expectedVersion: attempt.expectedVersion)" in transition, \
    "A transition must be rejected before RPC when its version cannot increment"
owner_review_start = service.index('    static func transitionOwnerReview(\n')
owner_review_end = service.index('    private static func attachOwnerReviewStates(\n', owner_review_start)
owner_review = service[owner_review_start:owner_review_end]
assert "SupportTicketOwnerReviewResultPolicy.accepts(" in owner_review, \
    "An owner-review mutation must apply the tested state and SQL-compatible version policy"
assert "SupportTicketOwnerReviewAttemptPolicy.accepts(" in owner_review, \
    "An owner-review mutation must reject attempts that cannot advance the PostgreSQL version"
assert attempt_store.count("SupportTicketOwnerReviewAttemptPolicy.accepts(") >= 2, \
    "Owner-review retries must validate versions and restore both requester and staff states"
assert "attempt.nextState != .requested" not in attempt_store, \
    "Staff `reviewed` retries must be restorable after relaunch"
assert "ticket.owner_review_state == .requested" in owner_review_panel and \
       "pendingOwnerReview?.nextState == .reviewed" in owner_review_panel, \
    "A saved staff review retry must remain visible after the case reaches reviewed state"
assert "attempt.nextState == .reviewed" in owner_review_action and \
       "pendingOwnerReview != nil || ticket.owner_review_state == .requested" in owner_review_action, \
    "The staff review action must replay a saved request after its state is already reviewed"
assert attempt_store.count("SupportTicketMutationVersionPolicy.canAdvance(") >= 4, \
    "Reply and transition attempts must validate the int32 increment bound when saved and restored"
assert requester_view.count("!SupportTicketMutationVersionPolicy.canAdvance(expectedVersion: ticket.version)") >= 1, \
    "The Creator reply UI must block a new reply at the PostgreSQL int32 ceiling"
assert view.count("!SupportTicketMutationVersionPolicy.canAdvance(expectedVersion: ticket.version)") >= 2, \
    "Staff reply and transition UI must block new mutations at the PostgreSQL int32 ceiling"
assert "ticket.owner_review_state != .requested" in requester_view and \
       "ticket.version == Int(Int32.max)" in requester_view, \
    "A new requester attempt at int32 max must be blocked unless SQL can no-op"

enum = switch[switch.index("enum CosignStaffCapability:"):]
enum = enum[:enum.index("\n}")]
app_capabilities = set(re.findall(r'^\s+case \w+ = "([a-z_]+:[a-z_]+)"$', enum, re.M))
constraint = migration.split("add constraint staff_capabilities_capability_check", 1)[1]
database_capabilities = set(re.findall(r"'([a-z_]+:[a-z_]+)'", constraint.split("));", 1)[0]))
assert app_capabilities == database_capabilities, (
    "iOS staff capabilities must match the latest database allowlist; "
    f"missing in app: {sorted(database_capabilities - app_capabilities)}, "
    f"missing in database: {sorted(app_capabilities - database_capabilities)}"
)
print("Staff support queue owner-switch and default-off access checks passed.")
print("Staff Support Release/Preview assurance gates and cancellation fence passed.")
print("Support queue accessibility reflow and attachment target checks passed.")
print(f"iOS capability list matches database allowlist ({len(app_capabilities)} values).")
PY

swiftc "$session_policy" "$policy_tests" -o "$test_dir/staff-session-policy-tests"
"$test_dir/staff-session-policy-tests"

swiftc -parse-as-library "$test_dir/StaffSupportAssuranceInstallTests.swift" -o "$test_dir/staff-assurance-install-tests"
"$test_dir/staff-assurance-install-tests"

{
    printf '%s\n' 'import Foundation'
    sed -n '/^struct StaffSupportAssignmentState:/,/^}/p' "$switch"
    sed -n '/^struct StaffSupportAssignmentAttempt:/,/^}/p' "$switch"
    sed -n '/^struct CosignStaffAssignmentParameters:/,/^}/p' "$switch"
    sed -n '/^struct StaffSupportAssignmentResult:/,/^}/p' "$switch"
} > "$test_dir/StaffSupportAssignmentModels.swift"
swiftc "$test_dir/StaffSupportAssignmentModels.swift" \
    "$repo_root/ios/tests/staff-support-queue/StaffSupportAssignmentTests.swift" \
    -o "$test_dir/staff-assignment-tests"
"$test_dir/staff-assignment-tests"

{
    sed -n '/^enum CreatorSafetyReportReviewAvailability {/,/^}/p' \
        "$repo_root/ios/Cosign/Sources/CreatorSafetyReportReviewService.swift"
    sed -n '/^enum DealCompletionDisputeAvailability {/,/^}/p' \
        "$repo_root/ios/Cosign/Sources/DealCompletionDisputesService.swift"
    cat <<'SWIFT'

enum CosignBackend {
    enum CommunitySurface { case friends }
    static var isProduction = true
    static var staffWorkspaceSwitchEnabled = false
    static var community = false
    static var publicContentReportingEnabled = false
    static var completion = false
    static var dealCompletionEnabled: Bool { isProduction && completion }
    static func creatorCommunityEnabled(_ surface: CommunitySurface) -> Bool { isProduction && community }
}

struct Bundle {
    static let main = Bundle()
    static var previewFlags: Set<String> = []
    func object(forInfoDictionaryKey key: String) -> Any? { Self.previewFlags.contains(key) ? "YES" : "NO" }
}

let safetyFlag = "COSIGN_ENABLE_CREATOR_SAFETY_REPORTS_PREVIEW"
let disputeFlag = "COSIGN_ENABLE_DEAL_COMPLETION_DISPUTES_PREVIEW"
Bundle.previewFlags = [safetyFlag, disputeFlag]
for staff in [false, true] {
    for community in [false, true] {
        for publicReports in [false, true] {
            for completion in [false, true] {
                CosignBackend.staffWorkspaceSwitchEnabled = staff
                CosignBackend.community = community
                CosignBackend.publicContentReportingEnabled = publicReports
                CosignBackend.completion = completion
                precondition(!CreatorSafetyReportReviewAvailability.previewReady)
                precondition(!DealCompletionDisputeAvailability.previewReady)
                precondition(CreatorSafetyReportReviewAvailability.ready == (staff && (community || publicReports)))
                precondition(DealCompletionDisputeAvailability.staffReady == (staff && completion))
                precondition(DealCompletionDisputeAvailability.participantReady == completion)
            }
        }
    }
}

CosignBackend.isProduction = false
CosignBackend.staffWorkspaceSwitchEnabled = false
for flags: Set<String> in [[], [safetyFlag], [disputeFlag], [safetyFlag, disputeFlag]] {
    Bundle.previewFlags = flags
    precondition(!CreatorSafetyReportReviewAvailability.releaseReady)
    precondition(!DealCompletionDisputeAvailability.staffReleaseReady)
    precondition(CreatorSafetyReportReviewAvailability.ready == flags.contains(safetyFlag))
    precondition(DealCompletionDisputeAvailability.staffReady == flags.contains(disputeFlag))
    precondition(DealCompletionDisputeAvailability.participantReady == flags.contains(disputeFlag))
}
print("Staff casework requires the Staff workspace and the matching Release feature; Preview gates remain independent.")
SWIFT
} > "$test_dir/StaffCaseworkAvailabilityTests.swift"
swiftc "$test_dir/StaffCaseworkAvailabilityTests.swift" -o "$test_dir/staff-casework-tests"
"$test_dir/staff-casework-tests"

{
    printf '%s\n' 'import Foundation'
    sed -n '/^enum SupportTicketStatus: String, Codable {/,/^}/p' "$service"
    sed -n '/^enum SupportTicketOwnerReviewState: String, Codable, Equatable {/,/^}/p' "$service"
    sed -n '/^enum SupportTicketMutationVersionPolicy {/,/^}/p' "$service"
    sed -n '/^enum SupportTicketReplyResultPolicy {/,/^}/p' "$service"
    sed -n '/^enum SupportTicketTransitionResultPolicy {/,/^}/p' "$service"
    sed -n '/^enum SupportTicketOwnerReviewResultPolicy {/,/^}/p' "$service"
    sed -n '/^enum SupportTicketOwnerReviewAttemptPolicy {/,/^}/p' "$service"
} > "$test_dir/SupportTicketReplyResultPolicy.swift"

macos_sdk=$(xcrun --sdk macosx --show-sdk-path)
macos_version=$(xcrun --sdk macosx --show-sdk-version)
host_arch=$(uname -m)
xcrun swiftc \
    -sdk "$macos_sdk" \
    -target "$host_arch-apple-macosx$macos_version" \
    -module-cache-path "$test_dir/module-cache" \
    "$test_dir/SupportTicketReplyResultPolicy.swift" \
    "$repo_root/ios/Cosign/Tests/SupportTicketReplyResultPolicyTests.swift" \
    -o "$test_dir/support-ticket-reply-policy-tests"
"$test_dir/support-ticket-reply-policy-tests"
