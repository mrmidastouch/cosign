#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
intent="$repo_root/ios/Cosign/Sources/BrandIntentStepView.swift"
business="$repo_root/ios/Cosign/Sources/BrandBusinessStepView.swift"
review="$repo_root/ios/Cosign/Sources/BrandReviewStepView.swift"
onboarding="$repo_root/ios/Cosign/Sources/OnboardingStartView.swift"

swiftc -frontend -parse "$intent" "$business" "$review" "$onboarding"
python3 - "$intent" "$business" "$review" "$onboarding" <<'PY'
from pathlib import Path
import sys

intent = Path(sys.argv[1]).read_text()
business = Path(sys.argv[2]).read_text()
review = Path(sys.argv[3]).read_text()
onboarding = Path(sys.argv[4]).read_text()

assert "brandSetupSurface" not in intent and "brandSetupSurface" not in business, \
    "Keep the form sections open instead of wrapping their already surfaced controls in another card."
assert ".scrollDismissesKeyboard(.interactively)" in intent and \
       ".scrollDismissesKeyboard(.interactively)" in business, \
    "Both steps should allow the keyboard to move out of the way while scrolling."
assert 'ToolbarItemGroup(placement: .keyboard)' not in intent and \
       'if goalFocused {' in intent and \
       'Button("Done") { goalFocused = false }' in intent and \
       'accessibilityIdentifier("brand-intent-keyboard-done")' in intent, \
    "The campaign goal editor needs a keyboard dismissal control in the dock, not over it."
assert ".focused($goalFocused)" in intent and \
       '.accessibilityFocused($focusedIssue, equals: "campaign_types")' in intent, \
    "The goal input and its campaign-type validation need accessible focus behavior."
goal_editor = intent.split("TextEditor(text: $goal)", 1)[1].split(
    ".background(dark ? CosignTheme.darkCanvas", 1
)[0]
assert "@Environment(\\.dynamicTypeSize) private var dynamicTypeSize" in intent and \
       ".frame(minHeight: dynamicTypeSize.isAccessibilitySize ? 168 : 96)" in goal_editor, \
    "The optional campaign goal editor needs a larger visible area at accessibility sizes while keeping the compact standard height."
assert '.accessibilityValue(selected ? "Selected" : "Not selected")' in intent and \
       '.accessibilityAddTraits(selected ? .isSelected : [])' in intent and \
       '"\\(campaignTypes.count) selected"' not in intent, \
    "Campaign type choices should announce selection without repeating a selected-count label."
assert "LazyVGrid" not in intent and "campaignChoiceRow(choice, selected: selected)" in intent, \
    "Campaign types should use the open, divided selection list instead of a stack of cards."
assert '.frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)' in intent and \
       '.accessibilityAddTraits(selected ? .isSelected : [])' in intent, \
    "Campaign type rows should remain easy to activate and expose selection state."
assert 'ToolbarItemGroup(placement: .keyboard)' not in business and \
       'if focusedField != nil {' in business and \
       'Button("Done") { focusedField = nil }' in business and \
       'accessibilityIdentifier("brand-business-keyboard-done")' in business, \
    "The business form needs a keyboard dismissal control in the dock, including for number pad."
for field in ("workEmail", "website", "exactYears", "industry", "about"):
    assert f".focused($focusedField, equals: .{field})" in business, \
        f"Connect the {field} input to keyboard focus navigation."
about_editor = business.split("TextEditor(text: $about)", 1)[1].split(
    ".brandField(dark: dark)", 1
)[0]
assert "@Environment(\\.dynamicTypeSize) private var dynamicTypeSize" in business and \
       ".frame(minHeight: dynamicTypeSize.isAccessibilitySize ? 168 : 96)" in about_editor, \
    "The optional Brand description needs more visible space at accessibility sizes while keeping the standard height."
assert ".submitLabel(.next)" in business and ".onSubmit { focusedField = .website }" in business, \
    "Return from email should move to the website field."
assert "focusedField = focusableField(for: field)" in business and \
       ".accessibilityFocused($focusedIssue, equals: field)" in business, \
    "Validation should move focus to the invalid input and expose its error to VoiceOver."
assert "let saved = try await autosave.flush()" in intent and \
       "let saved = try await autosave.flush()" in business, \
    "Both steps must confirm persisted drafts before advancing."
assert 'guard saved.current_screen == "BR-ONB-003"' in intent and \
       'guard saved.current_screen == "BR-ONB-002"' in business, \
    "Keep the server-confirmed screen transition before advancing."
assert "autosave.applyChangesToLatestDraft()" in intent and \
       "autosave.applyChangesToLatestDraft()" in business, \
    "Conflict recovery must remain available in both steps."
assert "try await onUploadLogo(data, plan, ownerID)" in business, \
    "Preserve the authorized logo upload path and its retryable plan."
choice = business.split("private func choice(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {", 1)[1].split(
    "    private func clear(_ field: String)", 1
)[0]
assert "choiceSurface" not in business and "RoundedRectangle(cornerRadius: 14" not in choice, \
    "Business options should not add a grid of rounded plates to the form."
assert '.accessibilityValue(selected ? "Selected" : "Not selected")' in choice and \
       '.accessibilityAddTraits(selected ? .isSelected : [])' in choice, \
    "Open business choices must continue to expose selection state accessibly."
assert '.frame(height: 1).padding(.vertical, 14)' in intent, \
    "The campaign form divider should use the same vertical rhythm as the business form."

assert 'accessibilityIdentifier("brand-onboarding-account-data-entry")' in review and \
       'let onOpenAccountData: () -> Void' in review, \
    "Brand owners need Account & data access while review is blocked on work-email verification."
assert 'onOpenAccountData: { showingAccountLifecycle = true }' in onboarding and \
       'accountLifecycleAvailable: true' in onboarding, \
    "Brand setup review and saved progress must expose the account lifecycle flow before setup completes."
assert 'AccountLifecycleView(' in onboarding and \
       'onSignOutRequested: onSignOutRequested' in onboarding, \
    "The onboarding Account & data sheet must preserve the existing account-bound sign-out action."
assert 'brand-onboarding-account-data-dismiss' in onboarding and \
       'Button("Done") { showingAccountLifecycle = false }' in onboarding, \
    "The Brand onboarding account sheet needs an explicit accessible dismissal action."

for screen in (business, intent, review):
    assert '.frame(maxWidth: 540, alignment: .leading)' in screen, \
        "All Brand onboarding steps should share the same centered content width."
    assert '.padding(.horizontal, CosignTheme.mobileContentInset)' in screen and \
           '.padding(.top, 14)' in screen and '.padding(.bottom, 24)' in screen, \
        "All Brand onboarding steps should share the same outer content spacing."
    assert screen.count('CosignOnboardingStepHeader(') == 1, \
        "Each Brand onboarding step should have exactly one page heading."
identity_section = business.split("private var identityFields: some View {", 1)[1].split(
    "@ViewBuilder\n    private var brandIdentityRow", 1
)[0]
assert "surface.opacity" not in identity_section and "RoundedRectangle(cornerRadius: 18" not in identity_section, \
    "The logo row should not add another card inside the open business form."

print("Brand onboarding form experience checks passed.")
PY
