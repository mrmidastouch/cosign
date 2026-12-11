#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../../.." && pwd)
detail_source="$repo_root/ios/Cosign/Sources/PublicCampaignDetailView.swift"
application_source="$repo_root/ios/Cosign/Sources/CampaignApplicationService.swift"
swift_compiler=$(xcrun --find swiftc)

"$swift_compiler" -frontend -parse "$detail_source" "$application_source"

python3 - "$detail_source" "$application_source" <<'PY'
from pathlib import Path
import sys

detail = Path(sys.argv[1]).read_text()
application = Path(sys.argv[2]).read_text()

def declaration(source: str, marker: str) -> str:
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
    raise AssertionError(f"Unclosed declaration: {marker}")

intake_label = declaration(detail, "private func intakeLabel(")
intake_symbol = declaration(detail, "private func intakeSymbol(")
intake_color = declaration(detail, "private func intakeColor(")
shop_section = declaration(detail, "private func shopSection(")
shop_image_label = declaration(detail, "private func shopImageAccessibilityLabel(")
deliverable_row = declaration(detail, "private func deliverableRow(")
accepted_status = declaration(application, "static func symbol(for state:")
campaign_header = declaration(detail, "private func header(_ detail: PublicCampaignDetail)")

assert 'isOpen ? "Applications open"' in intake_label, \
    "Campaign-wide availability should read as an open intake state."
assert '"person.2.fill" : "pause.circle.fill"' in intake_symbol, \
    "The open-intake marker should describe applicants, not look like a personal success receipt."
assert 'CosignTheme.darkAppearanceAccent : CosignTheme.appearanceAccent' in intake_color, \
    "Open campaign intake should use the app accent, not the success color."
assert 'case .accepted: "checkmark.circle.fill"' in accepted_status, \
    "A personal accepted application should retain its distinct success symbol."
assert "case .failure:" in shop_section and 'Image(systemName: "photo")' in shop_section, \
    "A failed product image should show an unavailable-image fallback instead of a spinner."
assert "case .empty:" in shop_section and "ProgressView()" in shop_section, \
    "A product image should show progress only while it is loading."
assert 'case .failure:' in shop_image_label and '"Product image \\(index + 1) unavailable"' in shop_image_label, \
    "VoiceOver should identify failed product-image loads as unavailable."
assert 'Text(item.title)' in deliverable_row and 'Text(instructions)' in deliverable_row and \
       deliverable_row.count('.fixedSize(horizontal: false, vertical: true)') == 2 and \
       '.lineLimit(' not in deliverable_row, \
    "Deliverable titles and instructions should wrap vertically without line caps."
assert '.fixedSize()' in deliverable_row and \
       '.frame(minWidth: 30, minHeight: 30)' in deliverable_row and \
       '.frame(width: 30, height: 30)' not in deliverable_row, \
    "The accessibility-scaled deliverable index must not be clipped by a fixed 30pt badge."
brand_name_start = campaign_header.index('Text(detail.brand_display_name)')
fixed_size = '.fixedSize(horizontal: false, vertical: true)'
brand_name_end = campaign_header.index(fixed_size, brand_name_start) + len(fixed_size)
brand_name = campaign_header[brand_name_start:brand_name_end]
assert '.lineLimit(' not in brand_name and \
       '.fixedSize(horizontal: false, vertical: true)' in brand_name, \
    "The campaign detail header must show the full Brand display name at every text size."

print("Creator campaign detail intake, receipt distinction, and product-image fallback checks passed.")
PY
