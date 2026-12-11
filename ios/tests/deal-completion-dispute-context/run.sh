#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../../.." && pwd)
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-dispute-context.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM

view_source="$repo_root/ios/Cosign/Sources/DealCompletionDisputeViews.swift"
service_source="$repo_root/ios/Cosign/Sources/DealCompletionDisputesService.swift"
stage_source="$repo_root/ios/Cosign/Sources/CreatorDealsService.swift"
policy_source="$test_dir/DealCompletionDisputeMutationContextPolicy.swift"
workspace_test="$repo_root/ios/tests/deal-completion-dispute-context/DealCompletionDisputeContextTests.swift"
workspace_fixture="$test_dir/DealCompletionDisputeContextTests.swift"
swift_compiler=$(xcrun --find swiftc)

"$swift_compiler" -parse "$view_source" "$service_source"

python3 - "$view_source" "$service_source" "$stage_source" "$policy_source" "$workspace_test" "$workspace_fixture" <<'PY'
from pathlib import Path
import sys

view_path, service_path, stage_path, policy_path, test_path, fixture_path = map(Path, sys.argv[1:])
view = view_path.read_text()
service = service_path.read_text()

def block(source: str, marker: str) -> str:
    start = source.index(marker)
    opening = source.index("{", start)
    depth = 0
    for index in range(opening, len(source)):
        if source[index] == "{":
            depth += 1
        elif source[index] == "}":
            depth -= 1
            if depth == 0:
                return source[start:index + 1]
    raise AssertionError(f"Unclosed Swift block: {marker}")

policy = block(service, "enum DealCompletionDisputeMutationContextPolicy {")
panel = block(view, "struct DealCompletionDisputePanel: View {")
perform = block(panel, "private func perform(_ saved: SavedDealCompletionDisputeAttempt,")
receipt_call = perform.index("DealCompletionDisputesService.receipt(")
receipt_guard = perform.index("guard mutationResponseIsCurrent(", receipt_call)
mutation = perform.index("switch attempt", receipt_guard)
mutation_guard = perform.index("guard mutationResponseIsCurrent(", mutation)
assert receipt_call < receipt_guard < perform.index("try applyReceipt(") < mutation
assert perform.index("DealCompletionDisputesService.file(fileAttempt, expectedSession: session)") < mutation_guard
assert perform.index("DealCompletionDisputesService.respond(responseAttempt, expectedSession: session)") < mutation_guard
assert mutation_guard < perform.index("try confirmSaved(") < perform.index("onStageChange?(updatedStage)")
catch = perform[perform.index("        } catch {", mutation):]
assert catch.index("guard mutationResponseIsCurrent(") < catch.index("note = failure.userMessage")
fence = block(panel, "private func mutationResponseIsCurrent(")
assert "verifiedSession == session, currentSession == session" in fence
assert "loadedContextKey == contextKey, scenePhase != .background" in fence

participant_methods = "\n\n".join([perform] + [block(panel, marker) for marker in (
    "private func applyReceipt(", "private func confirmSaved(", "private func mayReadSaved(",
    "private func canRetrySubmission(", "private var caseAllowsResponse: Bool", "private var isFilingStage: Bool",
)] + [fence])
participant_models = "\n\n".join(block(service, marker) for marker in (
    "enum DealCompletionDisputeStatus:", "enum DealCompletionDisputeReason:",
    "struct DealCompletionDisputeFileAttempt:", "struct DealCompletionDisputeResponseAttempt:",
    "enum DealCompletionDisputeAttempt:", "struct DealCompletionDisputeReceipt:",
    "enum DealCompletionDisputeReceiptLookup:", "struct SavedDealCompletionDisputeAttempt:",
    "enum DealCompletionDisputeError:", "struct DealCompletionDisputeMutationResult:",
))

exact_dispute_load = block(service, "static func load(\n        dealID: UUID")
notice_lookup, workroom_lookup = exact_dispute_load.split("} else {", 1)
assert 'rpc("get_my_notified_deal_completion_dispute"' in notice_lookup
assert "p_deal_id: dealID, p_notification_id: notificationID" in notice_lookup
assert 'rpc("get_my_deal_completion_dispute"' in workroom_lookup

workspace = block(view, "struct DealCompletionWorkspaceView: View {")
assert "if DealCompletionDisputeAvailability.participantReady" in workspace
assert "status.matches(dealID: dealID, workspaceID: workspaceID)" in workspace
assert "DealPaymentStatusView" not in workspace
begin = block(workspace, "@MainActor private func begin(_ review:")
assert begin.index("DealPaymentActionAttemptStore.save(attempt, userID: scope.session.ownerID)") < \
    begin.index("await perform(attempt, in: scope, allowSubmission: true)")
complete = block(workspace, "@MainActor private func perform(")
receipt = complete.index("completionReceipt(for: attempt, in: scope)")
status = complete.index("DealPaymentsService.completionStatus(")
submission = complete.index("DealPaymentsService.submitCompletion(")
assert receipt < status < submission
assert "dealID: scope.dealID, workspaceID: scope.workspaceID" in complete[status:submission]
assert "checked.can_submit, checked.contract_version == version" in complete[status:submission]
assert "requestID: attempt.requestID, expectedOwnerID: scope.session.ownerID" in complete[submission:]
assert "expectedSession: scope.session" in complete[submission:]
accepts = block(workspace, "@MainActor private func accepts(_ request:")
assert "!Task.isCancelled && generation == request && activeScope == scope && loadedScope == scope" in accepts
workspace_methods = [complete, accepts] + [block(workspace, marker) for marker in (
    "private struct Scope:", "private struct Review:",
    "@MainActor private func refresh() async", "@MainActor private func recoverSavedReceipt(",
    "private func completionReceipt(", "@MainActor private func finishCompletion(",
    "@MainActor private func showReceiptFailure(", "@MainActor private func clearPrivateState()",
)]

stage = block(stage_path.read_text(), "enum CosignDealStage:")
policy_path.write_text("\n\n".join(["import Foundation", stage, policy, participant_models]) + "\n")
marker = "    // Insert the production completion mutation and context guard."
participant_marker = "    // Insert production participant dispute methods."
test = test_path.read_text()
assert test.count(marker) == 1 and test.count(participant_marker) == 1
fixture_path.write_text(test.replace(marker, "    " + "\n\n    ".join(workspace_methods))
    .replace(participant_marker, "    " + participant_methods))
print("Deal completion receipt-first and exact-dispute stale-response checks passed.")
PY

macos_sdk=$(xcrun --sdk macosx --show-sdk-path)
macos_version=$(xcrun --sdk macosx --show-sdk-version)
host_arch=$(uname -m)
"$swift_compiler" \
  -sdk "$macos_sdk" \
  -target "$host_arch-apple-macosx$macos_version" \
  -module-cache-path "$test_dir/module-cache" \
  "$policy_source" \
  "$workspace_fixture" \
  -o "$test_dir/deal-completion-dispute-context-tests"
"$test_dir/deal-completion-dispute-context-tests"
