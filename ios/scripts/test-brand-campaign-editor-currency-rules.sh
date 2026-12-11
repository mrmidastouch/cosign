#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
editor="$repo_root/ios/Cosign/Sources/BrandCampaignDraftEditorView.swift"
contracts="$repo_root/ios/Cosign/Sources/BrandContractsService.swift"
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-brand-campaign-currency.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM

{
  printf '%s\n' 'import Foundation'
  sed -n '/^enum CosignCurrencyRules {/,/^}/p' "$contracts"
  sed -n '/^enum BrandContractPaymentSchedule:/,/^}/p' "$contracts"
  printf '%s\n' 'enum PaymentLifecycle { static let maximumSafeMinorUnits: Int64 = Int64.max }'
  sed -n '/^enum BrandContractPaymentReadiness:/,/^}/p' "$contracts"
} > "$test_dir/CosignCurrencyRules.swift"

cat > "$test_dir/main.swift" <<'SWIFT'
import Foundation

func expect(_ code: String, _ digits: Int?) {
    let result = CosignCurrencyRules.fractionDigits(for: code)
    precondition(result == digits, "Unexpected minor-unit precision for \(code): \(String(describing: result))")
}

expect("USD", 2)
expect("jpy", 0)
expect(" BHD ", 3)
expect("ZZZ", nil)
expect("US", nil)
expect("", nil)

let unsupportedCode = BrandContractPaymentReadiness.evaluate(
    schedule: .onCompletion,
    flatPayMinor: 100,
    currencyCode: "ZZZ",
    commissionTerms: nil
)
precondition(unsupportedCode == .currencyRequired,
    "Contract payment readiness must reject invented currency codes.")

for schedule in BrandContractPaymentSchedule.allCases {
    let supportedCode = BrandContractPaymentReadiness.evaluate(
        schedule: schedule,
        flatPayMinor: 100,
        currencyCode: "USD",
        commissionTerms: nil
    )
    precondition(supportedCode == .compatible,
        "Contract payment readiness should accept supported schedule \(schedule.rawValue).")
}

let unsupportedCommission = BrandContractPaymentReadiness.evaluate(
    schedule: .monthly,
    flatPayMinor: 100,
    currencyCode: "USD",
    commissionTerms: "10% commission"
)
precondition(unsupportedCommission == .commissionUnsupported,
    "Installment support must not bypass the commission-term restriction.")
print("Brand campaign and contract schedule/currency checks passed.")
SWIFT

swift_compiler=$(xcrun --find swiftc)
macos_sdk=$(xcrun --sdk macosx --show-sdk-path)
macos_version=$(xcrun --sdk macosx --show-sdk-version)
host_arch=$(uname -m)
"$swift_compiler" \
  -sdk "$macos_sdk" \
  -target "$host_arch-apple-macosx$macos_version" \
  -module-cache-path "$test_dir/module-cache" \
  "$test_dir/CosignCurrencyRules.swift" \
  "$test_dir/main.swift" \
  -o "$test_dir/currency-rules-tests"
"$test_dir/currency-rules-tests"

python3 - "$editor" "$contracts" <<'PY'
from pathlib import Path
import sys

editor = Path(sys.argv[1]).read_text()
contracts = Path(sys.argv[2]).read_text()
assert "let validCurrency = CosignCurrencyRules.fractionDigits(for: currency) != nil" in editor, \
    "Publish readiness must reject currencies without a known ISO minor-unit scale."
assert 'guard CosignCurrencyRules.fractionDigits(for: currency) != nil else' in editor, \
    "Draft payload construction must enforce the same currency policy."
assert 'guard CosignCurrencyRules.fractionDigits(for: adCurrency) != nil else' in editor, \
    "Meta Ads budgets must reject invented currency codes too."
minor_amount = editor[editor.index("enum CampaignEditorAmountRules {"):editor.index("enum CampaignMetaAdsBudgetRules {")]
assert "CosignCurrencyRules.fractionDigits(for: currency)" in minor_amount, \
    "Minor-unit conversion must use the same validated currency precision."
readiness = contracts[contracts.index("enum BrandContractPaymentReadiness:"):contracts.index("struct BrandContractCard:")]
assert "CosignCurrencyRules.fractionDigits(for: currencyCode) != nil" in readiness, \
    "Contract payment readiness must reject unsupported ISO currency codes."
print("Brand campaign payout, ad-budget, and contract readiness wiring checks passed.")
PY
