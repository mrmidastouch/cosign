#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
source="$repo_root/ios/Cosign/Sources/BrandContractsView.swift"

xcrun swiftc -frontend -parse "$source"
python3 - "$source" <<'PY'
from pathlib import Path
import sys

source = Path(sys.argv[1]).read_text()
assert source.count("private var surface: AnyShapeStyle") == 2, \
    "The draft editor and reusable-terms editor should share the same surface rule."
assert source.count("AnyShapeStyle(CosignTheme.contentGlassWash)") == 2, \
    "Light-mode contract editor fields should use the shared lilac glass wash."
assert source.count("AnyShapeStyle(CosignTheme.darkSurface)") == 2, \
    "Keep the existing dark-mode field fill unchanged."
assert source.count(".background(surface, in: RoundedRectangle(cornerRadius: 11))") == 7, \
    "Payment schedule, installment editor, extra notes, and saved-template inputs should use the shared surface."
picker_start = source.index("private func deliverableCyclePicker(for installment:")
picker_end = source.index("private func toggleDeliverable(", picker_start)
picker = source[picker_start:picker_end]
assert ".lineLimit(" not in picker, \
    "Selected deliverable titles must remain readable at every text size."
assert ".fixedSize(horizontal: false, vertical: true)" in picker, \
    "The selected deliverable picker label should grow vertically when its titles wrap."
assert "selectedTitles.joined(separator: \", \")" in picker, \
    "The picker must continue to show all selected deliverable titles."
assert '.accessibilityValue(selectedTitles.isEmpty ? "No work assigned" : selectedTitles.joined(separator: ", "))' in picker, \
    "The assignment control must expose the selected deliverables to VoiceOver."
assert "toggleDeliverable(item.deliverable_id, in: installment.sequence - 1)" in picker, \
    "The accessibility layout must preserve the existing deliverable-selection action."
assert "BrandContractInstallmentPlanRules.datePickerMinimum(" in source and \
       "savedFirstDueDate: savedPaymentInstallments.first.flatMap" in source, \
    "A saved past due date must remain available when reopening the draft."
editor_start = source.index("private struct BrandContractDraftEditor: View {")
editor = source[editor_start:source.index("private extension BrandContractCard {", editor_start)]

def section(start: str, end: str) -> str:
    first = editor.index(start)
    return editor[first:editor.index(end, first)]

write_context = section("private var draftWriteContextIsCurrent:", "private var canEditDraftTerms:")
for gate in ("card.isEditableDraft", "paymentPlanLoaded", "!lifecycleLoading", "!locked", "!saving", "!sending",
             "!draftSaveRecoveryBlocked", "lifecycleActorUserID == expectedActorID",
             "brandContractsActiveOwnerID() == expectedActorID", "status.contract_state == .draftGenerated"):
    assert gate in write_context, f"Draft inputs require the current confirmed editor context: {gate}."
assert "status.can_send" not in write_context and "legal_approval_required" not in write_context, \
    "An authorized Brand must be able to prepare private draft terms before signing approval."
edit_gate = section("private var canEditDraftTerms:", "private var canSaveDraftTerms:")
for gate in ("draftWriteContextIsCurrent", "pendingAttempt == nil", "!campaignSnapshotMismatch",
             "lifecycleStatus?.contract_version == baseVersion"):
    assert gate in edit_gate, f"Fresh term edits require: {gate}."
save_gate = section("private var canSaveDraftTerms:", "private var paymentReadiness:")
assert "draftWriteContextIsCurrent && (pendingAttempt != nil || canEditDraftTerms)" in save_gate
assert "schedule != nil" in save_gate and "additionalTerms.unicodeScalars.count <= 5000" in save_gate
assert "draftPlanCanBeSaved" in save_gate
assert "pendingAttempt != nil || (paymentPlanIsValid && installmentDateCanBeSaved)" in editor, \
    "A new plan must pass date and assignment validation. An ambiguous save keeps its originally stored request."
save_button = section("private var saveDraftButton:", "private var sendContractButton:")
assert ".disabled(!canSaveDraftTerms)" in save_button and "Task { await save() }" in save_button
save = editor[editor.index("private func save() async {"):]
assert save.index("guard let schedule, canSaveDraftTerms else { return }") < save.index("BrandContractDraftAttempt("), \
    "The actual save must reevaluate the shared fence before creating or dispatching an attempt."

schedule = section('Picker("Payment schedule",', "if let schedule, schedule != .onCompletion {")
notes = section("TextEditor(text:", 'Text("\\(additionalTerms.unicodeScalars.count)/5000 characters")')
count_picker = section("Stepper(value: installmentCountBinding", 'DatePicker(\n                "First payment date",')
date_picker = section('DatePicker(\n                "First payment date",', "ForEach(paymentInstallments) { installment in")
assert "selection: draftInputBinding($schedule)" in schedule
assert "TextEditor(text: draftInputBinding($additionalTerms))" in notes
assert "selection: draftInputBinding($firstInstallmentDate)" in date_picker
for control in (schedule, notes, count_picker, date_picker):
    assert ".disabled(!canEditDraftTerms)" in control, "Keep each term control visibly disabled outside the confirmed draft context."
shared_binding = section("private func draftInputBinding<Value>", "private var installmentCountBinding:")
count_binding = section("private var installmentCountBinding:", "private var installmentPlanValidationMessage:")
amount_binding = section("private func installmentAmountBinding(", "private var allocatedInstallmentTotal:")
toggle_deliverable = section("private func toggleDeliverable(", "private func installmentAmountBinding(")
for setter, first_write in (
    (shared_binding, "input.wrappedValue = value"),
    (count_binding, "installmentCount = newCount"),
    (amount_binding, "installmentAmountInputs[index] = newValue"),
    (toggle_deliverable, "installmentDeliverableSelections.append"),
):
    assert setter.index("guard canEditDraftTerms") < setter.index(first_write), \
        "A delayed SwiftUI setter or menu event must check the current editor before mutating draft terms."
assert ".disabled(!canEditDraftTerms)" in picker and ".disabled(dealDeliverables.isEmpty || !canEditDraftTerms)" in picker
installment_start = source.index("                ForEach(paymentInstallments) { installment in")
installment_end = source.index("                    deliverableCyclePicker(for: installment)", installment_start)
installment_rows = source[installment_start:installment_end]
accessibility_start = installment_rows.index("if dynamicTypeSize.isAccessibilitySize {")
standard_start = installment_rows.index("} else {", accessibility_start)
accessibility_row = installment_rows[accessibility_start:standard_start]
standard_row = installment_rows[standard_start:]
assert "VStack(alignment: .leading, spacing: 8)" in accessibility_row and \
       "installmentHeading(installment)" in accessibility_row and \
       "installmentAmountInput(installment)" in accessibility_row and \
       ".frame(maxWidth: .infinity)" in accessibility_row and \
       ".frame(width: 104)" not in accessibility_row, \
    "At accessibility sizes, installment amount entry should use a stacked, flexible-width layout."
assert "HStack(spacing: 12)" in standard_row and \
       "installmentAmountInput(installment)" in standard_row and \
       ".frame(width: 104)" in standard_row, \
    "Keep the compact fixed-width amount field for standard-size installment rows."
amount_input = section("private func installmentAmountInput(", "private func draftInputBinding<Value>")
assert '.frame(minHeight: 44)' in amount_input and \
       '.accessibilityLabel("Amount for payment \\(installment.sequence)")' in amount_input, \
    "Both installment layouts should retain the 44-point amount input and its payment-specific accessible name."
assert ".disabled(!canEditDraftTerms)" in amount_input
print("Brand contract editor context, field setters, Save gate, and accessibility checks passed.")
PY
