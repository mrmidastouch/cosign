#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-deliverable-policy-tests.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM

service_source="$repo_root/ios/Cosign/Sources/DealDeliverablesService.swift"
attempt_source="$repo_root/ios/Cosign/Sources/DealDeliverableAttemptStore.swift"
view_source="$repo_root/ios/Cosign/Sources/DealDeliverablesView.swift"

# Extract the production value types and pure workflow policy so this contract
# can be tested without creating or modifying a hosted deal.
{
    printf '%s\n' 'import Foundation'
    sed -n '/^enum DealDeliverableState:/,/^private struct ListDealDeliverablesParameters:/ { /^private struct ListDealDeliverablesParameters/d; p; }' \
        "$service_source"
    sed -n '/^enum DealDeliverableReviewAction:/,/^enum DealDeliverableReviewAttemptStoreError:/ { /^enum DealDeliverableReviewAttemptStoreError/d; p; }' \
        "$attempt_source"
} > "$test_dir/DealDeliverableWorkflowPolicy.swift"

python3 - "$view_source" <<'PY'
from pathlib import Path
import sys

view = Path(sys.argv[1]).read_text()
required = {
    "The view must combine its known deal stage with server workflow authorization.":
        "serverAllowsWorkflow: item.workflow_open",
    "Creator submission controls must close when the known deal stage is not active.":
        "isPending || (workflowOpen && canSubmit(item.state))",
    "New submissions must recheck the current item against the stage guard.":
        "workflowIsOpen(item), canSubmit(item.state)",
    "Brand review controls must close when the known deal stage is not active.":
        "else if workflowOpen, canReview(item.state)",
    "New review requests must recheck both item snapshots against the stage guard.":
        "current.state == item.state, workflowIsOpen(current)",
}
for message, source in required.items():
    if source not in view:
        raise SystemExit(message)
print("Deal deliverable UI stage-gate checks passed.")
PY

swift_compiler=$(xcrun --find swiftc)
macos_sdk=$(xcrun --sdk macosx --show-sdk-path)
macos_version=$(xcrun --sdk macosx --show-sdk-version)
host_arch=$(uname -m)
"$swift_compiler" \
    -sdk "$macos_sdk" \
    -target "$host_arch-apple-macosx$macos_version" \
    -module-cache-path "$test_dir/module-cache" \
    "$test_dir/DealDeliverableWorkflowPolicy.swift" \
    "$repo_root/ios/Cosign/Tests/DealDeliverableWorkflowPolicyTests.swift" \
    -o "$test_dir/deal-deliverable-workflow-policy-tests"
"$test_dir/deal-deliverable-workflow-policy-tests"
