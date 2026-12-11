#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-rank-path-tests.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM

swift_compiler=$(xcrun --find swiftc)
macos_sdk=$(xcrun --sdk macosx --show-sdk-path)
macos_version=$(xcrun --sdk macosx --show-sdk-version)
host_arch=$(uname -m)
model_source="$repo_root/ios/Cosign/Sources/CreatorRankPathService.swift"

# Compile the production rank DTOs without Supabase or an iOS Simulator so the
# domain contract can be checked independently of app networking.
printf '%s\n' 'import Foundation' > "$test_dir/CreatorRankPathModels.swift"
sed -n '/^struct CreatorRankMilestone:/,/^private struct EmptyCreatorRankPathParameters/ { /^private struct EmptyCreatorRankPathParameters/d; p; }' \
  "$model_source" >> "$test_dir/CreatorRankPathModels.swift"

"$swift_compiler" \
  -sdk "$macos_sdk" \
  -target "$host_arch-apple-macosx$macos_version" \
  -module-cache-path "$test_dir/module-cache" \
  "$test_dir/CreatorRankPathModels.swift" \
  "$repo_root/ios/Cosign/Tests/CreatorRankPathSnapshotTests.swift" \
  -o "$test_dir/creator-rank-path-tests"
"$test_dir/creator-rank-path-tests"
