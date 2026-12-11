#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
deals="$repo_root/ios/Cosign/Sources/CreatorDealsView.swift"
notifications="$repo_root/ios/Cosign/Sources/InAppNotificationsView.swift"
creator_accounts="$repo_root/ios/Cosign/Sources/CreatorAccountsStepView.swift"
brand_business="$repo_root/ios/Cosign/Sources/BrandBusinessStepView.swift"
auth="$repo_root/ios/Cosign/Sources/EmailAuthPreviewView.swift"
contracts="$repo_root/ios/Cosign/Sources/DealContractLifecycleView.swift"
swift_compiler=$(xcrun --find swiftc)

"$swift_compiler" -parse "$deals" "$notifications" "$creator_accounts" "$brand_business" "$auth" "$contracts"

python3 - "$deals" "$notifications" "$creator_accounts" "$brand_business" "$auth" "$contracts" <<'PY'
from pathlib import Path
import sys

deals = Path(sys.argv[1]).read_text()
notifications = Path(sys.argv[2]).read_text()
creator_accounts = Path(sys.argv[3]).read_text()
brand_business = Path(sys.argv[4]).read_text()
auth = Path(sys.argv[5]).read_text()
contracts = Path(sys.argv[6]).read_text()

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

deal_surface = block(deals, "private struct CreatorDealsSurface: ViewModifier")
notification_surface = block(notifications, "@ViewBuilder private func glassSurface<Shape: InsettableShape>")

for name, surface in [
    ("Creator deal cards", deal_surface),
    ("Creator notification cards", notification_surface),
]:
    assert (
        "CosignTheme.contentGlassWash" in surface
        or "CosignTheme.softSurface" in surface
        or "shape.fill(lightPlate)" in surface
    ), f"{name} must use an authored lilac light content fill."
    assert (
        "CosignTheme.darkAppearanceAccent.opacity" in surface or "plateTint.opacity" in surface
    ), f"{name} must tint dark plates lilac."
    assert ".glassEffect(" not in surface, f"{name} should not reuse navigation glass on content plates."
    assert ".ultraThinMaterial" not in surface, f"{name} should not inherit the system gray material cast."
    assert ".thinMaterial" not in surface and ".regularMaterial" not in surface, \
        f"{name} should keep a stable authored content color."

assert "CosignTheme.contentGlassWash" in deal_surface, \
    "The large Creator Deals plate should use the shared light-lilac content surface."

print("Creator deal and notification content-plate checks passed.")

for name, source, marker in [
    ("Creator onboarding fields", creator_accounts, "private struct CreatorFieldStyle"),
    ("Brand onboarding fields", brand_business, "private struct BrandFieldStyle"),
    ("Email auth fields", auth, "struct AuthFieldStyle"),
]:
    style = block(source, marker)
    assert "CosignTheme.surface" in style, f"{name} should use the shared authored light field surface."
    assert ": .white" not in style, f"{name} should not fall back to a stark white plate."

assert ".background(dark ? CosignTheme.darkSurface : CosignTheme.surface," in contracts, \
    "Creator contract-signature entry should use the shared authored light field surface."

print("Creator and Brand form content-surface checks passed.")
PY
