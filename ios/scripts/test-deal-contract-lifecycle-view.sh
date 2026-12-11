#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
view="$repo_root/ios/Cosign/Sources/DealContractLifecycleView.swift"
service="$repo_root/ios/Cosign/Sources/DealContractLifecycleService.swift"
signed_copy="$repo_root/ios/Cosign/Sources/SignedDealContractCopyView.swift"
migration="$repo_root/supabase/migrations/20261017000600_deal_contract_lifecycle.sql"
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-deal-contract-realtime.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM
policy="$test_dir/DealContractLifecycleRealtimePolicy.swift"

swiftc -frontend -parse "$view" "$signed_copy"
python3 - "$view" "$migration" "$policy" "$service" "$signed_copy" <<'PY'
from pathlib import Path
import sys

view_path, migration_path, policy_path, service_path, signed_copy_path = map(Path, sys.argv[1:6])
view = view_path.read_text()
migration = Path(sys.argv[2]).read_text()
service = service_path.read_text()
signed_copy = signed_copy_path.read_text()

marker = "enum DealContractLifecycleRealtimeRefreshPolicy {"
start = view.index(marker)
opening = view.index("{", start)
depth = 0
for index in range(opening, len(view)):
    if view[index] == "{":
        depth += 1
    elif view[index] == "}":
        depth -= 1
        if depth == 0:
            policy_path.write_text("import Foundation\n\n" + view[start:index + 1] + "\n")
            break
else:
    raise AssertionError("Unclosed agreement Realtime refresh policy")

assert "status.deal_id == dealID" in view, \
    "Never present a cached agreement from a different deal context."
actions_gate = view[view.index("    private func canShowActions(with status:"): \
                    view.index("    private var clearAttemptButton")]
assert all(condition in actions_gate for condition in (
    "loadedOwnerContextIsCurrent", "!attemptRecoveryBlocked", "!statusNeedsRefresh", "!loading"
)), "Keep lifecycle actions paused unless owner, status, and recovery state are current."
assert '.accessibilityLabel("Refresh agreement status")' in view and \
       '.accessibilityHint("Checks the latest status before agreement actions are available.")' in view, \
    "Expose the refresh control and its effect to assistive technology."
snapshot_start = view.index("struct DealContractCampaignSnapshotView")
snapshot_end = view.index("private var shopImagesSection", snapshot_start)
snapshot = view[snapshot_start:snapshot_end]
product_links = snapshot[snapshot.index("if !productLinks.isEmpty"):snapshot.index("if !examples.isEmpty")]
campaign_examples = snapshot[snapshot.index("if !examples.isEmpty"):]
assert '.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)' in product_links and \
       '.contentShape(Rectangle())' in product_links, \
    "Keep product reference links at least 44 points tall without changing their URL."
assert '.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)' in campaign_examples and \
       '.contentShape(Rectangle())' in campaign_examples, \
    "Keep campaign example links at least 44 points tall while their notes wrap."
for identifier in (
    'deal.contract.status', 'deal.contract.creator-signature',
    'deal.contract.creator-consent', 'deal.contract.creator-sign',
):
    assert f'.accessibilityIdentifier("{identifier}")' in view, \
        f"Keep the accessible Creator signing route state stable: {identifier}."
for identifier in (
    'deal.contract.signed-copy.prepare', 'deal.contract.signed-copy.share',
    'deal.contract.signed-copy.error',
):
    assert f'.accessibilityIdentifier("{identifier}")' in signed_copy, \
        f"Expose the signed-copy action/result route state: {identifier}."

refresh = view[view.index("@MainActor private func refresh() async"):
              view.index("@MainActor private func markReviewed")]
assert "let requestedDealID = dealID" in refresh and \
       refresh.count("requestedDealID == dealID") >= 3, \
    "Discard status responses after the selected deal changes."
assert "if lifecycleError != .retryable" in refresh and \
       "statusNeedsRefresh = true" in refresh, \
    "Keep retryable status failures read-only and require a successful refresh."
assert '.task(id: realtimeTaskKey) { await refreshWhileActive() }' in view and \
       'event: InAppNotificationRealtimeContract.dealContractEvent' in view and \
       'await client.removeChannel(channel)' in view, \
    "Listen to private agreement invalidations and clean up the channel."
assert 'nanoseconds: InAppNotificationRefreshPolicy.activeRefreshIntervalNanoseconds' in view and \
       'await refresh()' in view[view.index('@MainActor private func refreshWhileActive() async'):view.index('@MainActor private func scheduleRealtimeRefresh')], \
    "Refresh agreement status after reconnect and on the active fallback interval."
assert '.task { await watchAuthChanges() }' in view and \
       'status = nil' in view[view.index('@MainActor private func watchAuthChanges() async'):] and \
       'identityRevision += 1' in view, \
    "Clear private agreement state immediately after account changes."

run = view[view.index("@MainActor private func run(_ attempt:"):
            view.index("@MainActor private func discardSavedAttempt")]
assert "attempt.dealID == dealID" in run and \
       "isCurrentContext(for: attempt)" in run, \
    "Ignore stale action results after switching deals or accounts."
assert "clearSavedAttempt(attempt)" in run and \
       "DealContractLifecycleAttemptStore.clear(attempt)" in view, \
    "Clear only the exact saved attempt that earned a result."
assert run.index("guard isCurrentContext(for: attempt), loadedActorSession == session else { return }") < \
       run.index("\n            await refresh()") and "onStageChange(" not in run, \
    "Use a fresh owner-scoped read for the stage after a mutation or idempotent retry."

assert 'actionButton(savedAttempt?.action == .review ? "Retry review" : "Confirm review"' in view, \
    "Use a confirmation action label for the server review transition."
assert "if status.can_review" in view and "if let review = DealContractSignatureReview(status: status)" in view \
       and "if status.can_start" in view, \
    "Keep all review, signature, and start controls behind server eligibility flags."
actions = view[view.index("@ViewBuilder private func contractActions("):view.index("    private func terms(")]
review_and_sign = actions[:actions.index("case .signed:")]
assert review_and_sign.count("initiallyExpanded: true") == 2, \
    "Show the generated agreement open by default before review and signing."
document_component = view[view.index("private struct DealContractDocumentDisclosure:"):]
assert "@State private var isExpanded: Bool" in document_component and \
       "State(initialValue: initiallyExpanded)" in document_component and \
       "DisclosureGroup(title, isExpanded: $isExpanded)" in document_component, \
    "The pre-sign document starts open and remains a user-controlled disclosure."
signed = actions[actions.index("case .signed:"):actions.index("case .completedArchive:")]
archived = actions[actions.index("case .completedArchive:"):actions.index("case .draftGenerated,")]
withdrawn = actions[actions.index("case .withdrawnPreStart:"):actions.index("case .draftGenerated,")]
signed_copy = view[view.index("@ViewBuilder private func signedCopy("):view.index("private func terms(")]
assert "terms(status)" in signed and 'documentView(document, title: "Signed agreement")' in signed, \
    "Keep the signed commercial terms and legal text available after signing, including while work is underway."
assert "terms(status)" in archived and 'documentView(document, title: "Archived agreement")' in archived, \
    "Keep the finalized terms readable after the deal is archived."
assert "status.commercial_terms != nil && status.terms_sha256 != nil" in withdrawn and \
       "signedCopy(status)" in withdrawn, \
    "A withdrawn agreement can show its archived signed proof when the server returns it."
for state in (signed, archived, withdrawn):
    assert "signedCopy(status)" in state, "Show the exact signed copy for every eligible terminal state."
assert "SignedDealContractCopyView(" in signed_copy
assert "dealID: dealID, expectedVersion: status.contract_version, expectedOwnerID: loadedUserID" in signed_copy, \
    "Pin the signed copy to the exact lifecycle version and authenticated owner."
button = view[view.index("private func actionButton("):
               view.index("private func canRetry(")]
disabled = button[button.index(".disabled("):button.index("\n", button.index(".disabled("))]
assert "return Button {" in button and all(
    condition in disabled for condition in ("busy", "loading", "statusNeedsRefresh")
), \
    "Return the action control and disable it during refresh or any in-flight action."
assert 'case "legal_approval_required":' in view and \
       "Cosign’s contract policy is still awaiting legal approval." in view and \
       "You can continue once it’s approved." in view, \
    "Explain that legal approval is pending and the Creator can continue after approval."
assert '"Cosign’s contract policy is still awaiting legal approval. You can continue once it’s approved."' in service, \
    "Map a server approval race to the same clear, non-blaming message."
assert 'case .review: "Review recorded for agreement version' in view and \
       'case .sign: "Signature confirmed for agreement version' in view, \
    "Distinguish the review and signature receipts and identify the exact version."
run_error = run[run.index("        } catch {"):]
assert 'if lifecycleError == .legalApprovalRequired,' in run_error and \
       'displayedStatus?.blocker_code == "legal_approval_required"' in run_error and \
       "failure = nil" in run_error, \
    "After refreshing a confirmed legal blocker, show one actionable blocker instead of a duplicate generic error."

policy_gate = migration[migration.index("create function cosign_private.contract_policy_ready()"):
                       migration.index("create function public.get_deal_contract_lifecycle_status")]
assert "coalesce(config.enabled, false) and policy.policy_version is not null" in policy_gate, \
    "Signing remains gated by an enabled config pinned to an approved policy."
assert "Deliberately no legal-policy or enabled-config row is installed" in migration, \
    "The local lifecycle must stay closed until counsel review and privileged configuration."

print("Deal contract lifecycle view checks passed.")
PY

macos_sdk=$(xcrun --sdk macosx --show-sdk-path)
macos_version=$(xcrun --sdk macosx --show-sdk-version)
host_arch=$(uname -m)
swiftc \
  -sdk "$macos_sdk" \
  -target "$host_arch-apple-macosx$macos_version" \
  -module-cache-path "$test_dir/module-cache" \
  "$policy" \
  "$repo_root/ios/tests/deal-contract-lifecycle/DealContractLifecycleRealtimePolicyTests.swift" \
  -o "$test_dir/deal-contract-realtime-policy-tests"
"$test_dir/deal-contract-realtime-policy-tests"
