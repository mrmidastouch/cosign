#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
source="$repo_root/ios/Cosign/Sources/ProfileEditorView.swift"
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-brand-profile-auth.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM

policy_source="$test_dir/ProfileEditorAuthContextPolicy.swift"
{
    printf '%s\n' 'import Foundation'
    sed -n '/^enum ProfileEditorAuthContextPolicy {/,/^}/p' "$source"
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
    "$repo_root/ios/Cosign/Tests/BrandProfileAuthContextPolicyTests.swift" \
    -o "$test_dir/brand-profile-auth-context-tests"
"$test_dir/brand-profile-auth-context-tests"

"$swift_compiler" -frontend -parse "$source"
python3 - "$source" <<'PY'
from pathlib import Path
import sys

source = Path(sys.argv[1]).read_text()
_, brand = source.split("struct BrandProfileEditorView: View", 1)

def block(source: str, marker: str) -> str:
    start = source.index(marker)
    opening = source.index("{", start)
    depth = 0
    for index in range(opening, len(source)):
        if source[index] == "{":
            depth += 1
        elif source[index] == "}":
            depth -= 1
            if depth == 0:
                return source[start:index + 1]
    raise AssertionError(f"Unclosed Swift block: {marker}")

assert '.task { await watchAuthChanges() }' in brand, \
    "The Brand profile editor must listen for live account changes."
watcher = block(brand, "@MainActor private func watchAuthChanges() async")
assert "client.auth.authStateChanges" in watcher
assert "ProfileEditorAuthContextPolicy.shouldReset(" in watcher
assert "discardStaleProfileContext(" in watcher and "if nextActorID != nil { await load() }" in watcher
reset = block(brand, "@MainActor private func discardStaleProfileContext(")
for cleared in ("profile = nil", "profileID = nil", "actorUserID = nil",
                "pendingSave = nil", "pendingUpload = nil", "avatarURL = nil"):
    assert cleared in reset, f"Account changes must clear {cleared}."

settings = block(brand, "private var moreSection: some View")
assert 'settingsExpanded.toggle()' in settings and 'if settingsExpanded { settingsRows }' in settings
assert '.accessibilityIdentifier("brand-profile.workspace-settings")' in settings
assert '.accessibilityValue(settingsExpanded ? "Expanded" : "Collapsed")' in settings
assert '.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)' in settings
assert '.contentShape(Rectangle())' in settings

print("Brand profile auth-change clearing and reload wiring checks passed.")
PY
