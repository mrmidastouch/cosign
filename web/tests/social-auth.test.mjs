import assert from "node:assert/strict";
import test from "node:test";
import {
  buildSocialAuthFailureRedirect,
  buildSocialAuthRedirect,
  resolveSocialAuthOrigin,
  startSocialAuth,
} from "../src/lib/supabase/social-auth.ts";

test("social sign-in returns only to the approved Cosign callback", () => {
  const apple = new URL(buildSocialAuthRedirect("https://cosign.example", "apple", "/app"));
  assert.equal(apple.origin, "https://cosign.example");
  assert.equal(apple.pathname, "/auth/callback");
  assert.equal(apple.searchParams.get("flow"), "oauth");
  assert.equal(apple.searchParams.get("provider"), "apple");
  assert.equal(apple.searchParams.get("next"), "/app");

  const google = new URL(buildSocialAuthRedirect("https://cosign.example", "google", "https://evil.example"));
  assert.equal(google.searchParams.get("provider"), "google");
  assert.equal(google.searchParams.get("next"), "/app");
});

test("social callback and retry preserve an allowed deal section within the return query", () => {
  const target = "/deals/eaac67ae-315f-4794-8272-09cc29e4de7c#deal-agreement";
  const origin = "https://cosign.example";
  for (const url of [
    buildSocialAuthRedirect(origin, "google", target),
    buildSocialAuthFailureRedirect(origin, target),
  ]) {
    const parsed = new URL(url);
    assert.equal(parsed.origin, origin);
    assert.equal(parsed.hash, "");
    assert.equal(parsed.searchParams.get("next"), target);
  }
});

test("social callback origin must be trusted HTTPS or local development", () => {
  assert.throws(() => buildSocialAuthRedirect("javascript:alert(1)", "google"), /configured Cosign website origin/);
  assert.throws(() => buildSocialAuthRedirect("https://cosign.example/other", "apple"), /configured Cosign website origin/);
  assert.throws(() => buildSocialAuthRedirect("http://cosign.example", "google"), /configured Cosign website origin/);

  const previous = process.env.NEXT_PUBLIC_COSIGN_BACKEND_ENV;
  process.env.NEXT_PUBLIC_COSIGN_BACKEND_ENV = "development";
  try {
    assert.equal(new URL(buildSocialAuthRedirect("http://127.0.0.1:3001", "google")).origin,
      "http://127.0.0.1:3001");
  } finally {
    if (previous === undefined) delete process.env.NEXT_PUBLIC_COSIGN_BACKEND_ENV;
    else process.env.NEXT_PUBLIC_COSIGN_BACKEND_ENV = previous;
  }
});

test("local OAuth callback follows the active loopback origin for the PKCE verifier", () => {
  assert.equal(resolveSocialAuthOrigin(
    "http://localhost:3100", "http://127.0.0.1:3100", "development",
  ), "http://127.0.0.1:3100");
  assert.equal(resolveSocialAuthOrigin(
    "http://127.0.0.1:3100", "http://localhost:3100", "development",
  ), "http://localhost:3100");
  assert.throws(() => resolveSocialAuthOrigin(
    "http://localhost:3100", "http://127.0.0.1:3101", "development",
  ), /configured Cosign website origin/);
  assert.throws(() => resolveSocialAuthOrigin(
    "https://cosign.example", "https://attacker.example", "production",
  ), /configured Cosign website origin/);
  assert.throws(() => resolveSocialAuthOrigin(
    "https://cosign.example", "http://localhost:3100", "production",
  ), /configured Cosign website origin/);
});

test("Google social sign-in requests OIDC plus the email and profile identity scopes", async () => {
  let submitted;
  const client = { auth: { signInWithOAuth: async (input) => {
    submitted = input;
    return { error: null };
  } } };
  await startSocialAuth(client, "google", "https://cosign.example", "/app");
  assert.deepEqual(submitted, {
    provider: "google",
    options: {
      redirectTo: "https://cosign.example/auth/callback?flow=oauth&provider=google&next=%2Fapp",
      scopes: "openid email profile",
    },
  });
});

test("Apple social sign-in requests only basic identity scopes", async () => {
  let submitted;
  const client = { auth: { signInWithOAuth: async (input) => {
    submitted = input;
    return { error: null };
  } } };
  await startSocialAuth(client, "apple", "https://cosign.example", "/app");
  assert.deepEqual(submitted, {
    provider: "apple",
    options: {
      redirectTo: "https://cosign.example/auth/callback?flow=oauth&provider=apple&next=%2Fapp",
      scopes: "email name",
    },
  });
});

test("social provider failure returns to sign-in with a safe destination", () => {
  const failure = new URL(buildSocialAuthFailureRedirect(
    "https://cosign.example", "/app/support?mode=bug",
  ));
  assert.equal(failure.origin, "https://cosign.example");
  assert.equal(failure.pathname, "/auth");
  assert.equal(failure.searchParams.get("mode"), "signin");
  assert.equal(failure.searchParams.get("error"), "social_sign_in_failed");
  assert.equal(failure.searchParams.get("next"), "/app/support?mode=bug");
  assert.equal(new URL(buildSocialAuthFailureRedirect(
    "https://cosign.example", "https://evil.example",
  )).searchParams.has("next"), false);
});

test("social provider errors are returned to the auth screen", async () => {
  const client = { auth: { signInWithOAuth: async () => ({ error: new Error("provider unavailable") }) } };
  await assert.rejects(startSocialAuth(client, "apple", "https://cosign.example"), /provider unavailable/);
  await assert.rejects(startSocialAuth(client, "github", "https://cosign.example"), /Unsupported sign-in provider/);
});
