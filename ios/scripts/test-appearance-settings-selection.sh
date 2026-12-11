#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
source="$repo_root/ios/Cosign/Sources/AppearanceSettingsView.swift"
service="$repo_root/ios/Cosign/Sources/AppearancePreferenceService.swift"
test_source="$repo_root/ios/tests/appearance-settings/AppearancePreferenceOwnerContextTests.swift"
swift_compiler=$(xcrun --find swiftc)
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-appearance-settings.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM
"$swift_compiler" -parse "$source" "$service"

python3 - "$service" "$test_dir/AppearancePreferenceOwnerContext.swift" <<'PY'
from pathlib import Path
import sys

source = Path(sys.argv[1]).read_text()
start = source.index("enum AppearancePreferenceOwnerContext {")
opening = source.index("{", start)
depth = 0
for index in range(opening, len(source)):
    if source[index] == "{":
        depth += 1
    elif source[index] == "}":
        depth -= 1
        if depth == 0:
            Path(sys.argv[2]).write_text("import Foundation\n\n" + source[start:index + 1] + "\n")
            break
else:
    raise AssertionError("Unclosed appearance owner-context policy")
PY

macos_sdk=$(xcrun --sdk macosx --show-sdk-path)
macos_version=$(xcrun --sdk macosx --show-sdk-version)
host_arch=$(uname -m)
"$swift_compiler" \
    -sdk "$macos_sdk" \
    -target "$host_arch-apple-macosx$macos_version" \
    -module-cache-path "$test_dir/module-cache" \
    "$test_dir/AppearancePreferenceOwnerContext.swift" \
    "$test_source" \
    -o "$test_dir/appearance-preference-owner-tests"
"$test_dir/appearance-preference-owner-tests"

python3 - "$source" "$service" <<'PY'
from pathlib import Path
import sys

source = Path(sys.argv[1]).read_text()
service = Path(sys.argv[2]).read_text()

def block(marker: str) -> str:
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

panel = block("private var themePanel")
option = block("private func appearanceOption(")
preview = block("private func appearancePreview(")
option_surface = block("private func optionGlass<Shape: InsettableShape>(")
panel_surface = block("private func glassPanel<Shape: InsettableShape>(")
load = block("@MainActor private func load()")
save = block("@MainActor private func save()")
watch = block("@MainActor private func watchAuthChanges()")

for appearance in ("light", "dark", "system"):
    assert f"appearanceOption(.{appearance})" in panel
    assert f'case .{appearance}: "' in source
    assert f'appearance-option-\\(appearance.rawValue)' in option

assert "Picker(" not in panel, "Appearance choices should be directly comparable in the same view."
assert 'accessibilityIdentifier("appearance-picker")' in panel
assert 'accessibilityIdentifier("appearance-selection-detail")' in panel
assert 'appearancePreview(appearance)' in option
assert 'checkmark.circle.fill' in option
assert 'accessibilityValue(isSelected ? "Selected" : "Not selected")' in option
assert '.accessibilityAddTraits(isSelected ? .isSelected : [])' in option
assert 'appearance == .system' in preview and 'previewHalf(isDark: false)' in preview and 'previewHalf(isDark: true)' in preview
assert 'CosignTheme.lightSelectionSurface' in option_surface
assert 'CosignTheme.contentGlassWash' in option_surface
assert 'CosignTheme.darkSurface' in option_surface
assert 'CosignTheme.darkAppearanceAccent.opacity(isSelected ? 0.16 : 0.05)' in option_surface
for name, surface in (("Appearance option", option_surface), ("Appearance panel", panel_surface)):
    assert '.glassEffect(' not in surface, f"{name} must not borrow gray-prone navigation glass."
    assert '.ultraThinMaterial' not in surface, f"{name} must use a stable authored fill."
    assert 'CosignTheme.darkSurface' in surface
    assert 'CosignTheme.darkAppearanceAccent.opacity' in surface
assert 'CosignTheme.contentGlassWash' in panel_surface
assert 'selected = appearance' in option and 'message = nil' in option
assert 'let effectiveAppearance = value ?? .system' in load
assert 'AppearancePreferenceService.load(expectedUserID: requestOwnerID)' in load
assert 'AppearancePreferenceService.save(' in save
assert 'expectedUserID: expectedOwnerID' in save
assert 'AppearancePreferenceOwnerContext.mayApply(' in load and 'AppearancePreferenceOwnerContext.mayApply(' in save
assert 'if loadedOwnerID == expectedOwnerID' in save and 'resetForAccountChange()' in save
assert 'for await (event, session) in client.auth.authStateChanges' in watch
assert 'AppearancePreferenceOwnerContext.requiresReset(' in watch
assert 'resetForAccountChange()' in watch
assert 'saveAttemptID = UUID()' in source[source.index('@MainActor private func resetForAccountChange()'):]
assert 'saving = false' in source[source.index('@MainActor private func resetForAccountChange()'):]
assert 'AppearancePreferenceOwnerContext.saveAttemptMayFinish(' in save
assert 'expectedOwnerID: session.user.id, activeOwnerID: activeOwnerID' in service
assert 'case ownerChanged' in service
assert service.count('accessToken: session.accessToken') == 2, \
    'Appearance reads and saves must use clients pinned to their initiating access tokens.'
assert service.count('session: requestSession') == 2, \
    'Appearance reads and saves must use the request-only URL session.'
load_service = service[service.index('static func load('):service.index('    static func save(')]
save_service = service[service.index('    static func save('):service.index('\n}', service.index('    static func save('))]
assert 'let row: AppearanceRow? = try await requestClient' in load_service
assert 'let confirmed = try await save(appearance, ownerID: session.user.id, client: requestClient)' in save_service
private_mutations = service[service.index('    private static func save('):]
assert 'CosignBackend.client' not in private_mutations, \
    'Insert, update, and duplicate-row retry must reuse the token-pinned client.'
assert 'if let raced = try await updateOwnedPreference(appearance, userID: ownerID, client: client)' in private_mutations
assert 'onApplied(confirmed)' in save
print("Appearance selection, account ownership, preview, accessibility, persistence, and Swift parsing checks passed.")
PY
