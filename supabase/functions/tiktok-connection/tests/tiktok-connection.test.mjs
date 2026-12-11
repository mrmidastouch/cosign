import assert from "node:assert/strict";
import test from "node:test";

import {
  createTikTokConnectionHandler,
  tiktokConnectionInternals,
} from "../../_shared/tiktok-connection.mjs";

const ownerID = "61000000-0000-4000-8000-000000000001";
const connectionID = "63000000-0000-4000-8000-000000000001";
const providerAccountID = "verified-open-id";
const state = "7Bq6vYbzC2Xh1aE0R8-QgQ3k6f2A2vgw4KxZ9uW5HQA";
const encryptionKey = new Uint8Array(32).fill(19);
const encryptionKeyBase64 = Buffer.from(encryptionKey).toString("base64");
const now = () => Date.parse("2026-10-23T16:00:00.000Z");

function testEnvironment(overrides = {}) {
  return {
    COSIGN_TIKTOK_ENABLED: "true",
    COSIGN_TIKTOK_CLIENT_KEY: "test-client-key",
    COSIGN_TIKTOK_CLIENT_SECRET: "test-client-secret",
    COSIGN_TIKTOK_TOKEN_ENCRYPTION_KEY: encryptionKeyBase64,
    COSIGN_TIKTOK_IOS_REDIRECT_URI: "https://join-cosign.com/auth/tiktok/callback",
    COSIGN_TIKTOK_WEB_REDIRECT_URI: "https://project.supabase.co/functions/v1/tiktok-connection",
    COSIGN_TIKTOK_WEB_COMPLETION_URL: "https://join-cosign.com/auth/social-complete",
    COSIGN_TIKTOK_ALLOWED_WEB_ORIGINS: "https://join-cosign.com",
    SUPABASE_URL: "https://project.supabase.co",
    SUPABASE_PUBLISHABLE_KEY: "sb_publishable_test",
    SUPABASE_SERVICE_ROLE_KEY: "service-role-test",
    ...overrides,
  };
}

function jsonResponse(body, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "Content-Type": "application/json" },
  });
}

function apiRequest(body, { origin = "https://join-cosign.com", authorization = "Bearer valid-user-token" } = {}) {
  return new Request("https://project.supabase.co/functions/v1/tiktok-connection", {
    method: "POST",
    headers: {
      "Content-Type": "application/json",
      ...(origin ? { Origin: origin } : {}),
      ...(authorization ? { Authorization: authorization } : {}),
    },
    body: JSON.stringify(body),
  });
}

function authResponse(url) {
  if (url.endsWith("/auth/v1/user")) return jsonResponse({ id: ownerID });
  return null;
}

test("missing provider configuration fails closed without calling Supabase or TikTok", async () => {
  let called = false;
  const handler = createTikTokConnectionHandler({
    env: testEnvironment({ COSIGN_TIKTOK_ENABLED: "false" }),
    fetcher: async () => {
      called = true;
      throw new Error("must not call network");
    },
  });
  const response = await handler(apiRequest({ action: "start", surface: "ios" }));
  assert.equal(response.status, 503);
  assert.deepEqual(await response.json(), { error: "provider_not_configured" });
  assert.equal(called, false);
});

test("native TikTok callback configuration accepts only the registered Universal Link", () => {
  const valid = tiktokConnectionInternals.tiktokConfiguration(testEnvironment());
  assert.equal(valid.iosConfigured, true);
  assert.equal(valid.iosRedirectURI, "https://join-cosign.com/auth/tiktok/callback");

  for (const redirectURI of [
    "https://attacker.example/auth/tiktok/callback",
    "https://join-cosign.com/auth/tiktok/other",
    "https://join-cosign.com/auth/tiktok/callback?next=https://attacker.example",
  ]) {
    const config = tiktokConnectionInternals.tiktokConfiguration(
      testEnvironment({ COSIGN_TIKTOK_IOS_REDIRECT_URI: redirectURI })
    );
    assert.equal(config.iosConfigured, false, redirectURI);
    assert.equal(config.iosRedirectURI, null, redirectURI);
  }
});

test("provider token scopes are pinned to the approved basic profile scope", () => {
  const response = {
    token_type: "Bearer",
    open_id: providerAccountID,
    access_token: "access-token-test-value",
    refresh_token: "refresh-token-test-value",
    expires_in: 86_400,
    refresh_expires_in: 31_536_000,
    scope: "user.info.basic",
  };
  assert.deepEqual(
    tiktokConnectionInternals.parseTokenResponse(response, now),
    {
      access_token: response.access_token,
      refresh_token: response.refresh_token,
      open_id: response.open_id,
      scopes: ["user.info.basic"],
      access_expires_at: "2026-10-24T16:00:00.000Z",
      refresh_expires_at: "2027-10-23T16:00:00.000Z",
    },
  );
  assert.throws(
    () => tiktokConnectionInternals.parseTokenResponse({
      ...response,
      scope: "user.info.basic,user.info.profile",
    }, now),
    /provider_scope_invalid/,
  );
  const performanceResponse = { ...response, scope: "video.list,user.info.basic" };
  const grantedPerformanceToken = tiktokConnectionInternals.parseTokenResponse(
    performanceResponse,
    now,
    ["user.info.basic", "video.list"],
    new Set(["user.info.basic", "video.list"]),
  );
  assert.deepEqual(grantedPerformanceToken.scopes, ["user.info.basic", "video.list"]);
  assert.throws(
    () => tiktokConnectionInternals.parseTokenResponse(
      performanceResponse,
      now,
      ["user.info.basic"],
      new Set(["user.info.basic"]),
    ),
    /provider_scope_invalid/,
    "A basic identity attempt must reject an incidental video.list grant.",
  );
});

test("native start returns a one-time state and no client secret", async () => {
  let rpcBody;
  const handler = createTikTokConnectionHandler({
    env: testEnvironment(),
    now,
    fetcher: async (input, init = {}) => {
      const url = String(input);
      const auth = authResponse(url);
      if (auth) return auth;
      assert.equal(url, "https://project.supabase.co/rest/v1/rpc/create_tiktok_oauth_attempt");
      assert.equal(init.headers.Authorization, "Bearer service-role-test");
      rpcBody = JSON.parse(init.body);
      return jsonResponse("2026-10-23T16:10:00.000Z");
    },
  });
  const response = await handler(apiRequest({ action: "start", surface: "ios" }));
  const body = await response.json();
  assert.equal(response.status, 200);
  assert.equal(body.ok, true);
  assert.match(body.state, /^[A-Za-z0-9_-]{43}$/);
  assert.equal(body.client_key, "test-client-key");
  assert.equal(body.redirect_uri, "https://join-cosign.com/auth/tiktok/callback");
  assert.deepEqual(body.scopes, ["user.info.basic"]);
  assert.equal("client_secret" in body, false);
  assert.equal("provider_account_id" in body, false);
  assert.equal(rpcBody.p_creator_user_id, ownerID);
  assert.equal(rpcBody.p_completion_surface, "ios");
  assert.match(rpcBody.p_state_hash, /^[0-9a-f]{64}$/);
});

test("performance start binds the selected TikTok connection to its OAuth attempt", async () => {
  let rpcBody;
  const handler = createTikTokConnectionHandler({
    env: testEnvironment({ COSIGN_TIKTOK_VIDEO_LIST_ENABLED: "true" }),
    now,
    fetcher: async (input, init = {}) => {
      const url = String(input);
      const auth = authResponse(url);
      if (auth) return auth;
      assert.equal(url, "https://project.supabase.co/rest/v1/rpc/create_tiktok_performance_oauth_attempt");
      rpcBody = JSON.parse(init.body);
      return jsonResponse("2026-10-23T16:10:00.000Z");
    },
  });
  const response = await handler(apiRequest({
    action: "start_performance",
    surface: "ios",
    target_connection_id: connectionID,
  }));
  const body = await response.json();
  assert.equal(response.status, 200);
  assert.deepEqual(body.scopes, ["user.info.basic", "video.list"]);
  assert.equal(body.target_connection_id, connectionID);
  assert.equal(rpcBody.p_creator_user_id, ownerID);
  assert.equal(rpcBody.p_completion_surface, "ios");
  assert.equal(rpcBody.p_target_connection_id, connectionID);
  assert.match(rpcBody.p_state_hash, /^[0-9a-f]{64}$/);
});

test("performance start rejects a malformed target before any backend request", async () => {
  let called = false;
  const handler = createTikTokConnectionHandler({
    env: testEnvironment({ COSIGN_TIKTOK_VIDEO_LIST_ENABLED: "true" }),
    fetcher: async () => {
      called = true;
      throw new Error("must not call network");
    },
  });
  const response = await handler(apiRequest({
    action: "start_performance",
    surface: "ios",
    target_connection_id: "not-a-connection-id",
  }));
  assert.equal(response.status, 400);
  assert.deepEqual(await response.json(), { error: "invalid_request" });
  assert.equal(called, false);
});

test("untrusted browser origins are rejected before authentication", async () => {
  let called = false;
  const handler = createTikTokConnectionHandler({
    env: testEnvironment(),
    fetcher: async () => {
      called = true;
      throw new Error("must not call network");
    },
  });
  const response = await handler(apiRequest(
    { action: "start", surface: "web" },
    { origin: "https://attacker.example" },
  ));
  assert.equal(response.status, 403);
  assert.deepEqual(await response.json(), { error: "origin_not_allowed" });
  assert.equal(called, false);
});

test("native completion verifies TikTok identity and persists only an encrypted token bundle", async () => {
  const calls = [];
  let storeParameters;
  const providerTokens = {
    access_token: "access-token-test-value",
    refresh_token: "refresh-token-test-value",
    open_id: providerAccountID,
    scopes: ["user.info.basic"],
  };
  const handler = createTikTokConnectionHandler({
    env: testEnvironment(),
    now,
    fetcher: async (input, init = {}) => {
      const url = String(input);
      calls.push({ url, init });
      const auth = authResponse(url);
      if (auth) return auth;
      if (url.endsWith("/rpc/claim_tiktok_oauth_attempt")) {
        const claim = JSON.parse(init.body);
        assert.equal(claim.p_completion_surface, "ios");
        assert.equal(claim.p_expected_creator_user_id, ownerID);
        return jsonResponse([{ creator_user_id: ownerID, completion_surface: "ios" }]);
      }
      if (url.endsWith("/rpc/get_tiktok_oauth_attempt_scopes")) {
        return jsonResponse(["user.info.basic"]);
      }
      if (url === "https://open.tiktokapis.com/v2/oauth/token/") {
        const form = new URLSearchParams(init.body);
        assert.equal(form.get("grant_type"), "authorization_code");
        assert.equal(form.get("redirect_uri"), "https://join-cosign.com/auth/tiktok/callback");
        assert.equal(form.get("code_verifier"), "V".repeat(43));
        return jsonResponse({
          ...providerTokens,
          token_type: "Bearer",
          expires_in: 86_400,
          refresh_expires_in: 31_536_000,
          scope: "user.info.basic",
          future_provider_field: "ignored safely",
        });
      }
      if (url.startsWith("https://open.tiktokapis.com/v2/user/info/")) {
        assert.equal(new URL(url).searchParams.get("fields"), "open_id,display_name");
        assert.equal(init.headers.Authorization, `Bearer ${providerTokens.access_token}`);
        return jsonResponse({
          data: { user: { open_id: providerAccountID, display_name: "Maya Studio" } },
          error: { code: "ok", message: "", log_id: "not-returned" },
        });
      }
      if (url.endsWith("/rpc/store_tiktok_oauth_connection")) {
        storeParameters = JSON.parse(init.body);
        return jsonResponse({
          id: connectionID,
          platform: "tiktok",
          provider_display_name: "Maya Studio",
          display_handle: null,
          state: "connected",
          ownership_verified_at: "2026-10-23T16:00:00.000Z",
        });
      }
      throw new Error(`unexpected request: ${url}`);
    },
  });
  const response = await handler(apiRequest({
    action: "complete",
    surface: "ios",
    state,
    code: "provider-authorization-code",
    code_verifier: "V".repeat(43),
  }));
  const body = await response.json();
  assert.equal(response.status, 200);
  assert.deepEqual(body.connection, {
    id: connectionID,
    platform: "tiktok",
    provider_display_name: "Maya Studio",
    display_handle: null,
    state: "connected",
    ownership_verified_at: "2026-10-23T16:00:00.000Z",
  });
  assert.equal(JSON.stringify(body).includes(providerAccountID), false);
  assert.equal(JSON.stringify(body).includes(providerTokens.access_token), false);
  assert.equal(JSON.stringify(body).includes(providerTokens.refresh_token), false);
  assert.equal(storeParameters.p_provider_account_id, providerAccountID);
  assert.equal(storeParameters.p_provider_display_name, "Maya Studio");
  assert.equal(storeParameters.p_granted_scopes.includes("user.info.basic"), true);
  assert.notEqual(storeParameters.p_encrypted_tokens, providerTokens.access_token);
  assert.notEqual(storeParameters.p_encrypted_tokens, providerTokens.refresh_token);
  assert.equal(storeParameters.p_nonce.length, 16);
  const decrypted = await tiktokConnectionInternals.decryptTokenBundle(
    encryptionKey,
    ownerID,
    providerAccountID,
    storeParameters.p_encrypted_tokens,
    storeParameters.p_nonce,
  );
  assert.equal(decrypted.access_token, providerTokens.access_token);
  assert.equal(decrypted.refresh_token, providerTokens.refresh_token);
  assert.equal(calls.length, 6);
});

test("an iOS state from another Creator is rejected without consuming it", async () => {
  let claimParameters;
  const handler = createTikTokConnectionHandler({
    env: testEnvironment(),
    fetcher: async (input, init = {}) => {
      const url = String(input);
      const auth = authResponse(url);
      if (auth) return auth;
      claimParameters = JSON.parse(init.body);
      assert.equal(url.endsWith("/rpc/claim_tiktok_oauth_attempt"), true);
      return jsonResponse([]);
    },
  });
  const response = await handler(apiRequest({
    action: "complete",
    surface: "ios",
    state,
    code: "provider-code",
    code_verifier: "V".repeat(43),
  }));
  assert.equal(response.status, 410);
  assert.deepEqual(await response.json(), { error: "authorization_expired" });
  assert.equal(claimParameters.p_expected_creator_user_id, ownerID);
});

test("web start returns only the exact allowlisted callback and fixed completion surface", async () => {
  let stateHash;
  const handler = createTikTokConnectionHandler({
    env: testEnvironment(),
    fetcher: async (input, init = {}) => {
      const url = String(input);
      const auth = authResponse(url);
      if (auth) return auth;
      assert.equal(url.endsWith("/rpc/create_tiktok_oauth_attempt"), true);
      stateHash = JSON.parse(init.body).p_state_hash;
      return jsonResponse("2026-10-23T16:10:00.000Z");
    },
  });
  const response = await handler(apiRequest({ action: "start", surface: "web" }));
  const body = await response.json();
  const authorizationURL = new URL(body.authorization_url);
  assert.equal(response.status, 200);
  assert.equal(authorizationURL.origin, "https://www.tiktok.com");
  assert.equal(authorizationURL.pathname, "/v2/auth/authorize/");
  assert.equal(authorizationURL.searchParams.get("client_key"), "test-client-key");
  assert.equal(authorizationURL.searchParams.get("redirect_uri"), "https://project.supabase.co/functions/v1/tiktok-connection");
  assert.equal(authorizationURL.searchParams.get("scope"), "user.info.basic");
  assert.equal(authorizationURL.searchParams.get("state"), body.state);
  assert.match(stateHash, /^[0-9a-f]{64}$/);
  assert.equal(body.authorization_url.includes("client-secret"), false);
});

test("disconnect preserves encrypted credentials and reports pending if TikTok revocation fails", async () => {
  const tokenBundle = {
    access_token: "still-live-access-token",
    refresh_token: "long-lived-refresh-token",
    open_id: providerAccountID,
    scopes: ["user.info.basic"],
  };
  const encrypted = await tiktokConnectionInternals.encryptTokenBundle(
    encryptionKey,
    ownerID,
    providerAccountID,
    tokenBundle,
  );
  const calls = [];
  const handler = createTikTokConnectionHandler({
    env: testEnvironment(),
    now,
    fetcher: async (input, init = {}) => {
      const url = String(input);
      calls.push({ url, init });
      const auth = authResponse(url);
      if (auth) return auth;
      if (url.endsWith("/rpc/get_tiktok_disconnect_material")) {
        return jsonResponse({
          id: connectionID,
          state: "disconnected",
          credentials_present: true,
          provider_account_id: providerAccountID,
          encrypted_tokens: encrypted.encrypted_tokens,
          nonce: encrypted.nonce,
          access_expires_at: "2026-10-24T16:00:00.000Z",
          refresh_expires_at: "2027-10-23T16:00:00.000Z",
          granted_scopes: ["user.info.basic"],
          revocation_pending: true,
        });
      }
      if (url === "https://open.tiktokapis.com/v2/oauth/revoke/") {
        assert.equal(new URLSearchParams(init.body).get("token"), tokenBundle.access_token);
        return jsonResponse({ error: { code: "access_token_invalid" } });
      }
      if (url.endsWith("/rpc/finish_tiktok_disconnect")) {
        assert.equal(JSON.parse(init.body).p_revoked, false);
        return jsonResponse({
          id: connectionID,
          state: "disconnected",
          provider_revocation: "pending",
        });
      }
      throw new Error(`unexpected request: ${url}`);
    },
  });
  const response = await handler(apiRequest({ action: "disconnect", connection_id: connectionID }));
  const body = await response.json();
  assert.equal(response.status, 202);
  assert.equal(body.provider_revocation, "pending");
  assert.equal(body.connection.state, "disconnected");
  assert.equal(JSON.stringify(body).includes(providerAccountID), false);
  assert.equal(JSON.stringify(body).includes(tokenBundle.access_token), false);
  assert.equal(calls.length, 4);
});
