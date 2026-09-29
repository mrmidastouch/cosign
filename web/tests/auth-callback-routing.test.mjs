import assert from "node:assert/strict";
import test from "node:test";
import { readFileSync } from "node:fs";
import {
  emailAuthCallbackErrorMessage,
  emailAuthCallbackFailurePath,
} from "../src/lib/supabase/email-auth-routing.mjs";

const source = (path) => readFileSync(new URL(path, import.meta.url), "utf8");

test("email callback failures go to fixed, flow-specific account screens", () => {
  assert.equal(emailAuthCallbackFailurePath(null),
    "/auth?mode=signup&error=email_confirmation_link_failed");
  assert.equal(emailAuthCallbackFailurePath("recovery"),
    "/auth?mode=signin&error=password_recovery_link_failed");
  assert.equal(emailAuthCallbackErrorMessage("email_confirmation_link_failed"),
    "We couldn’t verify this link. It may have expired or already been used. Return to sign up to request a new confirmation email.");
  assert.equal(emailAuthCallbackErrorMessage("password_recovery_link_failed"),
    "We couldn’t verify this link. It may have expired or already been used. Request a new reset link to continue.");
  assert.equal(emailAuthCallbackErrorMessage("provider supplied description"), null);
});

test("the callback redirects all expected link failures without exposing provider errors", () => {
  const route = source("../src/app/auth/callback/route.ts");
  const page = source("../src/app/auth/page.tsx");
  const screen = source("../src/components/auth/email-auth-screen.tsx");

  assert.match(route, /function callbackFailureResponse/);
  assert.match(route, /if \(flow === "oauth" && providerReturnedError\)[\s\S]*?return callbackFailureResponse/);
  assert.match(route, /if \(!code \|\| code\.length > 512\)[\s\S]*?return callbackFailureResponse/);
  assert.match(route, /const \{ error \}[\s\S]*?if \(!error\) return response;[\s\S]*?return callbackFailureResponse/);
  assert.match(route, /catch \{[\s\S]*?callbackFailureResponse/);
  assert.match(page, /emailAuthCallbackErrorMessage\(query\.error\)/);
  assert.match(page, /confirmationLinkFailed=\{query\.error === "email_confirmation_link_failed"\}/);
  assert.match(screen, /initialMode === "signup" && initialError/);
  assert.match(screen, /confirmationLinkFailed=\{confirmationLinkFailed\}/);
  assert.match(screen, /mode === "signup" && signupReady && confirmationLinkFailed/);
  assert.match(screen, /services\.resendSignupConfirmation\(address, redirectTo\)/);
  assert.match(screen, /Resend confirmation email/);
  assert.match(screen, /Cosign’s website address and confirmation-email flow/);
  assert.match(screen, /error && <p className="email-auth__error" role="alert">\{error\}<\/p>/);
  assert.doesNotMatch(route, /error_description[^\n]*JSON/);
});
