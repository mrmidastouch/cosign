#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
brand_creator="$repo_root/ios/Cosign/Sources/BrandCreatorDiscoveryView.swift"
brand_billing="$repo_root/ios/Cosign/Sources/BrandBillingView.swift"
brand_outreach="$repo_root/ios/Cosign/Sources/BrandOutreachComposerView.swift"
swift_compiler=$(xcrun --find swiftc)

"$swift_compiler" -frontend -parse "$brand_creator" "$brand_billing" "$brand_outreach"

python3 - "$brand_creator" "$brand_billing" "$brand_outreach" <<'PY'
from pathlib import Path
import sys

creator, billing, outreach = (Path(path).read_text() for path in sys.argv[1:])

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

filters = block(creator, "@ViewBuilder private func filterSurface(selected: Bool)")
assert "shape.fill(CosignTheme.selectionSurface(isDark: dark))" in filters, \
    "Selected Brand creator filters need the shared lilac selection fill."
assert "shape.fill(CosignTheme.contentGlassWash)" in filters, \
    "Unselected Brand creator filters need the shared opaque content fill."
assert ".glassEffect(.clear" not in filters, \
    "Light Brand creator filters must not layer clear glass over their content plates."

status = block(billing, "private func statusCapsule(_ status: String)")
assert "capsule.fill(CosignTheme.contentGlassWash)" in status
assert ".glassEffect(.clear" not in status, \
    "Status labels should use the stable content fill in light appearance."

control = block(outreach, "@ViewBuilder private func controlSurface(cornerRadius: CGFloat)")
assert "shape.fill(CosignTheme.contentGlassWash)" in control
assert ".glassEffect(.clear" not in control, \
    "Outreach controls should not borrow clear navigation glass in light appearance."

print("Brand workspace light content-plate consistency checks passed.")
PY
