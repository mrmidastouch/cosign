#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
role_view="$repo_root/ios/Cosign/Sources/OnboardingRoleChoiceView.swift"
identity_view="$repo_root/ios/Cosign/Sources/OnboardingIdentityStepView.swift"
start_view="$repo_root/ios/Cosign/Sources/OnboardingStartView.swift"
brand_business_view="$repo_root/ios/Cosign/Sources/BrandBusinessStepView.swift"
brand_intent_view="$repo_root/ios/Cosign/Sources/BrandIntentStepView.swift"
brand_review_view="$repo_root/ios/Cosign/Sources/BrandReviewStepView.swift"
brand_workspace_view="$repo_root/ios/Cosign/Sources/BrandWorkspaceChoiceView.swift"
theme_view="$repo_root/ios/Cosign/Sources/CosignTheme.swift"
auth_view="$repo_root/ios/Cosign/Sources/EmailAuthPreviewView.swift"

require_text() {
    file="$1"
    text="$2"
    if ! grep -Fq "$text" "$file"; then
        printf 'Expected onboarding content is missing: %s\n' "$text" >&2
        exit 1
    fi
}

reject_text() {
    file="$1"
    text="$2"
    if grep -Fq "$text" "$file"; then
        printf 'Redundant or promotional onboarding copy returned: %s\n' "$text" >&2
        exit 1
    fi
}

# Keep the role screen to one heading, short role summaries, and one action.
require_text "$role_view" 'Text("Choose your role")'
require_text "$role_view" '"Apply to campaigns."'
require_text "$role_view" '"Create campaigns."'
require_text "$role_view" 'Text("Continue")'
require_text "$role_view" 'CosignCenteredWordmark(isDark: dark, width: 118)'
require_text "$role_view" 'CosignOnboardingBackground(isDark: dark)'
require_text "$role_view" '.accessibilityLabel(title)'
require_text "$role_view" '.accessibilityValue(selected ? "Selected" : "Not selected")'
require_text "$role_view" '.accessibilityHint("\(detail) Double tap to select.")'
require_text "$role_view" 'if let selectedRole { onContinue(selectedRole) }'
require_text "$role_view" '.frame(maxWidth: .infinity, minHeight: geometry.size.height, alignment: .top)'
require_text "$role_view" 'private struct CreatorRoleArtwork: View'
require_text "$role_view" 'private struct BrandRoleArtwork: View'
require_text "$role_view" 'roleCards(stacked: contentWidth < 430 || dynamicTypeSize.isAccessibilitySize)'
require_text "$role_view" 'Image(systemName: "checkmark.circle.fill")'
require_text "$role_view" '.frame(width: 76, height: 84)'
require_text "$role_view" '.padding(.top, isCompact ? 10 : 14)'
require_text "$role_view" '.padding(.bottom, isCompact ? 12 : 16)'
require_text "$role_view" '.padding(.bottom, isCompact ? 14 : 18)'
require_text "$role_view" '.frame(maxWidth: .infinity, minHeight: 56)'
require_text "$role_view" '.fill(.ultraThinMaterial)'
reject_text "$role_view" 'Browse campaigns and manage deals.'
reject_text "$role_view" 'Create campaigns and review applicants.'
reject_text "$role_view" '.fill(border.opacity(dark ? 0.44 : 0.68))'
require_text "$theme_view" 'static let wordmarkOpticalCenterOffset: CGFloat = 0.08167'
require_text "$theme_view" '.offset(x: width * CosignTheme.wordmarkOpticalCenterOffset)'

reject_text "$role_view" 'Start with your role'
reject_text "$role_view" 'Pick Creator or Brand to set up a workspace'
reject_text "$role_view" 'One shared workspace'
reject_text "$role_view" 'Creators and brands work together here'
reject_text "$role_view" 'RoleIdentityMark'
reject_text "$role_view" 'selectionIndicator'

# Keep role selection and identity setup on the same content grid, title rhythm,
# and bottom action surface. The identity page has one heading and no repeated
# explanation beneath the public-profile title.
require_text "$identity_view" 'CosignCenteredWordmark(isDark: isDark, width: 118)'
require_text "$identity_view" 'Text("Public profile")'
require_text "$identity_view" '.font(.system(.largeTitle, design: .rounded, weight: .bold))'
require_text "$identity_view" '.tracking(-1.15)'
require_text "$identity_view" '.padding(.bottom, compact ? 12 : 16)'
require_text "$identity_view" '.padding(.bottom, compact ? 14 : 18)'
require_text "$identity_view" 'minHeight: geometry.size.height'
require_text "$identity_view" 'alignment: .top'
require_text "$identity_view" '.frame(maxWidth: 560)'
require_text "$identity_view" 'private func submit() async'
require_text "$identity_view" 'guard !isSaving else { return }'
require_text "$identity_view" 'OnboardingValidation.identity(handle: cleanHandle, displayName: cleanName)'
require_text "$identity_view" '.frame(maxWidth: 560)'
reject_text "$identity_view" 'This name and handle appear on Cosign.'

# Brand onboarding keeps the approved visual system and the working save/verification flow,
# while avoiding repeated instructions and promotional filler.
require_text "$brand_business_view" 'detail: "Add your work email and company details."'
require_text "$brand_business_view" 'CosignOnboardingBackground(isDark: dark)'
require_text "$brand_business_view" 'BrandDraftAutosave('
require_text "$brand_business_view" 'await autosave.flush()'
require_text "$brand_business_view" 'OnboardingValidation.brand(fields, screen: "BR-ONB-001")'
require_text "$brand_business_view" 'fieldLabel("Work email", required: true)'
require_text "$brand_business_view" 'fieldLabel("Website", optional: true)'
require_text "$brand_business_view" 'confirmRegisteredLogoIfSaved'
reject_text "$brand_business_view" 'Your details save to your Brand workspace as you enter them.'
reject_text "$brand_business_view" 'Verification email delivery isn’t connected in this build.'

require_text "$brand_intent_view" 'detail: "Choose formats and add an optional goal."'
require_text "$brand_intent_view" 'intentSectionHeading("Campaign types")'
require_text "$brand_intent_view" 'intentSectionHeading("Campaign goal", detail: "Optional")'
require_text "$brand_intent_view" 'BrandDraftAutosave('
require_text "$brand_intent_view" 'await autosave.flush()'
require_text "$brand_intent_view" 'currentFields(screen: "BR-ONB-003", normalized: true)'
reject_text "$brand_intent_view" 'Select all that apply'

require_text "$brand_review_view" 'detail: "Verify your work email to finish setup."'
require_text "$brand_review_view" 'private var canFinish: Bool { workEmailVerified && !finishing }'
require_text "$brand_review_view" 'if optionalReviewValue(draft.logo_path) == nil {'
reject_text "$brand_review_view" 'reviewRow("Logo", reviewValue(draft.logo_path) == "Missing" ? "Missing" : "Saved")'
require_text "$brand_review_view" 'guard verificationActionsEnabled, hasWorkEmail, !verificationWorking, !finishing else { return }'
require_text "$brand_review_view" 'verificationFeedback = "Verification link sent. Open it on this iPhone to verify your work email."'
reject_text "$brand_review_view" 'Text("Open the link in your email, then refresh status.")'
require_text "$brand_review_view" 'verificationLinkButton'
require_text "$brand_review_view" 'refreshVerificationButton'
require_text "$brand_review_view" 'dynamicTypeSize.isAccessibilitySize || dynamicTypeSize == .xxxLarge'
require_text "$brand_review_view" 'Email verified. Finish setup.'
require_text "$brand_review_view" ': "Finish setup")'
require_text "$brand_review_view" 'Text("Save and leave setup")'
reject_text "$brand_review_view" 'Send a link to your saved work email.'
reject_text "$brand_review_view" 'Open the email link in your browser, then return and refresh status.'

require_text "$brand_workspace_view" 'Text(workspaces.isEmpty ? "No Brand workspaces found" : "Choose a workspace")'
require_text "$brand_workspace_view" 'if workspaces.isEmpty {'
require_text "$brand_workspace_view" 'Go back to start a Brand workspace.'
require_text "$brand_workspace_view" 'if !workspaces.isEmpty {'
require_text "$brand_workspace_view" 'onChoose(workspace.workspaceID)'
reject_text "$brand_workspace_view" 'workspaceMark(workspace)'
reject_text "$brand_workspace_view" 'Continue with the Brand profile you want to manage.'

# Preserve stage routing and the back/continue paths behind the streamlined UI.
require_text "$start_view" 'case .role:'
require_text "$start_view" 'OnboardingRoleChoiceView('
require_text "$start_view" 'onContinue: { role in Task { await chooseRole(role) } }'
require_text "$start_view" 'onBack: { stage = .role }'
require_text "$start_view" 'private func chooseRole(_ role: SignupRole) async'
require_text "$start_view" 'CosignCenteredWordmark(isDark: isDark, width: 118)'
require_text "$start_view" 'if message == nil {'
reject_text "$start_view" 'statusSymbol(for: title)'

# Auth feedback stays next to its field/provider and uses a compact, accessible
# treatment; the onboarding loading state remains passive until it can be retried.
require_text "$auth_view" 'CosignCenteredWordmark(isDark: isDark, width: 118)'
require_text "$auth_view" 'Image(systemName: "exclamationmark.circle.fill")'
require_text "$auth_view" '.accessibilityIdentifier("authErrorMessage")'
require_text "$auth_view" 'if let message = fieldError(for: .email) {'
require_text "$auth_view" 'if errorProvider == .apple, let errorMessage {'
require_text "$start_view" 'statusView(title: "Loading your setup…", message: nil)'
require_text "$start_view" 'title: "Checking your saved setup…"'

swift_compiler=$(xcrun --find swiftc)
"$swift_compiler" -frontend -parse \
    "$role_view" "$identity_view" "$start_view" "$auth_view" "$brand_business_view" "$brand_intent_view" \
    "$brand_review_view" "$brand_workspace_view"
printf '%s\n' 'Auth feedback, onboarding copy, Brand save and verification gates, accessibility, and Swift syntax passed.'
