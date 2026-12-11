#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../../.." && pwd)
app_source="$repo_root/ios/Cosign/Sources/CosignApp.swift"
deals_source="$repo_root/ios/Cosign/Sources/CreatorDealsView.swift"

python3 - "$repo_root/ios/Cosign/Sources/CosignTheme.swift" "$deals_source" <<'PY'
from pathlib import Path
import re
import sys

source = Path(sys.argv[1]).read_text()
deals = Path(sys.argv[2]).read_text()

def rgb255(name: str) -> tuple[float, float, float]:
    match = re.search(
        rf"static let {name} = Color\(red: ([0-9.]+) / 255, "
        rf"green: ([0-9.]+) / 255, blue: ([0-9.]+) / 255\)",
        source,
    )
    assert match, f"Missing explicit light palette token: {name}"
    return tuple(float(channel) for channel in match.groups())


surface = rgb255("surface")
soft_surface = rgb255("softSurface")
assert surface[2] - surface[1] <= 4, "Light content surfaces should remain close to white."
assert soft_surface[2] - soft_surface[0] <= 4, "Content plates should stay near-neutral so purple remains an accent."
assert soft_surface[0] < 250 and soft_surface[1] < 250 and soft_surface[2] < 252, \
    "The shared content plate should be a near-white fill below the page canvas."
assert "static let contentGlassWash = softSurface" in source, \
    "Every light content plate should use one consistent opaque fill without gradient cutoffs."
assert "static let contentGlassWash = LinearGradient(" not in source
assert "shape.fill(CosignTheme.contentGlassWash)" in deals, \
    "The high-visibility Creator Deals card should use the shared lilac content surface."

# The approved navigation glass is intentionally separate from content plates.
assert "static let navigationGlassSurface = Color(red: 243.0 / 255, green: 242.0 / 255, blue: 248.0 / 255)" in source
assert "static let navigationGlassActionSurface = Color(red: 245.0 / 255, green: 244.0 / 255, blue: 250.0 / 255)" in source
assert "static let navigationDockSurface = Color(red: 243.0 / 255, green: 242.0 / 255, blue: 249.0 / 255)" in source
assert "static let navigationGlassVeil = navigationDockSurface.opacity(0.90)" in source
assert "let dockVeil: Color = {" in source and "CosignTheme.navigationGlassVeil" in source
assert ".glassEffect(.clear.tint(dockTint).interactive(), in: Capsule())" in source

print("Native light content surface palette checks passed; approved dock tokens are unchanged.")
PY

python3 - "$app_source" <<'PY'
from pathlib import Path
import sys

source = Path(sys.argv[1]).read_text()
assert "UISwitch.appearance().tintColor = UIColor { traits in" in source, \
    "Native switches should replace the default neutral-gray off track."
assert "traits.userInterfaceStyle == .dark ? darkOffTrack : lightOffTrack" in source, \
    "Native off-track tint should adapt to the active appearance."
assert "red: 232.0 / 255" in source and "green: 223.0 / 255" in source \
    and "blue: 249.0 / 255" in source, \
    "Light off tracks should use the shared lavender palette."
print("Native switch off-track palette checks passed.")
PY
