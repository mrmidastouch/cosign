#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
source_file="$repo_root/ios/Cosign/Sources/CreatorStripePayoutSetupView.swift"
test_source="$repo_root/ios/Cosign/Tests/CreatorStripeStatusRefreshPolicyTests.swift"
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-stripe-status-refresh.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM

swift_compiler=$(xcrun --find swiftc)
macos_sdk=$(xcrun --sdk macosx --show-sdk-path)
macos_version=$(xcrun --sdk macosx --show-sdk-version)
host_arch=$(uname -m)
"$swift_compiler" -frontend -parse "$source_file"

{
  printf '%s\n' 'import Foundation'
  sed -n '/^enum CreatorStripeConnectStatusRefreshPolicy {/,/^}/p' "$source_file"
} > "$test_dir/CreatorStripeConnectStatusRefreshPolicy.swift"

"$swift_compiler" \
  -sdk "$macos_sdk" \
  -target "$host_arch-apple-macosx$macos_version" \
  -module-cache-path "$test_dir/module-cache" \
  "$test_dir/CreatorStripeConnectStatusRefreshPolicy.swift" \
  "$test_source" \
  -o "$test_dir/stripe-status-refresh-tests"
"$test_dir/stripe-status-refresh-tests"

python3 - "$source_file" <<'PY'
from pathlib import Path
import sys

source = Path(sys.argv[1]).read_text()
assert "CreatorStripeConnectStatusRefreshPolicy.shouldPreserveCachedStatus(" in source
assert "cachedOwnerID: ownerID" in source
assert "activeOwnerID: activeOwnerID" in source
assert "Your last confirmed status is still shown; try again." in source
assert "if !preserveCachedStatus {" in source
print("Creator Stripe status refresh UI wiring checks passed.")
PY
