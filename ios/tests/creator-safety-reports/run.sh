#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../../.." && pwd)
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-creator-safety-reports.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM

policy="$repo_root/ios/Cosign/Sources/CreatorSafetyReportReviewPolicy.swift"
service="$repo_root/ios/Cosign/Sources/CreatorSafetyReportReviewService.swift"
store="$repo_root/ios/Cosign/Sources/CreatorSafetyReportAttemptStore.swift"
view="$repo_root/ios/Cosign/Sources/StaffCreatorSafetyReportsView.swift"
switch="$repo_root/ios/Cosign/Sources/StaffWorkspaceSwitchView.swift"
test_source="$repo_root/ios/tests/creator-safety-reports/CreatorSafetyReportReviewPolicyTests.swift"
main_source="$test_dir/main.swift"
session_policy="$repo_root/ios/Cosign/Sources/StaffSensitiveSession.swift"
evidence_test="$repo_root/ios/tests/creator-safety-reports/CreatorSafetyReportEvidenceTests.swift"
evidence_main="$test_dir/CreatorSafetyReportEvidenceTests.swift"

xcrun swiftc -frontend -parse "$policy" "$service" "$store" "$view" "$switch" "$session_policy"

swift_compiler=$(xcrun --find swiftc)
macos_sdk=$(xcrun --sdk macosx --show-sdk-path)
macos_version=$(xcrun --sdk macosx --show-sdk-version)
host_arch=$(uname -m)
cp "$test_source" "$main_source"
"$swift_compiler" \
    -sdk "$macos_sdk" \
    -target "$host_arch-apple-macosx$macos_version" \
    -module-cache-path "$test_dir/module-cache" \
    "$policy" "$main_source" \
    -o "$test_dir/policy-tests"
"$test_dir/policy-tests"

python3 - "$repo_root" "$evidence_test" "$evidence_main" <<'PY'
from pathlib import Path
import sys

root = Path(sys.argv[1])
service = (root / "ios/Cosign/Sources/CreatorSafetyReportReviewService.swift").read_text()
switch = (root / "ios/Cosign/Sources/StaffWorkspaceSwitchView.swift").read_text()
view = (root / "ios/Cosign/Sources/StaffCreatorSafetyReportsView.swift").read_text()
project = (root / "ios/project.yml").read_text()

assert '"list_creator_safety_reports"' in service
assert '"transition_creator_safety_report"' in service
assert 'p_limit: 26' in service
evidence_start = service.index('static func evidence(')
evidence_end = service.index('static func transition(', evidence_start)
evidence = service[evidence_start:evidence_end]
target_gate = evidence.index('guard content.isValid else')
owner_context = evidence.index('requestContext(expectedOwnerID: expectedOwnerID)')
assurance_gate = evidence.index('guard context.sessionSnapshot.assuranceLevel == "aal2"')
owner_check = 'try await verifyActiveOwner(context)'
assert target_gate < owner_context < assurance_gate < evidence.index(owner_check)
for kind in ['profile', 'message', 'campaign']:
    rpc = evidence.index(f'.rpc("get_staff_safety_report_{kind}_evidence"')
    validate = evidence.index(f'CreatorSafetyReportReviewPolicy.{kind}Evidence(rows, for: content)')
    assert evidence.index(owner_check) < rpc < evidence.index(owner_check, rpc) < validate
assert evidence.count('try await context.requestClient') == 3 and 'p_report_id: content.report_id' in evidence
fallback = evidence[evidence.index('catch let error as PostgrestError where error.code == "PGRST202"'):]
assert fallback.index(owner_check) < fallback.index('return nil') < fallback.index('if content.content_kind.isMessage')
request_context_start = service.index('private static func requestContext(expectedOwnerID: UUID)')
verify_owner_start = service.index('private static func verifyActiveOwner(', request_context_start)
request_context = service[request_context_start:verify_owner_start]
verify_owner = service[verify_owner_start:]
assert 'session.user.id == expectedOwnerID' in request_context
assert 'requestClient: try CosignBackend.client(accessToken: session.accessToken)' in request_context
assert 'identity.sessionID != nil' in request_context
assert 'session.user.id == context.ownerID' in verify_owner and '== context.sessionSnapshot' in verify_owner
assert 'EmailAuthService.recoveryIdentity(session) == context.sessionIdentity' in verify_owner
availability = service[service.index('enum CreatorSafetyReportReviewAvailability {'):
                       service.index('enum CreatorSafetyReportReviewService {')]
assert '!CosignBackend.isProduction &&' in availability
assert '"COSIGN_ENABLE_CREATOR_SAFETY_REPORTS_PREVIEW") as? String == "YES"' in availability
assert 'CosignBackend.isProduction && CosignBackend.staffWorkspaceSwitchEnabled &&' in availability
assert 'CosignBackend.creatorCommunityEnabled(.friends)' in availability
assert 'static var ready: Bool { releaseReady || previewReady }' in availability
release_start = switch.index('struct StaffReleaseCaseworkView: View {')
preview_start = switch.index('struct StaffWorkspaceSwitchView: View {')
assert 'if CreatorSafetyReportReviewAvailability.releaseReady {' in switch[release_start:preview_start]
assert 'if CreatorSafetyReportReviewAvailability.previewReady {' in switch[preview_start:]
assert 'COSIGN_ENABLE_CREATOR_SAFETY_REPORTS_PREVIEW: NO' in project
assert 'StaffCreatorSafetyReportsView(appearance: appearance)' in switch
assert '@Environment(\\.dynamicTypeSize) private var dynamicTypeSize' in view
assert '.task { await watchAuthChanges() }' in view
assert 'for await (event, session) in client.auth.authStateChanges' in view
assert 'StaffSensitiveSessionRefreshPolicy.shouldInvalidatePrivateContent(' in view
assert 'accessToken: session?.accessToken' in view
assert 'clearPrivateQueue(invalidateRequests: true)' in view
assert 'resolveCandidate = nil' in view
clear_start = view.index('@MainActor\n    private func clearPrivateQueue(')
clear_end = view.index('\n    private func currentUserID()', clear_start)
clear_private_queue = view[clear_start:clear_end]
assert 'reports = []' in clear_private_queue and 'resolveCandidate = nil' in clear_private_queue, \
    'Clearing private report data must also drop the selected report retained by the resolve dialog.'
assert 'evidenceSelection = nil' in clear_private_queue
assert '.sheet(item: $evidenceSelection)' in view
card = view[view.index('if let content = report.content {'):view.index('Text(report.details.isEmpty')]
assert 'let presentation = content.content_kind.evidencePresentation' in card
assert 'currentUserID() == actorID, scenePhase == .active' in card
assert 'EvidenceSelection(content: content, ownerID: actorID)' in card
assert 'Label(presentation.action, systemImage:' in card and 'staffSafetyReports.\\(presentation.identifier)' in card
evidence_view = view[view.index('private struct StaffReportEvidenceView:'):]
assert 'if scenePhase == .active {' in evidence_view
assert 'guard !Task.isCancelled, scenePhase != .background else { return }' in evidence_view
assert 'for: content, expectedOwnerID: ownerID' in evidence_view
profile = evidence_view[evidence_view.index('case .loaded(.profile'):evidence_view.index('case .loaded(.campaign')]
assert 'Text(evidence.display_name)' in profile and 'evidence.profile_kind.title' in profile and 'evidence.handle' in profile
assert 'if evidence.updated_since_report {' in profile and 'The profile was updated after this report.' in profile
assert 'Text(bio).accessibilityIdentifier("staffSafetyReports.reportedProfileBio")' in profile
assert 'bio.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty' in profile
assert 'This report has no current public profile to show.' in evidence_view
brief = evidence_view[evidence_view.index('case .loaded(.campaign'):evidence_view.index('case .loaded(.message')]
assert 'Text(evidence.title)' in brief and 'Text(evidence.brief)' in brief and 'Published version' in brief
message = evidence_view[evidence_view.index('case .loaded(.message'):]
assert 'Text(evidence.body)' in message and 'staffSafetyReports.reportedMessageBody' in message
background_start = view.index('.onChange(of: scenePhase)')
background_end = view.index('.onChange(of: filter)', background_start)
background_handler = view[background_start:background_end]
assert 'phase == .background' in background_handler and \
       'clearPrivateQueue(invalidateRequests: true)' in background_handler, \
    'Backgrounding must invalidate in-flight reads and clear all private report state.'
load_start = view.index('private func load(')
load_end = view.index('@MainActor\n    private func startTransition(', load_start)
load = view[load_start:load_end]
assert 'guard scenePhase != .background else { return }' in load, \
    'A conflict or retry path must not start a fresh private queue load after the app is backgrounded.'
assert 'guard CreatorSafetyReportReviewAvailability.ready else' in load
assert 'if reviewError == .actorChanged || reviewError == .unavailable {\n                clearPrivateQueue(invalidateRequests: true)' in load, \
    'A stale or unauthorized staff response must immediately clear cached report references.'
transition_start = view.index('private func performTransition(')
transition_error = view[transition_start:clear_start].split('let reviewError =', 1)[1]
assert 'if reviewError == .actorChanged {\n                clearPrivateQueue(invalidateRequests: true)' in transition_error
assert transition_error.index('if reviewError == .actorChanged') < \
       transition_error.index('CreatorSafetyReportAttemptStore.clear('), \
    'Session invalidation must clear visible reports and preserve the saved transition receipt.'
action_start = view.index('@ViewBuilder\n    private func actionButtons(for report: CreatorSafetyReport)')
action_end = view.index('private var emptyState: some View', action_start)
actions = view[action_start:action_end]
assert 'if dynamicTypeSize.isAccessibilitySize' in actions and \
       'VStack(alignment: .leading, spacing: 8)' in actions and \
       'HStack(spacing: 10)' in actions, \
    'Staff report actions must stack at accessibility sizes and retain the compact standard row.'
assert 'reviewButton(for: report)' in actions and 'resolveButton(for: report)' in actions
assert '.frame(minHeight: 44)' in actions
assert 'staffSafetyReports.review.\\(report.id.uuidString)' in actions and \
       'staffSafetyReports.resolve.\\(report.id.uuidString)' in actions
assert 'Task { await startTransition(report: report, to: .reviewing) }' in actions and \
       'Button("Resolve") { resolveCandidate = report }' in actions
pending_start = view.index('if let attempt = pendingAttempts[report.id]')
pending_end = view.index('} else if attemptRestoreFailures.contains(report.id) {', pending_start)
pending_controls = view[pending_start:pending_end]
assert 'if dynamicTypeSize.isAccessibilitySize' in pending_controls and \
       'VStack(alignment: .leading, spacing: 8)' in pending_controls and \
       'HStack(spacing: 10)' in pending_controls, \
    'Saved transition recovery copy and retry must stack at accessibility sizes while preserving the compact row.'
assert '.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)' in pending_controls and \
       pending_controls.count('staffSafetyReports.retry.\\(report.id.uuidString)') == 2, \
    'Both saved-transition retry layouts must retain the same accessible 44pt action target and identifier.'
retry_start = view.index('private func retryPanel(_ message: String) -> some View {')
retry_end = view.index('\n    private func handle(', retry_start)
retry_panel = view[retry_start:retry_end]
assert '.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)' in retry_panel and \
       '.contentShape(Rectangle())' in retry_panel and \
       '.accessibilityIdentifier("staffSafetyReports.retryLoad")' in retry_panel, \
    'The load-error retry must keep a reliable full-width target and stable identifier.'
print("Safety report RPC wiring, default-off access, and responsive action layout checks passed.")


def declaration(text: str, marker: str) -> str:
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


fixture = Path(sys.argv[2]).read_text()
fixture = fixture.replace("// Insert production evidence methods.", "\n\n    ".join(
    declaration(service, marker) for marker in (
        "private struct RequestContext",
        "static func evidence(",
        "private static func requestContext(",
        "private static func verifyActiveOwner(",
        "private static func mapped(",
    )
))
fixture += "\n\n" + declaration(service, "private struct CreatorSafetyReportEvidenceParameters:")
backend_source = (root / "ios/Cosign/Sources/CosignBackend.swift").read_text()
fixture = fixture.replace("// Insert production recoveryIdentity.",
                          declaration(backend_source, "static func recoveryIdentity("))
fixture += "\n\n" + declaration(backend_source, "enum EmailRecoverySessionPolicy {")
Path(sys.argv[3]).write_text(fixture + "\n")
PY

"$swift_compiler" \
    -sdk "$macos_sdk" \
    -target "$host_arch-apple-macosx$macos_version" \
    -module-cache-path "$test_dir/module-cache" \
    "$policy" "$session_policy" "$evidence_main" \
    -o "$test_dir/evidence-tests"
"$test_dir/evidence-tests"
