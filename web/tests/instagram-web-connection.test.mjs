import assert from "node:assert/strict";
import test from "node:test";

import {
  instagramConnectionErrorMessage,
  instagramConnectionPreviewAllowed,
  parseInstagramConnectionCompletion,
  parseInstagramDisconnectResponse,
  parseInstagramWebAuthorizationURL,
} from "../src/lib/instagram-web-connection.mjs";

const supabaseURL = "https://uezrfdruqotvwzlzglqi.supabase.co";
const now = Date.parse("2026-10-23T16:00:00.000Z");
const state = `w${"0123456789".repeat(4)}01`;

function authorizationResponse(overrides = {}) {
  const url = new URL("https://www.instagram.com/oauth/authorize");
  url.searchParams.set("client_id", "123456789012345");
  url.searchParams.set("redirect_uri", `${supabaseURL}/functions/v1/instagram-connection/callback`);
  url.searchParams.set("response_type", "code");
  url.searchParams.set("scope", "instagram_business_basic");
  url.searchParams.set("state", state);
  url.searchParams.set("enable_fb_login", "false");
  return {
    ok: true,
    completion_surface: "web",
    state,
    expires_at: new Date(now + 10 * 60_000).toISOString(),
    authorization_url: url.href,
    ...overrides,
  };
}

test("Instagram browser connection is restricted to explicit local and Staging previews", () => {
  const base = {
    enabled: "true",
    backendEnvironment: "staging",
    siteOrigin: "https://staging.join-cosign.com",
    supabaseURL,
  };
  assert.equal(instagramConnectionPreviewAllowed(base), true);
  assert.equal(instagramConnectionPreviewAllowed({ ...base, enabled: "false" }), false);
  assert.equal(instagramConnectionPreviewAllowed({ ...base, supabaseURL: "https://production.supabase.co" }), false);
  assert.equal(instagramConnectionPreviewAllowed({ ...base, backendEnvironment: "production" }), false);
  assert.equal(instagramConnectionPreviewAllowed({
    ...base, backendEnvironment: "development", siteOrigin: "https://dev.join-cosign.com",
  }), false);
  assert.equal(instagramConnectionPreviewAllowed({
    ...base, backendEnvironment: "development", siteOrigin: "http://localhost",
  }), true);
});

test("Instagram authorization URL accepts the fixed callback, basic scope, and short-lived state", () => {
  const parsed = parseInstagramWebAuthorizationURL(authorizationResponse(), supabaseURL, now);
  assert.ok(parsed);
  assert.equal(parsed.state, state);
  assert.equal(parsed.expiresAt, now + 10 * 60_000);
  assert.equal(parseInstagramWebAuthorizationURL(authorizationResponse({
    authorization_url: "https://attacker.example/oauth?token=steal",
  }), supabaseURL, now), null);
  assert.equal(parseInstagramWebAuthorizationURL(authorizationResponse({
    expires_at: new Date(now - 1).toISOString(),
  }), supabaseURL, now), null);
  assert.equal(parseInstagramWebAuthorizationURL(authorizationResponse({
    completion_surface: "ios",
  }), supabaseURL, now), null);
});

test("Instagram completion and disconnect receipts reject unrelated or malformed results", () => {
  assert.equal(parseInstagramConnectionCompletion("instagram", "connected"), "connected");
  assert.equal(parseInstagramConnectionCompletion("tiktok", "connected"), null);
  assert.equal(parseInstagramConnectionCompletion("instagram", "unknown"), null);
  assert.deepEqual(parseInstagramDisconnectResponse({
    ok: true,
    connection: { id: "63000000-0000-4000-8000-000000000001", state: "disconnected" },
    provider_revocation: "user_action_required",
  }, "63000000-0000-4000-8000-000000000001"), {
    state: "disconnected",
    providerRevocation: "user_action_required",
  });
  assert.equal(parseInstagramDisconnectResponse({
    ok: true,
    connection: { id: "different", state: "disconnected" },
    provider_revocation: "user_action_required",
  }, "63000000-0000-4000-8000-000000000001"), null);
  assert.equal(instagramConnectionErrorMessage("account_already_linked"),
    "That Instagram account is linked to another Cosign account.");
});
