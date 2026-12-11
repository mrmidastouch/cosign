#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
service_file="$repo_root/ios/Cosign/Sources/CreatorPerformanceService.swift"
test_source="$repo_root/ios/Cosign/Tests/CreatorYouTubePerformanceReceiptPolicyTests.swift"
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-youtube-receipt.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM

swift_compiler=$(xcrun --find swiftc)
macos_sdk=$(xcrun --sdk macosx --show-sdk-path)
macos_version=$(xcrun --sdk macosx --show-sdk-version)
host_arch=$(uname -m)
"$swift_compiler" -frontend -parse "$service_file" "$test_source"

{
  printf '%s\n' 'import Foundation'
  sed -n '/^enum CreatorYouTubePerformanceServiceError:/,/^}/p' "$service_file"
  sed -n '/^enum CreatorYouTubePerformanceReceiptPolicy {/,/^}/p' "$service_file"
} > "$test_dir/CreatorYouTubePerformanceReceiptPolicy.swift"

"$swift_compiler" \
  -sdk "$macos_sdk" \
  -target "$host_arch-apple-macosx$macos_version" \
  -module-cache-path "$test_dir/module-cache" \
  "$test_dir/CreatorYouTubePerformanceReceiptPolicy.swift" \
  "$test_source" \
  -o "$test_dir/youtube-performance-receipt-tests"
"$test_dir/youtube-performance-receipt-tests"

python3 - "$service_file" <<'PY'
from pathlib import Path
import sys

source = Path(sys.argv[1]).read_text()
assert "CreatorYouTubePerformanceReceiptPolicy.accepts(" in source
assert "reportingWindowLength = 28" in source
print("YouTube refresh receipt policy wiring checks passed.")
PY
