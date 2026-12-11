#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../../.." && pwd)
source_file="$repo_root/ios/Cosign/Sources/NativePushRegistrationPolicy.swift"
test_file="$repo_root/ios/tests/native-push-registration/NativePushRegistrationPolicyTests.swift"
swift_compiler=$(xcrun --find swiftc)
macos_sdk=$(xcrun --sdk macosx --show-sdk-path)
macos_version=$(xcrun --sdk macosx --show-sdk-version)
host_arch=$(uname -m)
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-native-push-registration.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM

"$swift_compiler" -parse "$source_file"
"$swift_compiler" -parse "$test_file"
cp "$test_file" "$test_dir/main.swift"
"$swift_compiler" \
    -sdk "$macos_sdk" \
    -target "$host_arch-apple-macosx$macos_version" \
    -module-cache-path "$test_dir/module-cache" \
    "$source_file" "$test_dir/main.swift" \
    -o "$test_dir/native-push-registration-tests"
"$test_dir/native-push-registration-tests"
