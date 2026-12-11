#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../../.." && pwd)
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-payment-cycle-schedule.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM

swift_compiler=$(xcrun --find swiftc)
macos_sdk=$(xcrun --sdk macosx --show-sdk-path)
macos_version=$(xcrun --sdk macosx --show-sdk-version)
host_arch=$(uname -m)

python3 - "$repo_root/ios/Cosign/Sources/DealPaymentsService.swift" "$test_dir/DealPaymentCycleModels.swift" <<'PY'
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
    "enum DealPaymentFundingStatus",
    "enum DealPaymentSubmissionStatus",
    "enum DealPaymentCycleState",
    "enum DealPaymentLiveReversalState",
    "struct DealPaymentTestAdjustment:",
    "struct DealPaymentCycle:",
    "enum DealPaymentTimestamp {",
)
output_path.write_text(
    "import Foundation\n\n"
    + "\n\n".join(block(marker) for marker in markers)
    + "\n"
)
PY

"$swift_compiler" \
    -sdk "$macos_sdk" \
    -target "$host_arch-apple-macosx$macos_version" \
    -module-cache-path "$test_dir/module-cache" \
    "$repo_root/ios/Cosign/Sources/PaymentLifecycle.swift" \
    "$test_dir/DealPaymentCycleModels.swift" \
    "$repo_root/ios/tests/deal-payment-cycle-schedule/DealPaymentCycleScheduleTests.swift" \
    -o "$test_dir/payment-cycle-schedule-tests"

TZ=America/New_York "$test_dir/payment-cycle-schedule-tests"
