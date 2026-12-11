#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
applicants="$repo_root/ios/Cosign/Sources/BrandApplicantsView.swift"
campaigns="$repo_root/ios/Cosign/Sources/BrandCampaignsView.swift"
inbox="$repo_root/ios/Cosign/Sources/BrandPrivateInboxView.swift"

xcrun swiftc -frontend -parse "$applicants" "$campaigns" "$inbox"
python3 - "$applicants" "$campaigns" "$inbox" <<'PY'
from pathlib import Path
import sys

applicants, campaigns, inbox = (Path(path).read_text() for path in sys.argv[1:])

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

footer = block(applicants, "@ViewBuilder private var decisionFooter")
assert "shape.fill(.ultraThinMaterial)" in footer
assert "shape.fill(CosignTheme.darkSurface.opacity(0.58))" in footer, \
    "Tint the dark sticky applicant footer so system material cannot read as a gray plate."
assert "shape.fill(CosignTheme.contentGlassWash)" in footer, \
    "Keep the footer's approved light lilac surface."
assert ".overlay(alignment: .top)" in footer and ".ignoresSafeArea()" in footer, \
    "Preserve the decision footer divider and safe-area coverage."

campaign_surface = block(campaigns, "private func campaignControlSurface")
assert "shape.fill(.ultraThinMaterial)" in campaign_surface
assert "shape.fill(CosignTheme.darkSurface.opacity(0.58))" in campaign_surface

for marker in (
    "private func inboxCardSurface",
    "private func inboxContentSurface",
    "private var paginationSurface",
):
    surface = block(inbox, marker)
    if "shape.fill(.ultraThinMaterial)" in surface:
        assert "darkSurface" in surface or "surface.opacity" in surface, \
            f"Dark Brand Inbox material should be tinted: {marker}"

print("Brand applicant footer material is tinted consistently with other Brand content surfaces.")
PY
