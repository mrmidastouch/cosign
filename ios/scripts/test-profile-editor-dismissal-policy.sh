#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-profile-editor-dismissal.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM

source="$repo_root/ios/Cosign/Sources/ProfileEditorView.swift"
policy_source="$test_dir/ProfileEditorDismissalPolicy.swift"
{
    printf '%s\n' 'import Foundation'
    sed -n '/^enum ProfileEditorDismissalPolicy {/,/^}/p' "$source"
} > "$policy_source"

swift_compiler=$(xcrun --find swiftc)
macos_sdk=$(xcrun --sdk macosx --show-sdk-path)
macos_version=$(xcrun --sdk macosx --show-sdk-version)
host_arch=$(uname -m)
"$swift_compiler" \
    -sdk "$macos_sdk" \
    -target "$host_arch-apple-macosx$macos_version" \
    -module-cache-path "$test_dir/module-cache" \
    "$policy_source" \
    "$repo_root/ios/Cosign/Tests/ProfileEditorDismissalPolicyTests.swift" \
    -o "$test_dir/profile-editor-dismissal-tests"
"$test_dir/profile-editor-dismissal-tests"

python3 - "$source" <<'PY'
from pathlib import Path
import sys

source = Path(sys.argv[1]).read_text()
creator, brand = source.split("struct BrandProfileEditorView: View", 1)
assert 'Button(action: requestExit)' in creator
assert 'accessibilityIdentifier("creator-profile.back")' in creator
assert '.navigationBarBackButtonHidden(true)' in creator
assert '.interactiveDismissDisabled(requiresExitConfirmation)' in creator
assert '.confirmationDialog(' in creator
assert 'Button("Discard changes", role: .destructive)' in creator
assert 'Button("Keep editing", role: .cancel)' in creator
assert 'Your unsaved profile changes will be lost.' in creator
assert 'struct BrandProfileEditorView: View' not in creator
assert 'dismiss()' in brand
print("Creator profile exit confirmation wiring checks passed.")
PY
