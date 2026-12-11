#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
source="$repo_root/ios/Cosign/Sources/BrandContractsView.swift"

xcrun swiftc -frontend -parse "$source"
python3 - "$source" <<'PY'
from pathlib import Path
import sys

source = Path(sys.argv[1]).read_text()
editor = source[source.index("private struct BrandContractDraftEditor: View {"):
                source.index("private extension BrandContractCard {")]

assert "@State private var confirmDiscardChanges = false" in editor
assert "private var hasLocalDraftEdits: Bool" in editor
local_edits = editor[editor.index("private var hasLocalDraftEdits: Bool"):
                     editor.index("private var hasUnsavedDraftTerms:")]
assert "pendingAttempt" not in local_edits, \
    "A stored retry must be distinct from unsubmitted local edits."
assert "private var hasUnsavedDraftTerms: Bool { pendingAttempt != nil || hasLocalDraftEdits }" in editor

done_action = editor[editor.index('Button("Done") {'):
                     editor.index(".task(id: card.deal_id)")]
assert "else if hasLocalDraftEdits {\n                            confirmDiscardChanges = true" in done_action, \
    "Done must ask before discarding locally edited terms."
assert "else {\n                            dismiss()" in done_action, \
    "A clean draft should still close directly."
assert "if pendingAttempt != nil {\n                            dismiss()" in done_action and \
    ".disabled(saving || sending)" in done_action, \
    "The Brand can close a stored retry once the in-flight save ends."
assert ".interactiveDismissDisabled((hasLocalDraftEdits && pendingAttempt == nil) || saving || sending)" in done_action, \
    "A swipe must preserve a stored retry and protect unsubmitted edits and in-flight saves."
assert '"Discard unsaved changes?"' in done_action
assert 'Button("Discard changes", role: .destructive) { dismiss() }' in done_action
assert 'Button("Keep editing", role: .cancel) {}' in done_action
assert 'Text("Your draft changes haven’t been saved.")' in done_action

print("Brand contract unsaved-draft dismissal checks passed.")
PY
