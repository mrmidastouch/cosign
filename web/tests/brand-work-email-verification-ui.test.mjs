import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import { emailAuthSignInHref } from "../src/lib/supabase/email-auth-routing.mjs";

const component = readFileSync(new URL("../src/components/onboarding/brand-work-email-verification.tsx", import.meta.url), "utf8");
const css = readFileSync(new URL("../src/components/onboarding/brand-work-email-verification-page.module.css", import.meta.url), "utf8");

test("verification configuration failure explains the gate and returns to saved setup", () => {
  assert.match(component, /errorCode === "provider_not_configured" \? "Verification unavailable"/);
  assert.match(component, /Work-email verification is not enabled in this environment\. Your Brand draft is saved\./);
  assert.match(component, /Verification must be enabled before you can finish setup\./);
  assert.match(component, /errorCode !== "auth_required"[\s\S]*?href="\/onboarding">Return to Brand setup/);
  assert.match(component, /setCanRetry\(code === "rate_limited" \|\| code === "verification_unavailable"\)/);
  assert.doesNotMatch(component, /viewState === "failed" && canRetry[\s\S]{0,180}provider_not_configured/);
});

test("sign-in recovery returns to this verification route with the pending token preserved", () => {
  assert.equal(emailAuthSignInHref("/onboarding/brand/verify-email", "/onboarding"),
    "/auth?mode=signin&next=%2Fonboarding%2Fbrand%2Fverify-email");
  assert.match(component, /emailAuthSignInHref\(verificationRoute, "\/onboarding"\)/);
  assert.match(component, /errorCode === "auth_required" &&[\s\S]*?Sign in and return to verification/);
  assert.match(component, /sessionStorage\.setItem\(storageKey, candidate\)/);
  assert.match(component, /await consumeBrandWorkEmailVerification\(client, pendingToken\);[\s\S]*?setViewState\("verified"\)/);
});

test("verification status and actions remain accessible on narrow screens", () => {
  assert.match(component, /aria-busy=\{viewState === "loading" \|\| viewState === "checking"\}/);
  assert.match(component, /id="brand-email-verification-status" role="status"/);
  assert.match(component, /Retry verification/);
  assert.match(component, /aria-labelledby="brand-email-verification-title"/);
  assert.match(css, /\.primary:focus-visible,[\s\S]*?outline: 3px solid/);
  assert.match(css, /@media \(max-width: 560px\)[\s\S]*?\.primary,[\s\S]*?\.secondary \{ width: 100%; \}/);
  assert.match(css, /overflow-wrap: anywhere/);
  assert.doesNotMatch(component, /demo|preview/i);
});
