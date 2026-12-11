#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
editor="$repo_root/ios/Cosign/Sources/BrandCampaignDraftEditorView.swift"
contracts="$repo_root/ios/Cosign/Sources/BrandContractsService.swift"
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-campaign-compensation.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM

{
  printf '%s\n' 'import Foundation'
  sed -n '/^enum CosignCurrencyRules {/,/^}/p' "$contracts"
  sed -n '/^private enum CampaignEditorError:/,/^}/p' "$editor"
  sed -n '/^enum CampaignEditorAmountRules {/,/^}/p' "$editor"
} > "$test_dir/CampaignEditorCompensationRules.swift"

swift_compiler=$(xcrun --find swiftc)
macos_sdk=$(xcrun --sdk macosx --show-sdk-path)
macos_version=$(xcrun --sdk macosx --show-sdk-version)
host_arch=$(uname -m)
"$swift_compiler" -frontend -parse "$editor"
"$swift_compiler" \
  -sdk "$macos_sdk" \
  -target "$host_arch-apple-macosx$macos_version" \
  -module-cache-path "$test_dir/module-cache" \
  "$test_dir/CampaignEditorCompensationRules.swift" \
  "$repo_root/ios/Cosign/Tests/CampaignEditorCompensationRulesTests.swift" \
  -o "$test_dir/campaign-compensation-tests"
"$test_dir/campaign-compensation-tests"

python3 - "$editor" <<'PY'
from pathlib import Path
import sys

source = Path(sys.argv[1]).read_text()
readiness = source[source.index("private var publishReadinessIssues"):source.index("private var canPublish")]
assert "CampaignEditorAmountRules.readinessIssue(" in readiness, \
    "Saved payout data must be revalidated before campaign publication."
assert "if flatPayIssue == nil && (flatPay ?? 0) <= 0 && !hasCompensationTerms" in readiness, \
    "Other compensation terms may waive a positive flat payout, but must not mask an invalid amount."
terms = source[source.index("private var compensationAndDeliverables"):source.index("private var creatorRequirements")]
assert 'accessibilityIdentifier("brand.campaign-editor.flat-payout-error")' in terms, \
    "Payout validation must be announced beside the fields it belongs to."
print("Campaign editor payout readiness wiring checks passed.")
PY
