#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
service_file="$repo_root/ios/Cosign/Sources/CreatorPerformanceService.swift"
view_file="$repo_root/ios/Cosign/Sources/CreatorPerformanceView.swift"
test_source="$repo_root/ios/Cosign/Tests/CreatorPerformanceCachedAccountsRefreshPolicyTests.swift"
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-performance-refresh.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM

swift_compiler=$(xcrun --find swiftc)
macos_sdk=$(xcrun --sdk macosx --show-sdk-path)
macos_version=$(xcrun --sdk macosx --show-sdk-version)
host_arch=$(uname -m)
"$swift_compiler" -frontend -parse "$service_file" "$view_file"

{
  printf '%s\n' 'import Foundation'
  sed -n '/^enum CreatorPerformanceCachedAccountsRefreshPolicy {/,/^}/p' "$service_file"
} > "$test_dir/CreatorPerformanceCachedAccountsRefreshPolicy.swift"

"$swift_compiler" \
  -sdk "$macos_sdk" \
  -target "$host_arch-apple-macosx$macos_version" \
  -module-cache-path "$test_dir/module-cache" \
  "$test_dir/CreatorPerformanceCachedAccountsRefreshPolicy.swift" \
  "$test_source" \
  -o "$test_dir/performance-refresh-tests"
"$test_dir/performance-refresh-tests"

python3 - "$view_file" <<'PY'
from pathlib import Path
import sys

view = Path(sys.argv[1]).read_text()
assert "CreatorPerformanceCachedAccountsRefreshPolicy.shouldPreserve(" in view
assert view.count("CreatorPerformanceCachedAccountsRefreshPolicy.shouldPreserve(") == 3
assert "hasCachedAccounts: !accounts.isEmpty" in view
assert "activeOwnerID: activeOwner" in view
assert "CreatorPerformanceServiceError" in view
assert "CreatorYouTubePerformanceServiceError" in view
assert "CreatorInstagramPerformanceServiceError" in view
assert "if !preserveCachedAccounts {" in view
assert 'accessibilityIdentifier("creator-performance-retry-refresh")' in view
assert 'accessibilityIdentifier("creator-performance-youtube-retry-refresh")' in view
assert 'accessibilityIdentifier("creator-performance-instagram-retry-refresh")' in view
assert "else if loadFailed && accounts.isEmpty" in view
assert "else if failed && accounts.isEmpty" in view
assert "Your last confirmed metrics are still shown." in view
print("Creator Performance cached-refresh UI wiring checks passed.")
PY
