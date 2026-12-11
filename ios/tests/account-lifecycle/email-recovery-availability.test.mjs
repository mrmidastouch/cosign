import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import test from "node:test";

const root = new URL("../../../", import.meta.url);
const source = async (path) => readFile(new URL(path, root), "utf8");

test("account settings explain the recovery status and offer a support action", async () => {
  const [backend, account] = await Promise.all([
    source("ios/Cosign/Sources/CosignBackend.swift"),
    source("ios/Cosign/Sources/AccountLifecycleView.swift"),
  ]);

  assert.match(
    backend,
    /static let recoveryUnavailableMessage\s*=\s*"Password reset is unavailable right now\. Contact support if you need help signing in\."/
  );
  assert.match(account, /NativeEmailAuthConfiguration\.recoveryUnavailableMessage/);
  assert.match(
    account,
    /if !NativeEmailAuthConfiguration\.recoveryEnabled\s*\{[\s\S]*?Button\s*\{\s*showingSupport = true\s*\}[\s\S]*?Text\("Contact support"\)[\s\S]*?settings-password-reset-support/
  );
  assert.match(account, /\.sheet\(isPresented: \$showingSupport\)[\s\S]*?SupportTicketsView\(appearance: appearance\)/);
  assert.doesNotMatch(account, /mailto:|supportEmailURL/);
  assert.doesNotMatch(backend, /reset email and link still need to be configured/i);
});

test("email recovery remains disabled until its feature flag and app callback are available", async () => {
  const [backend, auth] = await Promise.all([
    source("ios/Cosign/Sources/CosignBackend.swift"),
    source("ios/Cosign/Sources/EmailAuthPreviewView.swift"),
  ]);

  assert.match(
    backend,
    /static var recoveryEnabled: Bool\s*\{[\s\S]*?featureEnabled\([\s\S]*?previewKey: "COSIGN_ENABLE_EMAIL_RECOVERY_PREVIEW"[\s\S]*?\)\s*&& recoveryRedirectURL != nil/
  );
  assert.match(backend, /callbackURL\(path: "\/recovery"\)/);
  assert.match(auth, /showAuthError\(NativeEmailAuthConfiguration\.recoveryUnavailableMessage\)/);
  assert.match(auth, /EmailAuthService\.requestPasswordRecovery\(email: address, redirectTo: redirectTo\)/);
});

test("generic email-auth errors sit beside the action and relevant signup errors stay by their field", async () => {
  const auth = await source("ios/Cosign/Sources/EmailAuthPreviewView.swift");
  const emailForm = auth.slice(
    auth.indexOf("private var emailForm: some View {"),
    auth.indexOf("private var recoveryRequestForm: some View {")
  );
  const recoveryForm = auth.slice(
    auth.indexOf("private var recoveryRequestForm: some View {"),
    auth.indexOf("private var signupForm: some View {")
  );
  const signupForm = auth.slice(
    auth.indexOf("private var signupForm: some View {"),
    auth.indexOf("private func socialButtonTitle(")
  );

  assert.ok(
    emailForm.indexOf('authPill(busy ? "Signing in…"') < emailForm.indexOf("if errorField == nil, let errorMessage"),
    "A form-level sign-in error should follow the sign-in action; field errors stay beside their fields."
  );
  assert.ok(
    recoveryForm.indexOf('authPill(busy ? "Sending…" : "Send reset link"')
      < recoveryForm.indexOf("if errorField == nil, let errorMessage"),
    "A reset-request error should follow the action that produced it."
  );
  assert.ok(
    recoveryForm.indexOf('authPill(busy ? "Sending…" : "Resend reset link"')
      < recoveryForm.lastIndexOf("if errorField == nil, let errorMessage"),
    "A reset-resend error should follow the resend action."
  );
  assert.ok(
    signupForm.indexOf('authPill(busy ? "Creating account…"')
      < signupForm.indexOf("if errorField == nil, let errorMessage"),
    "A form-level signup error should follow the create-account action."
  );
  assert.ok(
    signupForm.indexOf('authPill(busy ? "Sending…" : "Resend confirmation email"')
      < signupForm.lastIndexOf("if errorField == nil, let errorMessage"),
    "A confirmation-resend error should follow its action."
  );
  assert.match(auth, /private func accountCreationErrorField\(_ error: Error\)[\s\S]*?case \.weakPassword:[\s\S]*?return \.password[\s\S]*?case \.emailExists, \.userAlreadyExists:[\s\S]*?return \.email/);
  assert.match(auth, /return canCreateAccount \? nil : "Existing accounts can sign in\."/);
  assert.match(auth, /return "Create an account to get started\."/);
  assert.doesNotMatch(auth, /No sign-in option is available\. Create an account to get started\./);
});

test("signup only offers a confirmation resend after Supabase reports an existing account", async () => {
  const auth = await source("ios/Cosign/Sources/EmailAuthPreviewView.swift");
  const signupForm = auth.slice(
    auth.indexOf("private var signupForm: some View {"),
    auth.indexOf("private func returnToSignIn(")
  );
  const resendCondition = signupForm.indexOf("if resendExistingConfirmationAvailable {");

  assert.ok(resendCondition > signupForm.indexOf('authPill(busy ? "Creating account…"'));
  assert.match(auth, /resendExistingConfirmationAvailable = isExistingAccountCreationError\(error\)/);
  assert.match(
    auth,
    /private func isExistingAccountCreationError\(_ error: Error\)[\s\S]*?case \.emailExists, \.userAlreadyExists:[\s\S]*?return true/
  );
  assert.doesNotMatch(signupForm, /Button\("Resend confirmation"\)/);
});

test("an unconfirmed email sign-in can resend confirmation from the sign-in form", async () => {
  const [auth, authErrors] = await Promise.all([
    source("ios/Cosign/Sources/EmailAuthPreviewView.swift"),
    source("ios/Cosign/Sources/NativeSocialAuthService.swift"),
  ]);
  const emailForm = auth.slice(
    auth.indexOf("private var emailForm: some View {"),
    auth.indexOf("private var recoveryRequestForm: some View {")
  );

  assert.match(authErrors, /case \.emailNotConfirmed:[\s\S]*?return "Confirm your email before signing in\./);
  assert.match(auth, /resendExistingConfirmationAvailable = isEmailNotConfirmed\(error\)/);
  assert.match(auth, /private func isEmailNotConfirmed\(_ error: Error\)[\s\S]*?case \.emailNotConfirmed/);
  assert.match(
    emailForm,
    /if resendExistingConfirmationAvailable \{[\s\S]*?authPill\(busy \? "Sending…" : "Resend confirmation email"[\s\S]*?resendSignInConfirmation\(\)[\s\S]*?authConfirmationResendNotice/
  );
  assert.match(
    auth,
    /private func resendSignInConfirmation\(\) async[\s\S]*?NativeEmailAuthConfiguration\.signupEnabled[\s\S]*?EmailAuthService\.resendSignupConfirmation\(email: address, redirectTo: redirectTo\)[\s\S]*?If confirmation is still needed/
  );
});
