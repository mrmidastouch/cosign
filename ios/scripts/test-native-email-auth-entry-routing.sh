#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
auth_view="$repo_root/ios/Cosign/Sources/EmailAuthPreviewView.swift"
app_source="$repo_root/ios/Cosign/Sources/CosignApp.swift"
auth_test="$repo_root/ios/Cosign/Tests/NativeEmailAuthEntryPolicyTests.swift"
role_view="$repo_root/ios/Cosign/Sources/OnboardingRoleChoiceView.swift"
temporary_directory=$(mktemp -d)
policy_source="$temporary_directory/NativeEmailAuthEntryPolicy.swift"
policy_binary="$temporary_directory/native-email-auth-entry-policy-tests"
trap 'rm -rf "$temporary_directory"' EXIT INT TERM

python3 - "$auth_view" "$policy_source" <<'PY'
from pathlib import Path
import sys

source = Path(sys.argv[1]).read_text()
start = source.index("enum NativeEmailAuthSignupReturnDestination: Equatable {")
end = source.index("\nstruct EmailAuthPreviewView", start)
Path(sys.argv[2]).write_text("import Foundation\n\n" + source[start:end] + "\n")
PY

swiftc -parse-as-library "$policy_source" "$auth_test" -o "$policy_binary"
"$policy_binary"
swiftc -parse "$auth_view" "$role_view"

python3 - "$auth_view" "$role_view" "$app_source" <<'PY'
from pathlib import Path
import sys

auth, role, app = (Path(path).read_text() for path in sys.argv[1:])

def between(source: str, start: str, end: str) -> str:
    return source[source.index(start):source.index(end, source.index(start))]

assert 'else if showingSignupForm || shouldShowSignupFormDirectly {' in auth, \
    "The signed-out auth panel must render signup-only configurations directly."
assert 'showingSignupForm || shouldShowSignupFormDirectly' in auth and \
       '"signupScreenTitle"' in auth, \
    "Direct signup must expose a correctly identified signup heading to assistive technology."
assert 'if let signupReturnDestination, !signupConfirmationSent {' in auth, \
    "The signup form may show Sign in instead only when a sign-in route is configured."
assert 'if let signupReturnDestination {' in auth and \
       'returnToSignIn(signupReturnDestination)' in auth, \
    "Signup confirmation may return only to a real email form or provider chooser."
sign_in_error = between(auth, "private func emailSignInError(_ error: Error)", "private func authPill(")
assert "NativeAuthErrorMessages.emailSignIn(error)" in sign_in_error and \
       "NativeEmailSignInErrorCopyPolicy.message(" in sign_in_error and \
       "googleSignInAvailable: canSignInWithGoogle" in sign_in_error and \
       "appleSignInAvailable: canSignInWithApple" in sign_in_error, \
    "The email form must add provider-chooser guidance from app availability, without looking up account identity."
assert "If you usually sign in with Google or Apple, go back to sign-in choices and choose that provider." in auth, \
    "Credential mismatch copy must direct existing social-auth users to the provider chooser."
email_form_route = between(auth, "private var shouldShowEmailFormDirectly", "private var accountAvailabilityMessage")
assert "!canSignInWithApple" in email_form_route and "!canSignInWithGoogle" in email_form_route, \
    "When a provider chooser is available, returning from email sign-in must reveal it instead of reopening the email form."
assert "if showingEmailForm || showingRecoveryRequest || showingSignupForm {" in auth and \
       "showingEmailForm = false" in auth, \
    "The email screen's Back control must return to the configured sign-in method chooser."
assert 'showingEmailForm = destination == .emailForm' in auth and \
       'focusedField = destination == .emailForm ? .email : nil' in auth, \
    "Returning to sign-in must select only the route enabled by the destination."
assert 'if signupConfirmationSent { return "Check your email" }' in auth, \
    "The signup confirmation state must retain its own accessible page title."
assert 'Button("Continue email confirmation", action: resumeSignupConfirmation)' in auth
resume = between(auth, "private func resumeSignupConfirmation()", "private func rememberSignupConfirmation()")
assert 'guard canResumeSignupConfirmation, !busy' in resume and 'signupConfirmationResumeStep = .waitingForLink' in resume
assert 'email = ""' in resume and 'password = ""' in resume and 'EmailAuthService' not in resume, \
    "Resuming an unverified signup must open local UI without sending mail or restoring account credentials."
remember = between(auth, "private func rememberSignupConfirmation()", "private func returnToSignIn(")
assert 'client.auth.currentSession == nil' in remember and 'pendingSignupConfirmationScope = scope' in remember
assert '@AppStorage(NativeEmailSignupConfirmationPolicy.defaultsKey)' in auth and \
       '@AppStorage(NativeEmailSignupConfirmationPolicy.defaultsKey)' in app and \
       'if signedIn { pendingSignupConfirmationScope = "" }' in app
signup = between(auth, "private func signUp() async", "private func isExistingAccountCreationError(")
assert signup.index("case .confirmationRequired:") < signup.index("rememberSignupConfirmation()") < \
       signup.index("case .authenticated"), "Remember the pending step only after the server asks for confirmation."
resend = between(auth, "private func resendSignupConfirmation() async", "private func signInWithSocialProvider(")
assert 'signupConfirmationResumeStep != .waitingForLink' in resend
assert resend.index("normalizedEmail(email)") < resend.index("EmailAuthService.resendSignupConfirmation(")
recovery = between(auth, "private var recoveryRequestForm: some View", "private var signupForm: some View")
assert 'authPill("Return to sign in")' in recovery and \
       'showingRecoveryRequest = false' in recovery and 'recoveryEmailSent = false' in recovery, \
    "Password recovery must have a return path to the existing sign-in form."
assert 'if NativeEmailAuthConfiguration.recoveryEnabled {' in auth and \
       'Button("Forgot password?")' in auth, \
    "Password recovery entry must remain hidden unless its callback flow is configured."
assert '.accessibilityLabel(title)' in role and \
       '.accessibilityValue(selected ? "Selected" : "Not selected")' in role and \
       '.accessibilityHint("\\(detail) Double tap to select.")' in role, \
    "Creator/Brand choice must announce its label, selected state, and selection hint."
assert '.disabled(selectedRole == nil)' in role and \
       'if let selectedRole { onContinue(selectedRole) }' in role, \
    "The role continuation must remain gated until a role is chosen."
assert "onCreate" not in role, \
    "Choosing Creator or Brand routes to setup and must not create an identity by itself."
PY

printf '%s\n' "Native signed-out auth and role routing checks passed."
