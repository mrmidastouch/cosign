#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-profile-editor-selection.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM

source="$repo_root/ios/Cosign/Sources/ProfileEditorView.swift"
policy_source="$test_dir/ProfileEditorSelectionPolicy.swift"
python3 - "$source" <<'PY'
from pathlib import Path
import sys

source = Path(sys.argv[1]).read_text()
creator = source.split("struct CreatorProfileEditorView: View", 1)[1].split(
    "struct BrandProfileEditorView: View", 1
)[0]
brand = source.split("struct BrandProfileEditorView: View", 1)[1]
for role, editor in (("Creator", creator), ("Brand", brand)):
    choice_grid = editor.split("private func choiceGrid", 1)[1].split(
        "private func binding", 1
    )[0]
    assert "dynamicTypeSize.isAccessibilitySize" in choice_grid and \
           "Array(repeating: GridItem(.flexible(), spacing: 8), count: 2)" in choice_grid, \
        f"{role} profile choices should use two predictable columns, or one for accessibility text sizes."
    assert ".minimumScaleFactor(0.82)" in choice_grid, \
        f"Long {role} option labels should remain legible in narrow layouts."

creator_grid = creator.split("private func choiceGrid", 1)[1].split(
    "private func binding", 1
)[0]
assert ".lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)" in creator_grid and \
       ".fixedSize(horizontal: false, vertical: dynamicTypeSize.isAccessibilitySize)" in creator_grid, \
    "Creator signature labels should stay single-line at normal sizes and wrap at accessibility sizes."
assert "minHeight: dynamicTypeSize.isAccessibilitySize ? 56 : 46" in creator_grid, \
    "Creator choice chips should grow to a comfortable tap target with accessibility text."

brand_grid = brand.split("private func choiceGrid", 1)[1].split(
    "private func binding", 1
)[0]
assert ".lineLimit(1)" in brand_grid and \
       ".fixedSize(horizontal: false, vertical: true)" in brand_grid, \
    "Brand profile option labels should stay on one line and scale down in narrow layouts."
PY
{
    printf '%s\n' 'import Foundation'
    sed -n '/^enum ProfileEditorSelectionPolicy {/,/^}/p' "$source"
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
    "$repo_root/ios/Cosign/Tests/ProfileEditorSelectionPolicyTests.swift" \
    -o "$test_dir/profile-editor-selection-tests"
"$test_dir/profile-editor-selection-tests"
