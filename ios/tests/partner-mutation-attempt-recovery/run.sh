#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../../.." && pwd)
source_file="$repo_root/ios/Cosign/Sources/PartnerWorkspaceViews.swift"
test_file="$repo_root/ios/tests/partner-mutation-attempt-recovery/PartnerMutationAttemptRecoveryTests.swift"
migration_file="$repo_root/supabase/migrations/20261103000500_partner_scoped_summaries.sql"
sql_test_file="$repo_root/supabase/tests/partner_scoped_summaries.sql"
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-partner-mutation-recovery.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM

xcrun swiftc -frontend -parse "$source_file"

python3 - "$source_file" "$test_dir/PartnerMutationAttemptRecovery.swift" "$migration_file" "$sql_test_file" <<'PY'
from pathlib import Path
import sys

source = Path(sys.argv[1]).read_text()
migration = Path(sys.argv[3]).read_text()
sql_test = Path(sys.argv[4]).read_text()

def declaration(text, marker):
    start = text.index(marker)
    opening = text.index("{", start)
    depth = 0
    for end in range(opening, len(text)):
        if text[end] == "{":
            depth += 1
        elif text[end] == "}":
            depth -= 1
            if depth == 0:
                return text[start:end + 1]
    raise AssertionError(f"Unclosed Swift declaration: {marker}")

start = source.index("enum CosignPartnerRelationshipKind:")
end = source.index("private struct PartnerSummaryEnvelope:", start)
envelope = declaration(source, "private struct PartnerSummaryEnvelope:").replace("private struct", "struct", 1)
Path(sys.argv[2]).write_text("import Foundation\nimport Security\n\n" + source[start:end] + envelope + "\n")

summary_start = source.index("struct PartnerWorkspaceSummaryView: View {")
summary_end = source.index("private extension View", summary_start)
summary = source[summary_start:summary_end]
summary_watch_start = summary.index("private func watchAuthChanges() async {")
summary_watch = summary[summary_watch_start:]
assert ".task { await watchAuthChanges() }" in summary, \
    "the Partner summary must observe account and MFA changes while visible"
assert "StaffSensitiveSessionRefreshPolicy.shouldInvalidatePrivateContent" in summary_watch, \
    "summary cache invalidation must follow the shared signed-session policy"
assert "authSessionGeneration &+= 1" in summary_watch and \
       "requestGeneration == authSessionGeneration else { return }" in summary, \
    "a late previous-session read must not restore another session's summary"
assert '.task(id: scenePhase) { await watchAssignmentScope() }' in summary
assert 'get_my_partner_assignment_scope' in source and 'currentScope == summary.assignmentScope' in summary
assert summary.index('guard canApplyScope(requestGeneration, ownerID: activeOwner)') < \
       summary.index('if let currentScope, currentScope == summary.assignmentScope')
assert "self.summary = nil\n            await load()" in summary, \
    "a changed assignment must hide the prior summary before reloading"
assert "self.summary = nil\n            errorMessage" in summary, \
    "authorization or scope-read failure must hide the prior summary"
load_summary = declaration(source, "static func loadSummary(expectedOwnerID:")
versioned_endpoint = load_summary.index('.rpc("get_my_partner_summary_snapshot")')
fallback = load_summary.index('catch let error as PostgrestError where error.code == "PGRST202"')
legacy_endpoint = load_summary.index('.rpc("get_my_partner_summary")')
assert versioned_endpoint < fallback < legacy_endpoint
assert 'try await verifyOwner(context, expectedOwnerID: expectedOwnerID)' in load_summary[fallback:legacy_endpoint]
assert 'let revision = response.versioned ? response.envelope.revision : nil' in load_summary
assert 'guard !response.versioned || revision != nil' in load_summary
assert 'guard summary.isValid' in load_summary
read_revision = declaration(source, "static func summaryRevision(expectedOwnerID:")
assert read_revision.index('.rpc("get_my_partner_summary_revision")') < read_revision.index(
    'catch let error as PostgrestError where error.code == "PGRST202"'
) < read_revision.index('return nil')
assert 'guard CosignPartnerWorkspaceSummary.isValidRevision(revision)' in read_revision
revalidate = declaration(summary, 'private func revalidateAssignmentScope()')
assert revalidate.index('let currentRevision = try await PartnerWorkspaceService.summaryRevision(') < \
       revalidate.index('guard canApplyScope(requestGeneration, ownerID: activeOwner)') < \
       revalidate.index('if currentRevision == summaryRevision { return }'), \
       "a late revision probe must not update a different account or newer summary"
assert revalidate.index('if let summaryRevision = summary.revision') < \
       revalidate.index('let currentScope = try await PartnerWorkspaceService.assignmentScope(')
scope_fence = declaration(summary, 'private func canApplyScope(')
assert all(condition in scope_fence for condition in (
    'scenePhase == .active', '!Task.isCancelled', 'requestGeneration == authSessionGeneration',
    'self.ownerID == ownerID', 'partnerCurrentUserID() == ownerID',
))
summary_load = declaration(summary, 'private func load() async')
assert summary_load.index('requestGeneration == authSessionGeneration') < \
       summary_load.index('guard partnerCurrentUserID() == activeOwner') < summary_load.index('summary = loaded'), \
       "a delayed snapshot cannot restore rows from the previous Partner or reload"

manager_start = source.index("struct PartnerAccessManagementView: View {")
manager = source[manager_start:]
load_start = manager.index("private func load() async {")
load_end = manager.index("@MainActor\n    private func findAccount", load_start)
set_partner_start = manager.index("private func setPartner(_ userID: UUID, active: Bool) async {")
set_assignment_start = manager.index("private func setAssignment(", set_partner_start)
set_assignment_end = manager.index("@MainActor\n    private func reloadManagerLists", set_assignment_start)
select_partner_start = manager.index("private func selectPartner(")
select_partner_end = manager.index("private func setAssignment(", select_partner_start)
set_partner = manager[set_partner_start:set_assignment_start]
set_assignment = manager[set_assignment_start:set_assignment_end]
select_partner = manager[select_partner_start:select_partner_end]
load = manager[load_start:load_end]

assert "PartnerMutationAttemptStore.accessAttempt(" in set_partner
assert "attempt, retry: retry, expectedOwnerID: ownerID" in set_partner
assert set_partner.index("PartnerWorkspaceService.setAccess(") < set_partner.index("clearAccess(")
assert "PartnerMutationAttemptStore.assignmentAttempt(" in set_assignment
assert "attempt, retry: retry, expectedOwnerID: ownerID" in set_assignment
assert set_assignment.index("PartnerWorkspaceService.setAssignment(") < set_assignment.index("clearAssignment(")
for operation, function_name, mutation in (
    ("access", "setAccess", "set_cosign_partner_access"),
    ("assignment", "setAssignment", "set_cosign_partner_brand_assignment"),
):
    write = source.split(f"static func {function_name}(", 1)[1].split("\n    }", 1)[0]
    assert f".{operation}, requestID: attempt.requestID, context: context" in write
    assert write.index("if retry, let receipt = try await managementReceipt(") < write.index(f'.rpc("{mutation}"')
    assert write.index("guard receipt.confirms(attempt)") < write.index(f'.rpc("{mutation}"')
receipt = source.split("private static func managementReceipt(", 1)[1].split("\n    }", 1)[0]
assert 'get_my_partner_management_receipt' in receipt and 'error.code == "PGRST202"' in receipt
assert receipt.count("verifyOwner(context, expectedOwnerID: context.ownerID)") == 2
assert "was confirmed, but its saved retry or current list couldn't be cleared" in set_partner
assert "was confirmed, but its saved retry or current list couldn't be cleared" in set_assignment
assert "PartnerMutationAttemptStore.accessAttempts(ownerID: activeOwner)" in load
assert "PartnerMutationAttemptStore.assignmentAttempts(" in select_partner
assert "PartnerMutationAttemptStore.clearAccess(" not in load
assert "PartnerMutationAttemptStore.clearAssignment(" not in select_partner
assert "pendingAccessAttempts[userID] = attempt" in set_partner
assert "pendingAssignmentAttempts[partner.user_id" in set_assignment
assert "accessRequestIDs" not in manager and "assignmentRequestIDs" not in manager
assert "kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly" in source
assert "private static let service = \"com.cosign.partner-mutation-attempt\"" in source
assert "PartnerMutationAttemptStore.accessAttempts(ownerID: activeOwner)" in manager
assert "PartnerMutationAttemptStore.assignmentAttempts(" in manager
assert '"Retry saved grant"' in manager and '"Retry saved revocation"' in manager
assert '"Retry saved assignment"' in manager and '"Retry saved removal"' in manager
assert "pendingPartnerMutationsCard" in manager and "unlistedAttempts" in manager, \
    "an unlisted saved grant must remain actionable after a view restart"
assert "candidate?.user_id != $0.partnerUserID" in manager, \
    "a searched candidate must have only one saved-change retry"
assert "partnerAttemptIDSuffix(attempt.partnerUserID)" in manager, \
    "unlisted saved changes must show a stable target discriminator"
assert 'accessibilityIdentifier("partnerAccess.retry.' in manager, \
    "unlisted retry controls must have per-account accessibility identifiers"
assert ".onChange(of: email) { _, newValue in" in manager and \
       "if enteredEmail != candidateEmail { self.candidate = nil }" in manager, \
    "editing the lookup email must clear a stale account candidate"
assert ".background(candidate == nil ? CosignTheme.purple : surface, in: Capsule())" in manager, \
    "the lookup action must become secondary while a candidate action is shown"
assert "@State private var authSessionSnapshot: StaffSensitiveSessionSnapshot?" in manager, \
    "Partner management must track the current AAL2 session snapshot"
assert "@State private var authSessionGeneration = 0" in manager, \
    "late private-data responses must be invalidated after session changes"
assert ".task { await watchAuthChanges() }" in manager, \
    "the presented access-management sheet must observe auth and MFA changes itself"
assert ".task(id: scenePhase) { await watchManagementAccess() }" in manager
management_watch = manager.split("private func watchManagementAccess() async {", 1)[1].split("\n    }", 1)[0]
assert 'check_my_partner_management_access' in source
assert management_watch.count("clearOwnerData()") == 2, \
    "backgrounding and a failed capability check must both clear private data"
assert management_watch.index("requestGeneration == authSessionGeneration") < management_watch.rindex("clearOwnerData()"), \
    "a check from an earlier session cannot clear the active manager's roster"
watch_start = manager.index("private func watchAuthChanges() async {")
watch_end = manager.index("private func clearOwnerData()", watch_start)
watch = manager[watch_start:watch_end]
assert "StaffSensitiveSessionRefreshPolicy.shouldInvalidatePrivateContent" in watch, \
    "Partner management must clear cached access when owner or AAL changes"
assert watch.index("clearOwnerData()") < watch.index("await load()"), \
    "clear privileged member data and edit controls before reauthorizing"
assert "authSessionGeneration &+= 1" in manager and \
       "guard requestGeneration == authSessionGeneration, !Task.isCancelled," in load, \
    "an in-flight AAL2 queue read must not repopulate the sheet after session change"
assert "guard requestGeneration == authSessionGeneration else { return }" in set_partner and \
       "guard requestGeneration == authSessionGeneration else { return }" in set_assignment, \
    "in-flight account and assignment actions must not restore stale UI after session change"
assert ".frame(minWidth: 44, minHeight: 44)" in manager, \
    "the Assignments control must meet the 44pt target"
assert ".frame(maxWidth: .infinity, minHeight: 42)" not in manager, \
    "all expanded Partner actions must meet the 44pt target"
assert manager.count(".frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)") >= 5, \
    "compact access and assignment actions must expose 44pt row targets"
assert manager.count(".frame(minWidth: 44, minHeight: 44)") >= 2, \
    "compact inline Partner actions must expose 44pt targets"
assert manager.count(".contentShape(Rectangle())") >= 7, \
    "expanded row targets must have reliable hit shapes"
assert migration.count("request.request_id = p_request_id") >= 2, \
    "grant/revoke and assignment RPCs must resolve retries by the saved request ID"
assert "partner_access_request_reused" in migration and \
       "partner_assignment_request_reused" in migration, \
    "the server must reject a reused request ID with a changed payload"
assert sql_test.count("'8f500000-0000-0000-0000-000000000503'") >= 2
assert sql_test.count("'8f500000-0000-0000-0000-000000000601'") >= 2, \
    "the disposable Partner SQL fixture must exercise exact request replays"
print("Partner mutation retry and refresh wiring checks passed.")
PY

macos_sdk=$(xcrun --sdk macosx --show-sdk-path)
macos_version=$(xcrun --sdk macosx --show-sdk-version)
host_arch=$(uname -m)
xcrun swiftc \
    -sdk "$macos_sdk" \
    -target "$host_arch-apple-macosx$macos_version" \
    -module-cache-path "$test_dir/module-cache" \
    "$test_dir/PartnerMutationAttemptRecovery.swift" \
    "$test_file" \
    -o "$test_dir/partner-mutation-attempt-recovery-tests"
"$test_dir/partner-mutation-attempt-recovery-tests"
