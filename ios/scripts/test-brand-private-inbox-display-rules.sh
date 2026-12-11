#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-brand-inbox-tests.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM

swift_compiler=$(xcrun --find swiftc)
macos_sdk=$(xcrun --sdk macosx --show-sdk-path)
macos_version=$(xcrun --sdk macosx --show-sdk-version)
host_arch=$(uname -m)
source="$repo_root/ios/Cosign/Sources/BrandPrivateInboxView.swift"

printf '%s\n' 'import Foundation' > "$test_dir/BrandPrivateInboxDisplayRules.swift"
sed -n '/^enum BrandPrivateInboxDisplayRules {/,/^}/p' \
  "$source" >> "$test_dir/BrandPrivateInboxDisplayRules.swift"

"$swift_compiler" \
  -sdk "$macos_sdk" \
  -target "$host_arch-apple-macosx$macos_version" \
  -module-cache-path "$test_dir/module-cache" \
  "$test_dir/BrandPrivateInboxDisplayRules.swift" \
  "$repo_root/ios/Cosign/Tests/BrandPrivateInboxDisplayRulesTests.swift" \
  -o "$test_dir/brand-private-inbox-display-tests"
"$test_dir/brand-private-inbox-display-tests"
