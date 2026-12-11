#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
accounts="$repo_root/ios/Cosign/Sources/CreatorAccountsStepView.swift"
experience="$repo_root/ios/Cosign/Sources/CreatorExperienceStepView.swift"
niches="$repo_root/ios/Cosign/Sources/CreatorNichesStepView.swift"
work="$repo_root/ios/Cosign/Sources/CreatorWorkStepView.swift"
autosave="$repo_root/ios/Cosign/Sources/CreatorDraftAutosave.swift"
validation="$repo_root/ios/Cosign/Sources/OnboardingValidation.swift"
theme="$repo_root/ios/Cosign/Sources/CosignTheme.swift"

swift_compiler=$(xcrun --find swiftc)
"$swift_compiler" -frontend -parse "$accounts" "$experience" "$niches" "$work" "$autosave" "$validation"

python3 - "$accounts" "$experience" "$niches" "$work" "$autosave" "$validation" "$theme" <<'PY'
from pathlib import Path
import re
import sys

accounts, experience, niches, work, autosave, validation, theme = [Path(path).read_text() for path in sys.argv[1:]]
screens = (accounts, experience, niches, work)

for source in screens:
    assert "CosignOnboardingBackground(isDark: dark)" in source, \
        "Keep the approved onboarding background on each Creator step."
    assert "CreatorDraftAutosave(" in source and "autosave.flush()" in source, \
        "Each step must continue persisting through the existing draft autosave."
    assert "Couldn’t save your changes. Retry before leaving" in source or \
           "Couldn’t save your links. Retry before leaving" in source or \
           "Couldn’t save your changes. Retry before leaving this step." in source or \
           "Couldn’t save your links. Retry before leaving this step." in source or \
           "Couldn’t save your changes. Retry before leaving." in source or \
           "Couldn’t save your links. Retry before leaving." in source, \
        "A failed back-save must remain visible so users can retry."

# Creator drafts use revision-checked writes. If a second session wins the
# revision, re-read that draft, preserve edits from the active form, and make
# the user-visible apply action retry against the latest revision.
assert "case saved, unsaved, saving, error, conflict" in autosave
assert "reload: @escaping (CreatorOnboardingDraft) async throws -> CreatorOnboardingDraft?" in autosave
assert "rebase: @escaping (CreatorOnboardingDraftFields, CreatorOnboardingDraft) -> CreatorOnboardingDraftFields" in autosave
assert "guard status != .conflict else { throw SaveError.changedElsewhere }" in autosave
assert "func applyChangesToLatestDraft() async throws -> CreatorOnboardingDraft" in autosave
assert "if let latest = try? await reload(baseDraft)" in autosave and \
       "latest.profile_id == baseDraft.profile_id" in autosave and \
       "latest.revision > baseDraft.revision" in autosave, \
    "Conflict recovery must reload only a newer revision for the same Creator profile."
assert "fields = rebase(fields, latest)" in autosave and \
       "Self.matches(latest, fields: savingFields)" in autosave, \
    "Recovery must preserve the in-flight form fields and recognize a save already applied by another session."
for source in screens:
    assert "OnboardingDraftService.loadCreator(" in source and \
           "expectedOwnerID: $0.owner_user_id" in source and \
           "rebase: { fields, latest in" in source, \
        "Every Creator setup step must reload the same owner's draft and merge a newer revision."
    assert 'case .conflict: "Draft changed elsewhere"' in source and \
           'Button(autosave.status == .conflict ? "Apply my changes" : "Retry save")' in source and \
           "autosave.applyChangesToLatestDraft()" in source, \
        "A stale Creator revision must offer a clear recovery action rather than retrying the stale revision."
assert "avatarPath: fields.avatarPath" in accounts and "experience: latest.experience" in accounts
assert "experience: fields.experience" in experience and "niches: latest.niches" in experience
assert "niches: fields.niches" in niches and "workExampleURLs: latest.work_example_urls" in niches
assert "workExampleURLs: fields.workExampleURLs" in work and "campaignTypes: latest.campaign_types" in work

# The provider owns this verification signal. Connection labels must not imply
# ownership from a connected state by itself.
assert 'NativeTikTokConnectionPolicy.isVerifiedTimestamp(connection.ownership_verified_at)' in accounts and \
       'isOwnershipVerified(connection) ? "Verified" : "Not verified"' in accounts, \
    "Display ownership as unverified unless the provider timestamp exists."
assert "isOwnershipVerified($0) && [" in accounts, \
    "Only provider states eligible for verified ownership may be labeled verified."
assert 'Text("No social accounts connected.")' in accounts and \
       'Profile publishing requires one connected, verified social account.' in accounts, \
    "Show the real empty state and verified-profile requirement without sample accounts or misleading navigation copy."
assert 'accessibilityLabel(CreatorAccountsStepPresentation.accountAccessibilityLabel(' in accounts, \
    "Expose platform, connection, and provider ownership status in each VoiceOver account summary."
assert 'guard saved.current_screen == "CON-ONB-002"' in accounts and \
       'onSaved(saved, displayedConnections)' in accounts, \
    "Profile setup must advance with server-confirmed draft state and the latest verified social accounts."

# Preserve each step's serialized form and server-confirmed next-step boundary.
for source, active, next_screen in (
    (experience, "CON-ONB-002", "CON-ONB-003"),
    (niches, "CON-ONB-003", "CON-ONB-004"),
    (work, "CON-ONB-004", "CON-ONB-005"),
):
    assert f'currentScreen: "{active}"' in source, \
        f"The {active} step must keep its persisted screen identifier."
    assert f'guard saved.current_screen == "{next_screen}"' in source, \
        f"The step must wait for server confirmation of {next_screen}."
    assert "onSaved(saved)" in source, "Keep the existing step navigation callback."

# Avoid stacked card chrome and repeat instructions while keeping choices clear.
for source in (experience, niches, work):
    assert ".onboardingPanel(" not in source, \
        "Keep these forms in the page hierarchy without an enclosing duplicate card."
    assert "One shared workspace" not in source and "Creators and brands work together here" not in source

assert 'detail: "Select experience, campaign types, and an optional introduction."' in experience
assert 'Text("Campaign types")' in experience and \
       '"\\(campaignTypes.count) selected"' not in experience, \
    "Creator campaign choices should not repeat a selected-count label when each option shows its state."
assert 'Text("Years creating")' in experience and 'Text("Optional")' in experience
bio_heading_title = experience.index('Text("Short introduction")')
bio_section_heading = experience[experience.rfind('Group {', 0, bio_heading_title):experience.index(
    'ZStack(alignment: .topLeading)', bio_heading_title
)]
assert 'if dynamicTypeSize.isAccessibilitySize' in bio_section_heading and \
       'VStack(alignment: .leading, spacing: 2)' in bio_section_heading and \
       'HStack(spacing: 7)' in bio_section_heading, \
    "Stack the optional introduction label only at accessibility sizes."
assert 'accessibilityIdentifier("creator-experience-keyboard-done")' in experience
assert '.accessibilityFocused($focusedIssue, equals: field)' in experience
assert 'OnboardingValidation.creator(fields, screen: "CON-ONB-002")' in experience
assert 'currentFields(screen: "CON-ONB-003", normalized: true)' in experience
bio_editor_start = experience.index('TextEditor(text: $bio)')
bio_editor_end = experience.index('.background(surface, in:', bio_editor_start)
bio_editor = experience[bio_editor_start:bio_editor_end]
assert '.frame(minHeight: dynamicTypeSize.isAccessibilitySize ? 168 : 110)' in bio_editor, \
    "The optional introduction editor should reserve more visible space at accessibility text sizes while keeping the standard layout compact."

assert 'detail: "Select topics and creative traits."' in niches
assert 'instruction: "Choose 1–5"' in niches and 'instruction: "Choose 3–5"' in niches
assert 'LazyVGrid(columns: choiceColumns, spacing: 8)' in niches and 'CreatorOptionFlowLayout' not in niches, \
    "Keep onboarding chips in a predictable two-column grid so longer selected labels cannot wrap mid-word."
assert 'count: dynamicTypeSize.isAccessibilitySize ? 1 : 2' in niches and \
       '.lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)' in niches, \
    "Use one column for accessibility text sizes and keep standard labels on one line."
niche_header = niches.split('private func selectionSection(', 1)[1].split('private func choice(', 1)[0]
assert 'if dynamicTypeSize.isAccessibilitySize' in niche_header and \
       'VStack(alignment: .leading, spacing: 4)' in niche_header and \
       'HStack(alignment: .top, spacing: 10)' in niche_header and \
       niche_header.count('Text("\\(count) selected")') == 2 and \
       niche_header.count('.accessibilityLabel("\\(count) selected")') == 2, \
    "Stack the section title/instruction/count only at accessibility sizes and retain both count labels."
assert '.accessibilityHint(selected ? "Double tap to remove." : "Double tap to select.")' in niches
assert 'Maximum of 5 topics reached.' in niches and 'Maximum of 5 traits reached.' in niches
limit_feedback = niches.split('if let limitMessage {', 1)[1].split('\n            }', 1)[0]
assert 'Text(limitMessage)' in limit_feedback and \
       '.accessibilityAddTraits(.updatesFrequently)' in limit_feedback, \
    "Announce topic and trait selection-limit feedback immediately to VoiceOver."
assert 'pendingScrollField = field' in niches and 'scrollProxy.scrollTo("creator-issue-\\(field)"' in niches
assert 'niches: niches, creativeSignature: signature' in niches

assert 'detail: "Add at least 3 public links to your work."' in work
assert 'Text("Portfolio links")' in work and '"\\(populatedWorkLinkCount) of 3"' in work
assert 'return "Enter a full web address."' in work and \
       "That doesn’t look like a link" not in work, \
    "Keep invalid-link feedback short and next-step focused."
assert re.search(r'TextField\(\s*"Work link",', work) and \
       'prompt: Text("Work link").foregroundStyle(muted)' in work and \
       'Label("Add optional link", systemImage: "plus")' in work and \
       'shape.fill(.ultraThinMaterial)' in work and \
       '.padding(.leading, workFieldContentLeadingInset)' in work and \
       '18 + (dynamicTypeSize.isAccessibilitySize ? 44 : 28) + 12' in work, \
    "Group compact work-link rows in one clear material panel."
assert 'initialVisibleWorkExampleFieldCount(draft.work_example_urls)' in work
assert 'OnboardingValidation.shareableDistinctWorkExampleCount(workURLs)' in work
assert '_workURLs = State(initialValue: (0..<6).map { draft.work_example_urls.indices.contains($0)' in work
assert 'OnboardingValidation.isPlaceholderWorkExampleURL(workURLs[index])' in work and \
       '? "" : workURLs[index]' in work
assert 'var updatedURLs = workURLs.enumerated().map { position, savedValue in' in work
assert 'clearedPlaceholderIndexes.append(position)' in work
assert 'issues.removeValue(forKey: "work_example_urls.\\(clearedIndex)")' in work
assert 'updatedURLs[index] = value' in work
assert 'isPlaceholderWorkExampleURL(value)' in validation
assert 'example.com is a placeholder.' in validation
assert 'accessibilityIdentifier("creator-work-keyboard-done")' in work
assert '.submitLabel(index + 1 < visibleFieldCount ? .next : .done)' in work
assert '.accessibilityIdentifier("creator-work-link-\\(index + 1)")' in work
assert 'if index >= 3 {' in work and 'Text("Optional")' in work, \
    "Keep required links clear without repeating the same label on each row."
assert 'Text(busy ? "Saving…" : "Continue")' in work and \
       'private var canContinue: Bool' in work and \
       'OnboardingValidation.creator(currentFields(screen: "CON-ONB-004"), screen: "CON-ONB-004").isEmpty' in work and \
       '.disabled(busy || !canContinue)' in work and \
       'Add 3 different valid public links to continue.' in work, \
    "The primary action should stay disabled until all required and entered links validate."
assert 'canContinue\n                        ? CosignTheme.primaryActionForeground(isEnabled: true, isDark: dark)' in work and \
       ': (dark ? CosignTheme.darkMuted : CosignTheme.muted)' in work and \
       'guard isEnabled else { return isDark ? darkInk : ink }' in theme and \
       '(dark ? CosignTheme.darkSurface : CosignTheme.softSurface)' in work and \
       'dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder' in work and \
       '.buttonStyle(CreatorWorkContinueButtonStyle())' in work and \
       'private struct CreatorWorkContinueButtonStyle: ButtonStyle' in work and \
       '.opacity(configuration.isPressed && isEnabled ? 0.9 : 1)' in work and \
       '.white.opacity(canContinue ? 1 : 0.76)' not in work, \
    "The disabled action should remain clearly legible and avoid automatic disabled dimming in both appearances."
assert 'focusedExample = index' in work and 'focusedIssue = field' in work
assert 'OnboardingValidation.creator(rawFields, screen: "CON-ONB-004")' in work

print("Creator onboarding draft, verification, focus, validation, and copy checks passed.")
PY
