#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-auth-callback-tests.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT
swift_compiler=$(xcrun --find swiftc)
macos_sdk=$(xcrun --sdk macosx --show-sdk-path)
macos_version=$(xcrun --sdk macosx --show-sdk-version)
host_arch=$(uname -m)

"$swift_compiler" \
  -sdk "$macos_sdk" \
  -target "$host_arch-apple-macosx$macos_version" \
  -module-cache-path "$test_dir/module-cache" \
  "$repo_root/ios/Cosign/Sources/NativeAuthCallbackURL.swift" \
  "$repo_root/ios/Cosign/Tests/NativeAuthCallbackURLTests.swift" \
  -o "$test_dir/native-auth-callback-tests"
"$test_dir/native-auth-callback-tests"
