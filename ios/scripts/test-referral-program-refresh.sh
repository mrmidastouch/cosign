#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
service="$repo_root/ios/Cosign/Sources/ReferralProgramService.swift"
view="$repo_root/ios/Cosign/Sources/CreatorReferralProgramView.swift"
test_source="$repo_root/ios/Cosign/Tests/ReferralProgramCachedDashboardRefreshStateTests.swift"
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-referral-refresh.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM

swift_compiler=$(xcrun --find swiftc)
macos_sdk=$(xcrun --sdk macosx --show-sdk-path)
macos_version=$(xcrun --sdk macosx --show-sdk-version)
host_arch=$(uname -m)
"$swift_compiler" -frontend -parse "$service" "$view"

{
  printf '%s\n' 'import Foundation'
  sed -n '/^enum ReferralProgramDashboardLoadFailure:/,/^}/p' "$service"
  sed -n '/^enum ReferralProgramCachedDashboardRefreshState:/,/^}/p' "$service"
  sed -n '/^enum ReferralProgramLinkPolicy {/,/^}/p' "$service"
  sed -n '/^struct ReferralClaimReceipt:/,/^}/p' "$service"
  sed -n '/^enum ReferralClaimRequestStore {/,/^}/p' "$service"
} > "$test_dir/ReferralProgramCachedDashboardRefreshState.swift"

"$swift_compiler" \
  -sdk "$macos_sdk" \
  -target "$host_arch-apple-macosx$macos_version" \
  -module-cache-path "$test_dir/module-cache" \
  "$test_dir/ReferralProgramCachedDashboardRefreshState.swift" \
  "$test_source" \
  -o "$test_dir/referral-refresh-tests"
"$test_dir/referral-refresh-tests"

python3 - "$service" "$view" <<'PY'
from pathlib import Path
import sys

service, view = (Path(path).read_text() for path in sys.argv[1:])
assert "ReferralProgramCachedDashboardRefreshState.resolve(" in view
assert ".refreshable { await reload() }" in view
assert 'accessibilityIdentifier("creator.referrals.refresh-retry")' in view
assert 'else if loading && dashboard == nil {' in view
assert 'accessibilityIdentifier("creator.referrals.load-error")' in view
assert 'Button("Try again") { Task { await reload() } }' in view
assert 'accessibilityIdentifier("creator.referrals.try-again")' in view
assert 'loadFailure?.title' in view and 'loadFailure?.detail' in view
assert 'errorMessage == "The signed-in account changed. Try again."' not in view
assert 'loadFailure = .accountChanged' in view
assert 'loadFailure = .unavailable' in view
assert "refreshErrorMessage = nil" in view
assert "if dashboard != nil {" in view
assert "The last confirmed status is still shown." not in view  # Guard against stale copy drift.
assert "Your last confirmed status is still shown." in view
assert "enum ReferralProgramCachedDashboardRefreshState" in service
assert "@State private var confirmedClaimAwaitingRefresh: ReferralClaimReceipt?" in view
assert "if claimNeedsRefresh {\n                                    await reload()\n                                } else {\n                                    await claim(currency: currency)\n                                }" in view
assert 'rewardSchedule(dashboard)' in view
assert '"Release window"' in view
assert 'refund_dispute_window_days' in view
assert 'Rewards become available \\(days) days after deal completion, Brand approval, and processor confirmation of the final scheduled payment' in view
assert 'pendingDetail(\n                    "Reward timing"' in view
assert 'For installments, the last approved payment clears before the reward window starts.' in view
assert 'Refunds or chargebacks can reverse a reward.' in view
assert 'The reward release period is still undecided. Rewards stay off during this preview.' in view
assert 'The reward hold period hasn’t been set. Rewards can’t become available until an approved window is configured.' in view
assert 'pendingDetail(\n                    "Reward timing"' in view
assert '30 calendar days' not in view
assert 'pendingDetail(\n                    "Future subscriptions"' in view
pending_launch = view.split("private var pendingLaunchState:", 1)[1].split("private func pendingDetail", 1)[0]
assert "if dynamicTypeSize.isAccessibilitySize" in pending_launch
assert 'Text("Pending launch")' in pending_launch
assert '.dynamicTypeSize(...DynamicTypeSize.xxxLarge)' in pending_launch
assert '.accessibilityHidden(true)' in pending_launch
assert 'Text("PENDING LAUNCH")' in pending_launch
assert '.accessibilityLabel("Pending launch. Referral links and rewards are not active yet.")' in pending_launch
assert 'Cosign subscriptions aren’t offered at launch, so these rewards stay inactive.' in view
assert '50% of a Creator’s subscription payments during the first six months' in view
assert '25% of a Brand’s during its first 12 months' in view
assert 'a $50 bonus; staying subscribed through month 12 earns another $50' in view
assert 'Links, accrual, and claims stay disabled until acceptance and the Owner’s separate release call' in view
assert 'Self-referrals, duplicate accounts, and fabricated activity don’t qualify.' in view
assert 'Label("Refresh balance", systemImage: "arrow.clockwise")' in view
assert "guard !loading, claimingCurrency == nil, claimGate == nil, !claimNeedsRefresh, let ownerID," in view
assert 'currentDashboard.summary.available[currency, default: 0] > 0' in view
code_row = view.split("private func referralCodeRow(", 1)[1].split("private func referralCodeValue(", 1)[0]
assert "if dynamicTypeSize.isAccessibilitySize" in code_row and \
       "VStack(alignment: .leading, spacing: 9)" in code_row and \
       "copyCodeButton(value.code)" in code_row and \
       ".frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)" in code_row, \
    "At accessibility sizes, stack the referral code and preserve a full-width 44pt copy action."
assert "HStack(spacing: 10)" in code_row and "Spacer(minLength: 4)" in code_row, \
    "Keep the compact standard-size code and copy-button row."
code_value = view.split("private func referralCodeValue(", 1)[1].split("private func copyCodeButton(", 1)[0]
assert "Text(code)" in code_value and \
       ".fixedSize(horizontal: false, vertical: true)" in code_value and \
       '.accessibilityIdentifier("creator.referrals.code")' in code_value, \
    "Keep the complete referral code selectable and vertically flexible."
copy_button = view.split("private func copyCodeButton(", 1)[1].split("private func summaryCard(", 1)[0]
assert "UIPasteboard.general.string = code" in copy_button and \
       'statusMessage = "Referral code copied."' in copy_button and \
       '.accessibilityIdentifier("creator.referrals.copy-code")' in copy_button, \
    "Preserve the copy callback, confirmation, and accessibility identifier."
assert 'statusMessage = "Claim recorded. Refresh your balance before making another claim."' in view
reload = view.split("private func reload() async {", 1)[1].split("\n    }", 1)[0]
confirmed_refresh = reload.split("if let claim = confirmedClaimAwaitingRefresh {", 1)[1].split("\n            }", 1)[0]
assert 'confirmedClaimAwaitingRefresh = nil' in confirmed_refresh
assert 'ReferralClaimRequestStore.clear(' in confirmed_refresh
assert 'statusMessage = "Claim confirmed in your Cosign balance ledger."' in confirmed_refresh
claim_write = service.split("static func claim(", 1)[1].split("static func recoverClaims(", 1)[0]
assert 'ReferralClaimRequestStore.retain(' in claim_write
assert 'ReferralClaimRequestStore.clear(' not in claim_write
recovery_read = reload.index("ReferralProgramService.recoverClaims(expectedOwnerID: authenticatedOwner)")
dashboard_read = reload.index("ReferralProgramService.load(expectedOwnerID: authenticatedOwner)")
clear_request = reload.index("ReferralClaimRequestStore.clear(")
assert recovery_read < dashboard_read < clear_request
assert "guard requestGeneration == generation else { return }" in reload[dashboard_read:clear_request]
recovery = service.split("static func recoverClaims(", 1)[1].split("private static func requestContext(", 1)[0]
assert '.rpc("get_my_referral_claim_receipts"' in recovery
assert 'claim_referral_rewards' not in recovery
assert 'try verifyOwner(context, expectedOwnerID: expectedOwnerID)' in recovery
assert 'batch.contains($0.request_id) && $0.matches(pending)' in recovery
print("Referral refresh UI wiring checks passed.")
PY
