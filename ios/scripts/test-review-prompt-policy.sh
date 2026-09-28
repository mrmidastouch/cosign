#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
temporary_directory=$(mktemp -d)
trap 'rm -rf "$temporary_directory"' EXIT HUP INT TERM

swift_compiler=${SWIFTC:-$(xcrun --find swiftc)}
macos_sdk=$(xcrun --sdk macosx --show-sdk-path)
"$swift_compiler" \
  -sdk "$macos_sdk" \
  -module-cache-path "$temporary_directory/module-cache" \
  "$repo_root/ios/Cosign/Sources/ReviewPromptPolicy.swift" \
  "$repo_root/ios/tests/review-prompt-policy/main.swift" \
  -o "$temporary_directory/review-prompt-policy-tests"
"$temporary_directory/review-prompt-policy-tests"
