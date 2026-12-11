#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
source="$repo_root/ios/Cosign/Sources/BrandCampaignDraftEditorView.swift"

swiftc -frontend -parse "$source"
python3 - "$source" <<'PY'
from pathlib import Path
import sys

source = Path(sys.argv[1]).read_text()
focus = ".focused($editorKeyboardFocused)"
assert source.count("@FocusState private var editorKeyboardFocused: Bool") == 1, \
    "The editor should own one focus state for keyboard dismissal."
assert source.count("TextField(") + source.count("TextEditor(") == 4, \
    "Update this regression check when the editor adds or removes a text input."
assert source.count(focus) == 4, \
    "Every campaign editor text input must connect to the dismissal focus state."
assert "ToolbarItemGroup(placement: .keyboard)" in source, \
    "The editor must provide a keyboard accessory for keyboards without Return."
assert 'Button("Done") { editorKeyboardFocused = false }' in source, \
    "The keyboard accessory must dismiss the active editor field."
assert 'accessibilityIdentifier("brand-campaign-editor-keyboard-done")' in source, \
    "Keep a stable selector for keyboard-dismissal UI coverage."
section_change = source[source.index(".onChange(of: activeSection)"):]
section_change = section_change[:section_change.index("\n                    }")]
assert "editorKeyboardFocused = false" in section_change, \
    "Changing editor sections must dismiss focus so the keyboard cannot cover the next step."
print("Brand campaign editor keyboard dismissal checks passed.")
PY
