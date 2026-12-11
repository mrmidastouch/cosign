#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
view="$repo_root/ios/Cosign/Sources/DealReviewView.swift"

swift_compiler=$(xcrun --find swiftc)
"$swift_compiler" -frontend -parse "$view"

python3 - "$view" <<'PY'
from pathlib import Path
import sys

source = Path(sys.argv[1]).read_text()
card_start = source.index("private func reviewCard(")
heading_start = source.index("private var campaignReviewHeading:", card_start)
card = source[card_start:heading_start]
closing_start = source.index("private func reviewClosingLabel(", heading_start)
closing_end = source.index("\n    private var ratingPicker", closing_start)
closing = source[closing_start:closing_end]

assert "ViewThatFits(in: .horizontal)" in card and \
       "reviewClosingLabel(close, wraps: false)" in card and \
       "reviewClosingLabel(close, wraps: true)" in card, \
    "The campaign review title/date must fall back to a stacked layout when the compact row does not fit."
assert ".lineLimit(wraps ? nil : 1)" in closing and \
       ".fixedSize(horizontal: !wraps, vertical: wraps)" in closing, \
    "The stacked review closing date must wrap without truncation."

print("Deal review closing-date responsive layout checks passed.")
PY
