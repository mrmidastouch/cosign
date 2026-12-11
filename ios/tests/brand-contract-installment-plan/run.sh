#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../../.." && pwd)
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-installment-plan.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM

swift_compiler=$(xcrun --find swiftc)
macos_sdk=$(xcrun --sdk macosx --show-sdk-path)
macos_version=$(xcrun --sdk macosx --show-sdk-version)
host_arch=$(uname -m)

python3 - "$repo_root/ios/Cosign/Sources/BrandContractsService.swift" "$test_dir/InstallmentPlanRules.swift" <<'PY'
from pathlib import Path
import sys

source_path, output_path = map(Path, sys.argv[1:])
source = source_path.read_text()

def block(marker: str) -> str:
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
    raise AssertionError(f"Unclosed source block: {marker}")

markers = (
    "enum BrandContractPaymentSchedule",
    "struct BrandContractInstallmentTerm",
    "enum BrandContractInstallmentPlanRules",
    "enum CosignCurrencyRules",
    "struct BrandContractDraftAttempt",
)
extracted = [block(marker) for marker in markers]
rules = extracted[2]
if "Calendar(identifier: .gregorian)" not in rules:
    raise AssertionError("Date-only installment terms must use Gregorian recurrence arithmetic")
if "Calendar.current" in rules:
    raise AssertionError("Installment recurrence must not inherit the user's display calendar")

output_path.write_text(
    "import Foundation\n\n"
    "enum PaymentLifecycle {\n"
    "    static let maximumSafeMinorUnits: Int64 = 9_007_199_254_740_991\n"
    "    static let maximumInstallments = 52\n"
    "}\n\n"
    + "\n\n".join(extracted)
    + "\n"
)
PY

"$swift_compiler" \
    -sdk "$macos_sdk" \
    -target "$host_arch-apple-macosx$macos_version" \
    -module-cache-path "$test_dir/module-cache" \
    "$test_dir/InstallmentPlanRules.swift" \
    "$repo_root/ios/tests/brand-contract-installment-plan/InstallmentPlanRulesTests.swift" \
    -o "$test_dir/installment-plan-tests"

TZ=America/New_York "$test_dir/installment-plan-tests"
