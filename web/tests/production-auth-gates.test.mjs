import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import {
  authEmailDeliveryReady,
  authFlowAvailable,
  isAuthPreviewEnvironment,
} from "../src/lib/auth-availability.mjs";

const gateSource = readFileSync(new URL("../src/lib/onboarding-preview-gate.ts", import.meta.url), "utf8");
const environmentExample = readFileSync(new URL("../.env.example", import.meta.url), "utf8");
const emailAuthSource = readFileSync(new URL("../src/components/auth/email-auth-screen.tsx", import.meta.url), "utf8");

test("preview auth flags are restricted to development and Staging", () => {
  assert.equal(isAuthPreviewEnvironment("development"), true);
  assert.equal(isAuthPreviewEnvironment("staging"), true);
  assert.equal(isAuthPreviewEnvironment("production"), false);
  assert.equal(authFlowAvailable("production", {
    previewEnabled: true,
    callbackConfigurationReady: true,
  }), false);
  assert.equal(authFlowAvailable("staging", {
    productionEnabled: true,
    callbackConfigurationReady: true,
  }), false);
});

test("production auth requires its own flag and validated callback configuration", () => {
  assert.equal(authFlowAvailable("production", {
    productionEnabled: false,
    callbackConfigurationReady: true,
  }), false);
  assert.equal(authFlowAvailable("production", {
    productionEnabled: true,
    callbackConfigurationReady: false,
  }), false);
  assert.equal(authFlowAvailable("production", {
    productionEnabled: true,
    callbackConfigurationReady: true,
  }), true);
  assert.equal(authFlowAvailable("unknown", {
    previewEnabled: true,
    productionEnabled: true,
    callbackConfigurationReady: true,
  }), false);
});

test("signup and recovery delivery readiness is explicit outside local development", () => {
  assert.equal(authEmailDeliveryReady("development"), true);
  assert.equal(authEmailDeliveryReady("staging"), false);
  assert.equal(authEmailDeliveryReady("production"), false);
  assert.equal(authEmailDeliveryReady("unknown", true), false);
  assert.equal(authEmailDeliveryReady("staging", true), true);
  assert.equal(authEmailDeliveryReady("production", true), true);
});

test("unavailable social providers are omitted from the sign-in screen", () => {
  assert.match(emailAuthSource, /apple: siteOrigin !== null && socialAuthProviders\.apple/);
  assert.match(emailAuthSource, /google: siteOrigin !== null && socialAuthProviders\.google/);
  assert.match(emailAuthSource, /availableSocialProviders\.apple && <button/);
  assert.match(emailAuthSource, /availableSocialProviders\.google && <button/);
  assert.match(emailAuthSource, /\(hasSocialProviders \|\| providerError\) && <div className="email-auth__social-actions">/);
  assert.match(emailAuthSource, /hasSocialProviders && <p className="email-auth__divider"/);
  assert.doesNotMatch(emailAuthSource, /Apple and Google sign-in aren’t available here/);
  assert.doesNotMatch(emailAuthSource, /Apple sign-in isn’t available here|Google sign-in isn’t available here/);
});

test("web auth routes bind each production flow to its dedicated default-off flag", () => {
  assert.match(environmentExample, /^COSIGN_AUTH_EMAIL_DELIVERY_VERIFIED=false$/m,
    "email links must remain closed until hosted delivery has passed acceptance");
  assert.match(gateSource, /productionAuthCallbackReady\("COSIGN_ENABLE_EMAIL_SIGNUP"\)[\s\S]*?authEmailDeliveryConfigured\(\)/,
    "signup must require verified confirmation-email delivery");
  assert.match(gateSource, /productionAuthCallbackReady\("COSIGN_ENABLE_EMAIL_RECOVERY"\)[\s\S]*?authEmailDeliveryConfigured\(\)/,
    "recovery must require verified reset-email delivery");
  for (const [flow, flag] of [
    ["email signup", "COSIGN_ENABLE_EMAIL_SIGNUP"],
    ["password recovery", "COSIGN_ENABLE_EMAIL_RECOVERY"],
  ]) {
    assert.match(gateSource, new RegExp(`productionAuthCallbackReady\\("${flag}"\\)`),
      `${flow} must have an explicit production gate`);
    assert.match(environmentExample, new RegExp(`^${flag}=false$`, "m"),
      `${flow} must remain disabled by default`);
  }

  assert.match(gateSource,
    /provider === "apple" \? "COSIGN_ENABLE_APPLE_AUTH" : "COSIGN_ENABLE_GOOGLE_AUTH"/,
    "Apple and Google need separate production switches");
  for (const flag of ["COSIGN_ENABLE_APPLE_AUTH", "COSIGN_ENABLE_GOOGLE_AUTH"]) {
    assert.match(environmentExample, new RegExp(`^${flag}=false$`, "m"),
      `${flag} must remain disabled by default`);
  }

  assert.match(gateSource, /emailAuthPreviewReady\(\)[\s\S]*?!authPreviewEnvironmentReady\(\)/,
    "Production must not enable signup by setting a preview flag");
  assert.match(gateSource,
    /productionAuthCallbackReady\("COSIGN_ENABLE_EMAIL_SIGNUP"\)[\s\S]*?authEmailDeliveryConfigured\(\)[\s\S]*?onboardingPreviewReady\(\)/,
    "Production signup must wait until the onboarding route is available");
  assert.match(gateSource,
    /const productionReady = productionAuthCallbackReady\(flag\);[\s\S]*?return productionReady \|\| socialAuthPreviewReady\(provider\);/,
    "Production social sign-in must use its provider flag and callback readiness independently of onboarding signup");
});
