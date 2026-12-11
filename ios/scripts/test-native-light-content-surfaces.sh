#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
theme="$repo_root/ios/Cosign/Sources/CosignTheme.swift"
workspace="$repo_root/ios/Cosign/Sources/CreatorDealWorkspaceView.swift"
contract="$repo_root/ios/Cosign/Sources/DealContractLifecycleView.swift"
app="$repo_root/ios/Cosign/Sources/CosignApp.swift"
role_choice="$repo_root/ios/Cosign/Sources/OnboardingRoleChoiceView.swift"
role_desk="$repo_root/ios/Cosign/Sources/RoleDeskViews.swift"
swift_compiler=$(xcrun --find swiftc)
"$swift_compiler" -parse "$theme" "$workspace" "$contract" "$app" "$role_choice" "$role_desk"

python3 - "$theme" "$workspace" "$contract" "$app" "$role_choice" "$role_desk" <<'PY'
from pathlib import Path
import sys

theme = Path(sys.argv[1]).read_text()
workspace = Path(sys.argv[2]).read_text()
contract = Path(sys.argv[3]).read_text()
app = Path(sys.argv[4]).read_text()
role_choice = Path(sys.argv[5]).read_text()
role_desk = Path(sys.argv[6]).read_text()

def block(source: str, marker: str, occurrence: int = 0) -> str:
    start = -1
    cursor = 0
    for _ in range(occurrence + 1):
        start = source.index(marker, cursor)
        cursor = start + len(marker)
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

assert "static let contentGlassWash = softSurface" in theme, \
    "Light content cards should use one opaque fill to avoid gray casts and color bands."

soft_surface = next(line for line in theme.splitlines() if "static let softSurface = Color(" in line)
assert "red: 244.0 / 255, green: 237.0 / 255, blue: 255.0 / 255" in soft_surface, \
    "The shared light content plate should read as pale lilac against the app canvas."

navigation_surface = next(line for line in theme.splitlines()
                          if "static let navigationGlassSurface = Color(" in line)
assert "red: 243.0 / 255, green: 242.0 / 255, blue: 248.0 / 255" in navigation_surface, \
    "Content palette changes must not alter the approved navigation glass tint."

control = block(workspace, "private func workspaceGlassControl() -> some View")
assert "CosignTheme.contentGlassWash" in control
assert "CosignTheme.contentGlassBorder" in control
assert ".glassEffect(.clear" not in control, \
    "Light content actions must not refract the canvas into a gray cast."
assert "CosignTheme.softSurface.opacity(0.72)" not in control, \
    "Do not use a translucent gray-prone plate for the deal workspace action."
assert "CosignTheme.navigationGlassSurface" not in control, \
    "Content controls must stay independent of the approved navigation tint."

for name, surface in [
    ("Deal workspace card", block(workspace, "private func workspaceGlassSurface(cornerRadius: CGFloat,")),
    ("Deal workspace status plate", block(workspace, "private func workspaceStatusSurface(cornerRadius: CGFloat)")),
    ("Deal workspace action", control),
]:
    assert "CosignTheme.darkSurface" in surface, f"{name} needs a stable authored dark surface."
    assert "CosignTheme.darkAppearanceAccent.opacity" in surface, \
        f"{name} should use the shared violet tint in dark appearance."
    assert ".glassEffect(" not in surface, f"{name} must not reuse navigation glass."
    assert ".ultraThinMaterial" not in surface, f"{name} must not inherit system gray material."

contract_surface = block(contract, "@ViewBuilder private func workspaceGlassSurface()")
assert "CosignTheme.darkSurface" in contract_surface
assert "CosignTheme.darkAppearanceAccent.opacity" in contract_surface
assert ".glassEffect(" not in contract_surface
assert ".ultraThinMaterial" not in contract_surface

welcome_tile_surface = block(app, "private func glassSurface(_ shape: RoundedRectangle)")
light_welcome_surface = welcome_tile_surface.rsplit("} else {", 1)[1]
assert "shape.fill(CosignTheme.contentGlassWash)" in light_welcome_surface, \
    "The light welcome mark tile should use the opaque shared lilac fill."
assert ".glassEffect(" not in light_welcome_surface and ".ultraThinMaterial" not in light_welcome_surface, \
    "The light welcome mark tile must not inherit a neutral-gray material cast."

role_surface = block(role_choice, "private func roleCardSurface(")
assert "if #available(iOS 26.0, *), dark" in role_surface, \
    "Role-choice cards should reserve native glass for dark appearance."
assert "if dark {\n                    shape.fill(.ultraThinMaterial)\n                } else {\n                    shape.fill(CosignTheme.contentGlassWash)" in role_surface, \
    "Role-choice fallback should use material only in dark mode and an opaque lilac fill in light mode."

# Authenticated Creator and Brand desks share these surfaces across their
# campaign, inbox, deals, board, and profile routes. Guard both implementations
# so a future platform material or navigation-glass refactor cannot reintroduce
# neutral gray plates in light appearance.
for role, occurrence in (("Creator", 0), ("Brand", 1)):
    desk_surface = block(role_desk, "private func deskGlassSurface(cornerRadius: CGFloat,", occurrence)
    assert "shape.fill(CosignTheme.contentGlassWash)" in desk_surface, \
        f"{role} authenticated desk cards should use the shared pale lilac content fill."
    assert "shape.fill(CosignTheme.darkSurface)" in desk_surface, \
        f"{role} authenticated desk cards should use the authored dark surface."
    assert ".glassEffect(" not in desk_surface and ".ultraThinMaterial" not in desk_surface, \
        f"{role} authenticated desk cards must stay independent of navigation glass and system gray material."
    assert "CosignTheme.navigationGlassSurface" not in desk_surface, \
        f"{role} content cards must remain separate from the approved dock palette."

brand_card = block(theme, "struct CosignBrandCardStyle: ViewModifier")
brand_card_light = brand_card.split("} else {", 1)[1]
assert "shape.fill(CosignTheme.contentGlassWash)" in brand_card_light, \
    "Brand content cards should use the same pale lilac fill as authenticated desk cards."
assert "CosignTheme.contentGlassBorder" in brand_card_light, \
    "Brand content cards should keep the authored lilac content border."
assert ".glassEffect(" not in brand_card_light and "Material" not in brand_card_light, \
    "Brand light content cards must not inherit the navigation glass or system material gray cast."

print("Native light content-surface palette checks passed.")
PY
