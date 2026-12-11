#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../../.." && pwd)
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-campaign-application-withdrawal.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM

swift_compiler=$(xcrun --find swiftc)
macos_sdk=$(xcrun --sdk macosx --show-sdk-path)
macos_version=$(xcrun --sdk macosx --show-sdk-version)
host_arch=$(uname -m)
service_source="$repo_root/ios/Cosign/Sources/CampaignApplicationService.swift"
view_source="$repo_root/ios/Cosign/Sources/PublicCampaignDetailView.swift"

printf '%s\n' 'import Foundation' > "$test_dir/WithdrawalModels.swift"
sed -n '/^enum CosignApplicationState:/,/^}/p' "$service_source" >> "$test_dir/WithdrawalModels.swift"
sed -n '/^struct CreatorApplicationStatus:/,/^}/p' "$service_source" >> "$test_dir/WithdrawalModels.swift"
sed -n '/^enum CampaignApplicationMutationOwnerPolicy {/,/^}/p' "$service_source" >> "$test_dir/WithdrawalModels.swift"
sed -n '/^struct CampaignApplicationWithdrawalAttempt:/,/^enum CampaignApplicationWithdrawalStoreError/ { /^enum CampaignApplicationWithdrawalStoreError/d; p; }' \
    "$service_source" >> "$test_dir/WithdrawalModels.swift"

printf '%s\n' 'import Foundation' > "$test_dir/ApplicationAttemptModels.swift"
sed -n '/^struct CampaignApplicationAttempt:/,/^}/p' "$service_source" >> "$test_dir/ApplicationAttemptModels.swift"
sed -n '/^enum CampaignApplicationReceiptLookup {/,/^}/p' "$service_source" >> "$test_dir/ApplicationAttemptModels.swift"
sed -n '/^enum CampaignApplicationReceiptContext {/,/^}/p' "$service_source" >> "$test_dir/ApplicationAttemptModels.swift"

"$swift_compiler" -frontend -parse "$service_source" "$view_source" "$repo_root/ios/Cosign/Sources/CampaignApplicationView.swift"

python3 - "$service_source" "$view_source" "$repo_root/ios/Cosign/Sources/CampaignApplicationView.swift" <<'PY'
from pathlib import Path
import sys

service = Path(sys.argv[1]).read_text()
view = Path(sys.argv[2]).read_text()
application_view = Path(sys.argv[3]).read_text()
submit_start = service.index('static func submit(\n        campaignID: UUID,')
submit_end = service.index('static func withdraw(', submit_start)
submit = service[submit_start:submit_end]
for expected in (
    '"withdraw_campaign_application"',
    "p_application_id: attempt.applicationID",
    "p_campaign_version: attempt.campaignVersion",
    "p_expected_state: attempt.expectedState",
    "p_request_id: attempt.requestID",
    "kSecAttrAccessibleWhenUnlockedThisDeviceOnly",
    "expectedCreatorID: UUID",
    "CosignBackend.client(accessToken: session.accessToken)",
    "CampaignApplicationMutationOwnerPolicy.mayDispatch(",
    "let confirmedID: UUID = try await requestClient",
    "let result: CosignApplicationState = try await requestClient",
):
    assert expected in service, f"Missing withdrawal RPC or secure retry persistence: {expected}"
assert "attempt, expectedCreatorID: creatorID" in view, \
    "Withdrawal must be bound to the Creator who owns the receipt."
assert "expectedCreatorID: attempt.creatorID" in application_view, \
    "Application submission must be bound to the Creator who owns the saved attempt."
for expected in (
    "p_expected_published_version: expectedPublishedVersion",
    "p_selected_connection_ids: selectedConnectionIDs",
    "p_pitch: pitch ?? \"\"",
    "p_request_id: requestID",
    "let confirmedID: UUID = try await requestClient",
    "expectedCreatorID: expectedCreatorID",
):
    assert expected in submit, f"Application submit must preserve its exact scoped request: {expected}"
for expected in (
    '"Withdraw this application?"',
    'Button("Withdraw application", role: .destructive)',
    'Text("The Brand will be notified. You can’t reopen this application.")',
    'Button("Retry withdrawal")',
    'withdrawApplication(retrying: true)',
    "CampaignApplicationWithdrawalAttemptStore.save(attempt)",
    "CampaignApplicationWithdrawalAttemptStore.clear(attempt)",
    "restoreWithdrawalAttempt(",
    "reconcileWithdrawalAttempt(",
    'accessibilityIdentifier("campaign.detail.withdraw")',
    'accessibilityIdentifier("campaign.detail.retry-withdrawal")',
):
    assert expected in view, f"Missing confirmed, retryable withdrawal UI: {expected}"
status_button_start = view.index('Button("Check status")')
status_button_end = view.index('accessibilityIdentifier("campaign.detail.refresh-withdrawal-status")', status_button_start)
status_button = view[status_button_start:status_button_end]
assert ".frame(maxWidth: .infinity, minHeight: 44)" in status_button, \
    "Withdrawal status recovery must keep a 44pt minimum target."
assert ".contentShape(Rectangle())" in status_button, \
    "The full withdrawal status target must be tappable."
selected_account_start = application_view.index("Text(platformLabel(connection.platform)")
selected_account_fixed_size = ".fixedSize(horizontal: false, vertical: true)"
selected_account_end = application_view.index(selected_account_fixed_size, selected_account_start) + len(selected_account_fixed_size)
selected_account = application_view[selected_account_start:selected_account_end]
assert ".lineLimit(" not in selected_account, \
    "Selected social-account names in the application form must wrap fully."

for source_name, source in (("campaign detail", view), ("application form and review", application_view)):
    link_offsets = [index for index in range(len(source)) if source.startswith("Link(", index)]
    assert link_offsets, f"Expected external product/example links in {source_name}."
    for link_start in link_offsets:
        label_end = source.find(".accessibilityLabel(", link_start)
        assert label_end >= 0, f"External links in {source_name} must keep explicit VoiceOver labels."
        link = source[link_start:label_end]
        assert ".frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)" in link, \
            f"External links in {source_name} must expose a full-width 44pt target."
        assert ".contentShape(Rectangle())" in link, \
            f"The full external-link target in {source_name} must be tappable."
print("Campaign application withdrawal RPC and UI wiring checks passed.")
PY

"$swift_compiler" \
    -sdk "$macos_sdk" \
    -target "$host_arch-apple-macosx$macos_version" \
    -module-cache-path "$test_dir/module-cache" \
    "$test_dir/WithdrawalModels.swift" \
    "$repo_root/ios/tests/campaign-application-withdrawal/WithdrawalPolicyTests.swift" \
    -o "$test_dir/withdrawal-policy-tests"
"$test_dir/withdrawal-policy-tests"

"$swift_compiler" \
    -sdk "$macos_sdk" \
    -target "$host_arch-apple-macosx$macos_version" \
    -module-cache-path "$test_dir/module-cache" \
    "$test_dir/ApplicationAttemptModels.swift" \
    "$repo_root/ios/tests/campaign-application-withdrawal/ApplicationAttemptPolicyTests.swift" \
    -o "$test_dir/application-attempt-policy-tests"
"$test_dir/application-attempt-policy-tests"
