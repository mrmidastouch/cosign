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

editor_body = editor[editor.index("var body: some View {"):editor.index('.navigationTitle("Contract draft")')]
scroll_content, inset = editor_body.split(".safeAreaInset(edge: .bottom, spacing: 0)", 1)
assert "if dynamicTypeSize.isAccessibilitySize {\n                        draftActions" in scroll_content, \
    "At accessibility sizes the controls must scroll below the editor and signature fields."
assert "if !dynamicTypeSize.isAccessibilitySize {\n                    draftActionDock" in inset, \
    "The fixed action dock must leave the accessibility-size editing viewport clear."

assert "@Environment(\\.scenePhase) private var scenePhase" in editor
assert "guard phase == .active, !saving, !sending else { return }" in editor
assert "Task { await refreshLifecycleStatus() }" in editor, \
    "Resume must refresh agreement state before allowing a consequential action."

refresh_start = editor.index("private func refreshLifecycleStatus() async {")
refresh_open = editor.index("{", refresh_start)
depth = 0
for index in range(refresh_open, len(editor)):
    if editor[index] == "{":
        depth += 1
    elif editor[index] == "}":
        depth -= 1
        if depth == 0:
            refresh = editor[refresh_start:index + 1]
            break
else:
    raise AssertionError("Unclosed refreshLifecycleStatus function")

assert "if latest.contract_version != baseVersion" in refresh
assert "let refreshedCard = await onReload(card.deal_id)" in refresh
assert "refreshedCard.deal_id == card.deal_id" in refresh and \
       "refreshedCard.contract_version == latest.contract_version" in refresh, \
    "Only reconcile a list result for this exact deal and server-confirmed version."
assert "if pendingAttempt == nil {" in refresh, \
    "An ambiguous save must retain its original version and idempotency key for retry."
assert "if hasLocalEdits" in refresh and "Your edits are preserved" in refresh, \
    "A refresh must preserve unsaved terms and explain that the Brand can review them."
assert "schedule = savedSchedule" in refresh and "additionalTerms = savedAdditionalTerms" in refresh, \
    "A clean draft must adopt the latest server-saved terms."
apply_inputs = editor[editor.index("private func applyDraftInputs("):
                      editor.index("private func restoreDraftSave(")]
assert "applyDraftInputs(schedule: loadedSchedule, installments: loadedInstallments, notes: loadedAdditionalTerms)" in refresh and \
       "installmentDeliverableSelections = installments.map(\\.deliverable_ids)" in apply_inputs, \
    "A clean draft refresh must restore the server-saved installment-to-deliverable assignments."
assert "savedPaymentInstallments = loadedInstallments" in refresh, \
    "The refreshed installment assignments must become the baseline so they are not treated as new local edits."
assert "locked = true" in refresh and "no longer an editable draft" in refresh, \
    "A newly non-editable contract must not leave the old editor actionable."
header = editor[editor.index("private var draftHeader:"):editor.index("private var campaignKindBadge:")]
assert '"READ-ONLY · LAST LOADED VERSION \\(baseVersion)"' in header and \
       '"This view is read-only. Close and reopen to check the latest agreement status."' in header, \
    "A stale locked editor must not claim its old agreement is private or current."

save_start = editor.index("private func save() async {")
save_open = editor.index("{", save_start)
depth = 0
for index in range(save_open, len(editor)):
    if editor[index] == "{":
        depth += 1
    elif editor[index] == "}":
        depth -= 1
        if depth == 0:
            save = editor[save_start:index + 1]
            break
else:
    raise AssertionError("Unclosed save function")

conflict_start = save.index("if mapped == .conflict {")
conflict_end = save.index("await refreshLifecycleStatus()", conflict_start)
conflict = save[conflict_start:conflict_end]
assert "if latest.isEditableDraft {" in conflict, \
    "A conflict recovery must distinguish a still-editable draft from one that moved forward."
assert "locked = true" in conflict and \
       "can’t be saved" in conflict, \
    "If another session sent or signed the agreement, keep the current editor read-only and explain why."
assert "Your entries stay here; save again to apply them to it." in conflict, \
    "A still-editable conflict should preserve the Brand's work for deliberate re-save."

print("Brand contract editor resumes with fresh status and safely reconciles stale drafts.")
PY
