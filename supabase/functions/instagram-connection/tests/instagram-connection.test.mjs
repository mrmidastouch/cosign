import assert from "node:assert/strict";
import test from "node:test";

import {
  createInstagramConnectionHandler,
  instagramConnectionInternals,
} from "../../_shared/instagram-connection.mjs";

const ownerID = "61000000-0000-4000-8000-000000000001";
const connectionID = "63000000-0000-4000-8000-000000000001";
const appScopedUserID = "17841400000000000";
const providerAccountID = "17900000000000000";
const username = "cosign_qa_creator";
const appSecret = "instagram-app-secret-test-only";
const encryptionKey = Buffer.alloc(32, 23).toString("base64");
const now = () => Date.parse("2026-10-23T16:00:00.000Z");

function testEnvironment(overrides = {}) {
  return {
    COSIGN_INSTAGRAM_ENABLED: "true",
    COSIGN_INSTAGRAM_ADVANCED_ACCESS_APPROVED: "true",
    COSIGN_INSTAGRAM_APP_ID: "123456789012345",
    COSIGN_INSTAGRAM_CONFIG_ID: "789012345678901",
    COSIGN_INSTAGRAM_APP_SECRET: appSecret,
    COSIGN_INSTAGRAM_TOKEN_ENCRYPTION_KEY: encryptionKey,
    COSIGN_INSTAGRAM_IOS_CALLBACK_SCHEME: "com.join-cosign.ios",
    COSIGN_INSTAGRAM_ALLOWED_WEB_ORIGINS: "https://join-cosign.com,http://127.0.0.1:3100",
    COSIGN_INSTAGRAM_WEB_COMPLETION_URL:
      "https://join-cosign.com/app/creator/profile/accounts",
    COSIGN_INSTAGRAM_REDIRECT_URI:
      "https://project.supabase.co/functions/v1/instagram-connection/callback",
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

function apiRequest(body, { origin, authorization = "Bearer valid-user-token" } = {}) {
  return new Request("https://project.supabase.co/functions/v1/instagram-connection", {
    method: "POST",
    headers: {
      "Content-Type": "application/json",
      ...(origin ? { Origin: origin } : {}),
      ...(authorization ? { Authorization: authorization } : {}),
    },
    body: JSON.stringify(body),
  });
}

function callbackRequest({ code = "instagram-auth-code-test", state }) {
  const url = new URL("https://project.supabase.co/functions/v1/instagram-connection/callback");
  if (code !== null) url.searchParams.set("code", code);
  url.searchParams.set("state", state);
  return new Request(url);
}

function authResponse(url) {
  if (url.endsWith("/auth/v1/user")) return jsonResponse({ id: ownerID });
  return null;
}

test("Unified Login is hard-off unless server enable and access gates are set", async () => {
  let called = false;
  const handler = createInstagramConnectionHandler({
    env: testEnvironment({ COSIGN_INSTAGRAM_ENABLED: "false" }),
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

test("Development-mode Standard Access stays closed without the explicit test gate", () => {
  const standardOnly = {
    ...testEnvironment(),
    COSIGN_INSTAGRAM_ADVANCED_ACCESS_APPROVED: "false",
  };
  assert.equal(
    instagramConnectionInternals.instagramConfiguration(standardOnly).baseConfigured,
    false,
  );
  assert.equal(
    instagramConnectionInternals.instagramConfiguration({
      ...standardOnly,
      COSIGN_INSTAGRAM_STANDARD_ACCESS_TEST_APPROVED: "true",
    }).baseConfigured,
    true,
  );
});

test("native start pins Unified Login config and keeps secrets server-side", async () => {
  let storedAttempt;
  const handler = createInstagramConnectionHandler({
    env: testEnvironment(),
    now,
    fetcher: async (input, init = {}) => {
      const url = String(input);
      const auth = authResponse(url);
      if (auth) return auth;
      assert.equal(url, "https://project.supabase.co/rest/v1/rpc/create_instagram_oauth_attempt");
      assert.equal(init.headers.Authorization, "Bearer service-role-test");
      storedAttempt = JSON.parse(init.body);
      return jsonResponse("2026-10-23T16:10:00.000Z");
    },
  });
  const response = await handler(apiRequest({ action: "start", surface: "ios" }));
  const body = await response.json();
  assert.equal(response.status, 200);
  assert.equal(body.ok, true);
  assert.match(body.state, /^[A-Za-z0-9_-]{43}$/);
  assert.equal(body.callback_scheme, "com.join-cosign.ios");
  assert.match(body.authorization_url, /^https:\/\/www\.facebook\.com\/dialog\/oauth\?/);
  const url = new URL(body.authorization_url);
  assert.equal(url.searchParams.get("client_id"), "123456789012345");
  assert.equal(url.searchParams.get("config_id"), "789012345678901");
  assert.equal(url.searchParams.get("redirect_uri"),
    "https://project.supabase.co/functions/v1/instagram-connection/callback");
  assert.equal(url.searchParams.get("state"), body.state);
  assert.equal(url.searchParams.has("prompt"), false);
  assert.equal(url.searchParams.has("scope"), false);
  assert.equal("client_secret" in body, false);
  assert.equal("access_token" in body, false);
  assert.equal("provider_account_id" in body, false);
  assert.equal(storedAttempt.p_creator_user_id, ownerID);
  assert.match(storedAttempt.p_state_hash, /^[0-9a-f]{64}$/);
  assert.equal(storedAttempt.p_state_hash,
    await instagramConnectionInternals.hashState(body.state));
  assert.equal(JSON.stringify(body).includes(appSecret), false);
});

test("browser-origin and anonymous start attempts are rejected before state is issued", async () => {
  let networkCalls = 0;
  const handler = createInstagramConnectionHandler({
    env: testEnvironment(),
    fetcher: async (input) => {
      networkCalls += 1;
      const auth = authResponse(String(input));
      return auth ?? jsonResponse({});
    },
  });
  const originResponse = await handler(apiRequest(
    { action: "start", surface: "ios" }, { origin: "https://attacker.example" },
  ));
  assert.equal(originResponse.status, 403);
  assert.equal(networkCalls, 0);
  const anonymousResponse = await handler(apiRequest(
    { action: "start", surface: "ios" }, { authorization: null },
  ));
  assert.equal(anonymousResponse.status, 401);
  assert.equal(networkCalls, 0);
});

test("web preflight accepts only configured origins and the exact request headers", async () => {
  const handler = createInstagramConnectionHandler({ env: testEnvironment() });
  const accepted = await handler(new Request(
    "https://project.supabase.co/functions/v1/instagram-connection", {
      method: "OPTIONS",
      headers: {
        Origin: "https://join-cosign.com",
        "Access-Control-Request-Method": "POST",
        "Access-Control-Request-Headers": "authorization, apikey, content-type, x-client-info",
      },
    },
  ));
  assert.equal(accepted.status, 204);
  assert.equal(accepted.headers.get("access-control-allow-origin"), "https://join-cosign.com");
  assert.equal(accepted.headers.get("access-control-allow-credentials"), null);

  const unlisted = await handler(new Request(
    "https://project.supabase.co/functions/v1/instagram-connection", {
      method: "OPTIONS",
      headers: {
        Origin: "https://attacker.example",
        "Access-Control-Request-Method": "POST",
      },
    },
  ));
  assert.equal(unlisted.status, 403);

  const unsafeHeader = await handler(new Request(
    "https://project.supabase.co/functions/v1/instagram-connection", {
      method: "OPTIONS",
      headers: {
        Origin: "https://join-cosign.com",
        "Access-Control-Request-Method": "POST",
        "Access-Control-Request-Headers": "authorization, x-forwarded-host",
      },
    },
  ));
  assert.equal(unsafeHeader.status, 403);
});

test("web OAuth start is owner-bound and provider denial returns to the fixed web route", async () => {
  let storedAttempt;
  let failureCode;
  const diagnostics = [];
  const handler = createInstagramConnectionHandler({
    env: testEnvironment(),
    now,
    onCallbackDiagnostic: (code) => diagnostics.push(code),
    fetcher: async (input, init = {}) => {
      const url = String(input);
      const auth = authResponse(url);
      if (auth) return auth;
      if (url.endsWith("/rpc/create_instagram_oauth_attempt_for_surface")) {
        storedAttempt = JSON.parse(init.body);
        return jsonResponse("2026-10-23T16:10:00.000Z");
      }
      if (url.endsWith("/rpc/claim_instagram_oauth_attempt")) {
        return jsonResponse([{ creator_user_id: ownerID, completion_surface: "web" }]);
      }
      if (url.endsWith("/rpc/fail_instagram_oauth_attempt")) {
        failureCode = JSON.parse(init.body).p_failure_code;
        return jsonResponse(true);
      }
      throw new Error(`unexpected request: ${url}`);
    },
  });

  const startResponse = await handler(apiRequest(
    { action: "start", surface: "web" }, { origin: "https://join-cosign.com" },
  ));
  const start = await startResponse.json();
  assert.equal(startResponse.status, 200);
  assert.equal(startResponse.headers.get("access-control-allow-origin"), "https://join-cosign.com");
  assert.equal(start.completion_surface, "web");
  assert.equal(storedAttempt.p_creator_user_id, ownerID);
  assert.equal(storedAttempt.p_completion_surface, "web");
  assert.equal(storedAttempt.p_state_hash,
    await instagramConnectionInternals.hashState(start.state));

  const deniedURL = callbackRequest({ code: null, state: start.state });
  const denied = new URL(deniedURL.url);
  denied.searchParams.set("error", "access_denied");
  const response = await handler(new Request(denied));
  assert.equal(response.status, 303);
  assert.equal(response.headers.get("location"),
    "https://join-cosign.com/app/creator/profile/accounts?provider=instagram&result=cancelled");
  assert.equal(failureCode, "provider_denied");
  assert.deepEqual(diagnostics, ["provider_denied"]);
  assert.doesNotMatch(response.headers.get("location"), /state|code|token/i);
});

test("Unified Login callback saves each selected asset with encrypted BISU token and redirects without code", async () => {
  const calls = [];
  let state;
  let persisted;
  const handler = createInstagramConnectionHandler({
    env: testEnvironment(),
    now,
    fetcher: async (input, init = {}) => {
      const url = String(input);
      calls.push({ url, init });
      const auth = authResponse(url);
      if (auth) return auth;
      if (url.endsWith("/rpc/create_instagram_oauth_attempt")) {
        state = JSON.parse(init.body).p_state_hash;
        return jsonResponse("2026-10-23T16:10:00.000Z");
      }
      if (url.endsWith("/rpc/claim_instagram_oauth_attempt")) {
        assert.equal(JSON.parse(init.body).p_state_hash, state);
        return jsonResponse([{ creator_user_id: ownerID, completion_surface: "ios" }]);
      }
      if (url.startsWith("https://graph.facebook.com/v27.0/oauth/access_token?")) {
        const query = new URL(url).searchParams;
        assert.equal(query.get("client_id"), "123456789012345");
        assert.equal(query.get("client_secret"), appSecret);
        assert.equal(query.get("redirect_uri"),
          "https://project.supabase.co/functions/v1/instagram-connection/callback");
        assert.equal(query.get("code"), "instagram-auth-code-test");
        return jsonResponse({
          access_token: "unified-business-system-token-test",
          expires_in: 5_184_000,
        });
      }
      if (url.startsWith("https://graph.facebook.com/v27.0/me?")) {
        const query = new URL(url).searchParams;
        assert.equal(query.get("fields"), "id,client_business_id");
        assert.equal(query.get("access_token"), "unified-business-system-token-test");
        return jsonResponse({ id: appScopedUserID, client_business_id: "17700000000000000" });
      }
      if (url.startsWith("https://graph.facebook.com/v27.0/me/assigned_instagram_accounts?")) {
        const query = new URL(url).searchParams;
        assert.equal(query.get("fields"), "id,username");
        return jsonResponse({ data: [
          { id: providerAccountID, username },
          { id: "17900000000000001", username: "cosign_qa_secondary" },
        ] });
      }
      if (url.endsWith("/rpc/store_instagram_unified_oauth_connections")) {
        persisted = JSON.parse(init.body);
        assert.equal(persisted.p_state_hash, state);
        assert.equal(persisted.p_client_business_id, "17700000000000000");
        assert.equal(persisted.p_integration_user_id, appScopedUserID);
        assert.equal(persisted.p_config_id, "789012345678901");
        assert.deepEqual(persisted.p_granted_scopes, ["instagram_basic"]);
        assert.equal(persisted.p_accounts.length, 2);
        assert.equal(persisted.p_accounts[0].provider_account_id, providerAccountID);
        assert.equal(persisted.p_accounts[0].display_handle, username);
        for (const account of persisted.p_accounts) {
          assert.match(account.encrypted_tokens, /^[A-Za-z0-9_-]+$/);
          assert.equal(account.encrypted_tokens.includes("unified-business-system-token-test"), false);
        }
        return jsonResponse([{
          id: connectionID,
          platform: "instagram",
          display_handle: username,
          state: "connected",
          ownership_verified_at: "2026-10-23T16:00:00.000Z",
        }, {
          id: "64000000-0000-4000-8000-000000000002",
          platform: "instagram",
          display_handle: "cosign_qa_secondary",
          state: "connected",
          ownership_verified_at: "2026-10-23T16:00:00.000Z",
        }]);
      }
      throw new Error(`unexpected request: ${url}`);
    },
  });

  const start = await handler(apiRequest({ action: "start", surface: "ios" }));
  const attempt = await start.json();
  state = await instagramConnectionInternals.hashState(attempt.state);
  const callback = await handler(callbackRequest({ state: attempt.state }));
  assert.equal(callback.status, 303);
  const location = new URL(callback.headers.get("location"));
  assert.equal(location.protocol, "com.join-cosign.ios:");
  assert.equal(location.host, "instagram-connection");
  assert.equal(location.searchParams.get("state"), attempt.state);
  assert.equal(location.searchParams.get("result"), "connected");
  assert.equal(location.searchParams.has("code"), false);
  assert.equal(location.searchParams.has("access_token"), false);
  assert.ok(persisted);
  assert.ok(calls.some(({ url }) => url.startsWith("https://graph.facebook.com/v27.0/oauth/access_token?")));
});

test("callback rejects mismatched provider identity and marks the one-use attempt failed", async () => {
  let stateHash;
  let failureCode;
  const diagnostics = [];
  const handler = createInstagramConnectionHandler({
    env: testEnvironment(),
    now,
    onCallbackDiagnostic: (code) => {
      diagnostics.push(code);
      throw new Error("diagnostic sink unavailable");
    },
    fetcher: async (input, init = {}) => {
      const url = String(input);
      const auth = authResponse(url);
      if (auth) return auth;
      if (url.endsWith("/rpc/create_instagram_oauth_attempt")) {
        stateHash = JSON.parse(init.body).p_state_hash;
        return jsonResponse("2026-10-23T16:10:00.000Z");
      }
      if (url.endsWith("/rpc/claim_instagram_oauth_attempt")) {
        assert.equal(JSON.parse(init.body).p_state_hash, stateHash);
        return jsonResponse([{ creator_user_id: ownerID, completion_surface: "ios" }]);
      }
      if (url.startsWith("https://graph.facebook.com/v27.0/oauth/access_token?")) {
        return jsonResponse({ access_token: "unified-business-system-token-test", expires_in: 5_184_000 });
      }
      if (url.startsWith("https://graph.facebook.com/v27.0/me?")) {
        return jsonResponse({ id: appScopedUserID, client_business_id: "17700000000000000" });
      }
      if (url.startsWith("https://graph.facebook.com/v27.0/me/assigned_instagram_accounts?")) {
        return jsonResponse({ data: [{ id: providerAccountID, username: "invalid handle" }] });
      }
      if (url.endsWith("/rpc/fail_instagram_oauth_attempt")) {
        failureCode = JSON.parse(init.body).p_failure_code;
        return jsonResponse(true);
      }
      throw new Error(`unexpected request: ${url}`);
    },
  });
  const attempt = await (await handler(apiRequest({ action: "start", surface: "ios" }))).json();
  stateHash = await instagramConnectionInternals.hashState(attempt.state);
  const callback = await handler(callbackRequest({ state: attempt.state }));
  assert.equal(callback.status, 303);
  assert.equal(new URL(callback.headers.get("location")).searchParams.get("result"), "failed");
  assert.equal(failureCode, "identity_verification_failed");
  assert.deepEqual(diagnostics, ["identity_verification_failed"]);
  assert.doesNotMatch(diagnostics.join(" "), /invalid handle|instagram-auth-code|token-test/i);
});

for (const scenario of [
  { name: "token exchange", failAt: "token", expected: "token_exchange_failed" },
  { name: "connection persistence", failAt: "store", expected: "connection_store_failed" },
]) {
  test(`callback reports a safe ${scenario.name} failure stage`, async () => {
    let stateHash;
    let failureCode;
    const diagnostics = [];
    const handler = createInstagramConnectionHandler({
      env: testEnvironment(),
      now,
      onCallbackDiagnostic: (code) => diagnostics.push(code),
      fetcher: async (input, init = {}) => {
        const url = String(input);
        const auth = authResponse(url);
        if (auth) return auth;
        if (url.endsWith("/rpc/create_instagram_oauth_attempt")) {
          stateHash = JSON.parse(init.body).p_state_hash;
          return jsonResponse("2026-10-23T16:10:00.000Z");
        }
        if (url.endsWith("/rpc/claim_instagram_oauth_attempt")) {
          assert.equal(JSON.parse(init.body).p_state_hash, stateHash);
          return jsonResponse([{ creator_user_id: ownerID, completion_surface: "ios" }]);
        }
        if (url.startsWith("https://graph.facebook.com/v27.0/oauth/access_token?")) {
          return scenario.failAt === "token"
            ? jsonResponse({ message: "provider error with sensitive payload" }, 502)
            : jsonResponse({ access_token: "unified-business-system-token-test", expires_in: 5_184_000 });
        }
        if (url.startsWith("https://graph.facebook.com/v27.0/me?")) {
          return jsonResponse({ id: appScopedUserID, client_business_id: "17700000000000000" });
        }
        if (url.startsWith("https://graph.facebook.com/v27.0/me/assigned_instagram_accounts?")) {
          return jsonResponse({ data: [{ id: providerAccountID, username }] });
        }
        if (url.endsWith("/rpc/store_instagram_unified_oauth_connections")) {
          return jsonResponse({
            message: "database error included provider error with sensitive payload",
          }, 503);
        }
        if (url.endsWith("/rpc/fail_instagram_oauth_attempt")) {
          failureCode = JSON.parse(init.body).p_failure_code;
          return jsonResponse(true);
        }
        throw new Error(`unexpected request: ${url}`);
      },
    });

    const attempt = await (await handler(apiRequest({ action: "start", surface: "ios" }))).json();
    stateHash = await instagramConnectionInternals.hashState(attempt.state);
    const callback = await handler(callbackRequest({ state: attempt.state }));

    assert.equal(callback.status, 303);
    assert.equal(new URL(callback.headers.get("location")).searchParams.get("result"), "failed");
    assert.equal(failureCode, scenario.expected);
    assert.deepEqual(diagnostics, [scenario.expected]);
    assert.doesNotMatch(diagnostics.join(" "), /sensitive payload|instagram-auth-code|token-test/i);
  });
}

test("Unified Login token parser rejects malformed and unbounded token responses", () => {
  assert.throws(() => instagramConnectionInternals.parseUnifiedToken({
    access_token: "tiny",
    expires_in: 5_184_000,
  }), /instagram_unified_token_response_invalid/);
  assert.throws(() => instagramConnectionInternals.parseUnifiedToken({
    access_token: "unified-business-system-token-test",
    expires_in: -1,
  }), /instagram_unified_token_response_invalid/);
  assert.equal(instagramConnectionInternals.parseUnifiedToken({
    access_token: "unified-business-system-token-test",
    expires_in: 5_184_000,
  }).access_token, "unified-business-system-token-test");
});

test("callback state is one-use and denied authorization is recorded as cancelled", async () => {
  let stateHash;
  let failureCode;
  let claimed = false;
  const handler = createInstagramConnectionHandler({
    env: testEnvironment(),
    now,
    fetcher: async (input, init = {}) => {
      const url = String(input);
      const auth = authResponse(url);
      if (auth) return auth;
      if (url.endsWith("/rpc/create_instagram_oauth_attempt")) {
        stateHash = JSON.parse(init.body).p_state_hash;
        return jsonResponse("2026-10-23T16:10:00.000Z");
      }
      if (url.endsWith("/rpc/claim_instagram_oauth_attempt")) {
        assert.equal(JSON.parse(init.body).p_state_hash, stateHash);
        if (claimed) return jsonResponse([]);
        claimed = true;
        return jsonResponse([{ creator_user_id: ownerID, completion_surface: "ios" }]);
      }
      if (url.endsWith("/rpc/fail_instagram_oauth_attempt")) {
        failureCode = JSON.parse(init.body).p_failure_code;
        return jsonResponse(true);
      }
      throw new Error(`unexpected request: ${url}`);
    },
  });
  const attempt = await (await handler(apiRequest({ action: "start", surface: "ios" }))).json();
  stateHash = await instagramConnectionInternals.hashState(attempt.state);
  const deniedURL = callbackRequest({ code: null, state: attempt.state });
  const denied = new URL(deniedURL.url);
  denied.searchParams.set("error", "access_denied");
  denied.searchParams.set("error_reason", "user_denied");
  const deniedResponse = await handler(new Request(denied));
  assert.equal(new URL(deniedResponse.headers.get("location")).searchParams.get("result"), "cancelled");
  assert.equal(failureCode, "provider_denied");
  const replay = await handler(callbackRequest({ state: attempt.state }));
  assert.equal(new URL(replay.headers.get("location")).searchParams.get("result"), "failed");
});

test("malformed provider callback with a recoverable state fails the claimed attempt", async () => {
  let stateHash;
  let failureCode;
  let claimCount = 0;
  const handler = createInstagramConnectionHandler({
    env: testEnvironment(),
    now,
    fetcher: async (input, init = {}) => {
      const url = String(input);
      const auth = authResponse(url);
      if (auth) return auth;
      if (url.endsWith("/rpc/create_instagram_oauth_attempt")) {
        stateHash = JSON.parse(init.body).p_state_hash;
        return jsonResponse("2026-10-23T16:10:00.000Z");
      }
      if (url.endsWith("/rpc/claim_instagram_oauth_attempt")) {
        assert.equal(JSON.parse(init.body).p_state_hash, stateHash);
        claimCount += 1;
        return jsonResponse([{ creator_user_id: ownerID, completion_surface: "ios" }]);
      }
      if (url.endsWith("/rpc/fail_instagram_oauth_attempt")) {
        const payload = JSON.parse(init.body);
        assert.equal(payload.p_state_hash, stateHash);
        failureCode = payload.p_failure_code;
        return jsonResponse(true);
      }
      throw new Error(`unexpected request: ${url}`);
    },
  });

  const attempt = await (await handler(apiRequest({ action: "start", surface: "ios" }))).json();
  stateHash = await instagramConnectionInternals.hashState(attempt.state);
  const callbackURL = new URL(callbackRequest({ state: attempt.state }).url);
  callbackURL.searchParams.set("auth_type", "rerequest");
  const response = await handler(new Request(callbackURL));
  const location = new URL(response.headers.get("location"));

  assert.equal(response.status, 303);
  assert.equal(location.protocol, "com.join-cosign.ios:");
  assert.equal(location.searchParams.get("state"), attempt.state);
  assert.equal(location.searchParams.get("result"), "failed");
  assert.equal(location.searchParams.has("code"), false);
  assert.equal(claimCount, 1);
  assert.equal(failureCode, "token_exchange_failed");
});

test("malformed callback claim outage fails a still-pending attempt with a safe stage", async () => {
  let stateHash;
  let pendingFailure;
  let providerCalled = false;
  const handler = createInstagramConnectionHandler({
    env: testEnvironment(),
    now,
    fetcher: async (input, init = {}) => {
      const url = String(input);
      const auth = authResponse(url);
      if (auth) return auth;
      if (url.endsWith("/rpc/create_instagram_oauth_attempt")) {
        stateHash = JSON.parse(init.body).p_state_hash;
        return jsonResponse("2026-10-23T16:10:00.000Z");
      }
      if (url.endsWith("/rpc/claim_instagram_oauth_attempt")) {
        assert.equal(JSON.parse(init.body).p_state_hash, stateHash);
        throw new Error("claim backend unavailable before transition");
      }
      if (url.endsWith("/rpc/fail_instagram_oauth_claim_attempt")) {
        pendingFailure = JSON.parse(init.body);
        return jsonResponse(true);
      }
      if (url.includes("graph.facebook.com")) providerCalled = true;
      throw new Error(`unexpected request: ${url}`);
    },
  });

  const attempt = await (await handler(apiRequest({ action: "start", surface: "ios" }))).json();
  stateHash = await instagramConnectionInternals.hashState(attempt.state);
  const malformed = new URL(callbackRequest({ state: attempt.state }).url);
  malformed.searchParams.set("auth_type", "rerequest");
  const response = await handler(new Request(malformed));
  const location = new URL(response.headers.get("location"));

  assert.equal(response.status, 303);
  assert.equal(location.searchParams.get("state"), attempt.state);
  assert.equal(location.searchParams.get("result"), "failed");
  assert.deepEqual(pendingFailure, { p_state_hash: stateHash });
  assert.equal(providerCalled, false);
});

test("malformed callback empty claim receipt preserves an in-flight attempt", async () => {
  let stateHash;
  let pendingFailureCount = 0;
  let failedProcessingCount = 0;
  const handler = createInstagramConnectionHandler({
    env: testEnvironment(),
    now,
    fetcher: async (input, init = {}) => {
      const url = String(input);
      const auth = authResponse(url);
      if (auth) return auth;
      if (url.endsWith("/rpc/create_instagram_oauth_attempt")) {
        stateHash = JSON.parse(init.body).p_state_hash;
        return jsonResponse("2026-10-23T16:10:00.000Z");
      }
      if (url.endsWith("/rpc/claim_instagram_oauth_attempt")) {
        assert.equal(JSON.parse(init.body).p_state_hash, stateHash);
        return jsonResponse([]);
      }
      if (url.endsWith("/rpc/fail_instagram_oauth_claim_attempt")) {
        assert.deepEqual(JSON.parse(init.body), { p_state_hash: stateHash });
        pendingFailureCount += 1;
        // Another callback already owns processing; the SQL function is a no-op.
        return jsonResponse(false);
      }
      if (url.endsWith("/rpc/fail_instagram_oauth_attempt")) {
        failedProcessingCount += 1;
        return jsonResponse(true);
      }
      throw new Error(`unexpected request: ${url}`);
    },
  });

  const attempt = await (await handler(apiRequest({ action: "start", surface: "ios" }))).json();
  stateHash = await instagramConnectionInternals.hashState(attempt.state);
  const malformed = new URL(callbackRequest({ state: attempt.state }).url);
  malformed.searchParams.set("auth_type", "rerequest");
  const response = await handler(new Request(malformed));

  assert.equal(response.status, 303);
  assert.equal(new URL(response.headers.get("location")).searchParams.get("result"), "failed");
  assert.equal(pendingFailureCount, 1);
  assert.equal(failedProcessingCount, 0);
});

test("callback finalizes a claimed attempt when the claim receipt is malformed", async () => {
  let stateHash;
  let failureCode;
  const handler = createInstagramConnectionHandler({
    env: testEnvironment(),
    now,
    fetcher: async (input, init = {}) => {
      const url = String(input);
      const auth = authResponse(url);
      if (auth) return auth;
      if (url.endsWith("/rpc/create_instagram_oauth_attempt")) {
        stateHash = JSON.parse(init.body).p_state_hash;
        return jsonResponse("2026-10-23T16:10:00.000Z");
      }
      if (url.endsWith("/rpc/claim_instagram_oauth_attempt")) {
        assert.equal(JSON.parse(init.body).p_state_hash, stateHash);
        return jsonResponse([{ creator_user_id: ownerID, completion_surface: "unknown" }]);
      }
      if (url.endsWith("/rpc/fail_instagram_oauth_attempt")) {
        const payload = JSON.parse(init.body);
        assert.equal(payload.p_state_hash, stateHash);
        failureCode = payload.p_failure_code;
        return jsonResponse(true);
      }
      throw new Error(`unexpected request: ${url}`);
    },
  });

  const attempt = await (await handler(apiRequest({ action: "start", surface: "ios" }))).json();
  stateHash = await instagramConnectionInternals.hashState(attempt.state);
  const response = await handler(callbackRequest({ state: attempt.state }));
  const location = new URL(response.headers.get("location"));

  assert.equal(response.status, 303);
  assert.equal(location.protocol, "com.join-cosign.ios:");
  assert.equal(location.searchParams.get("result"), "failed");
  assert.equal(failureCode, "token_exchange_failed");
});

test("malformed callback replay cannot fail the successful callback's in-flight claim", async () => {
  let stateHash;
  let claimCount = 0;
  let failureCount = 0;
  let resolveTokenExchangeStarted;
  let releaseTokenExchange;
  let stored = false;
  const tokenExchangeStarted = new Promise((resolve) => {
    resolveTokenExchangeStarted = resolve;
  });
  const tokenExchange = new Promise((resolve) => {
    releaseTokenExchange = resolve;
  });
  const handler = createInstagramConnectionHandler({
    env: testEnvironment(),
    now,
    fetcher: async (input, init = {}) => {
      const url = String(input);
      const auth = authResponse(url);
      if (auth) return auth;
      if (url.endsWith("/rpc/create_instagram_oauth_attempt")) {
        stateHash = JSON.parse(init.body).p_state_hash;
        return jsonResponse("2026-10-23T16:10:00.000Z");
      }
      if (url.endsWith("/rpc/claim_instagram_oauth_attempt")) {
        assert.equal(JSON.parse(init.body).p_state_hash, stateHash);
        claimCount += 1;
        return claimCount === 1
          ? jsonResponse([{ creator_user_id: ownerID, completion_surface: "ios" }])
          : jsonResponse([]);
      }
      if (url.endsWith("/rpc/fail_instagram_oauth_attempt")) {
        failureCount += 1;
        return jsonResponse(true);
      }
      if (url.startsWith("https://graph.facebook.com/v27.0/oauth/access_token?")) {
        resolveTokenExchangeStarted();
        return tokenExchange;
      }
      if (url.startsWith("https://graph.facebook.com/v27.0/me?")) {
        return jsonResponse({ id: appScopedUserID, client_business_id: "17700000000000000" });
      }
      if (url.startsWith("https://graph.facebook.com/v27.0/me/assigned_instagram_accounts?")) {
        return jsonResponse({ data: [{ id: providerAccountID, username }] });
      }
      if (url.endsWith("/rpc/store_instagram_unified_oauth_connections")) {
        stored = true;
        return jsonResponse([{
          id: connectionID,
          platform: "instagram",
          display_handle: username,
          state: "connected",
        }]);
      }
      throw new Error(`unexpected request: ${url}`);
    },
  });

  const attempt = await (await handler(apiRequest({ action: "start", surface: "ios" }))).json();
  stateHash = await instagramConnectionInternals.hashState(attempt.state);
  const successfulCallback = handler(callbackRequest({ state: attempt.state }));
  await tokenExchangeStarted;

  const replayURL = new URL(callbackRequest({ state: attempt.state }).url);
  replayURL.searchParams.set("auth_type", "rerequest");
  const replay = await handler(new Request(replayURL));
  assert.equal(new URL(replay.headers.get("location")).searchParams.get("result"), "failed");
  assert.equal(failureCount, 0);

  releaseTokenExchange(jsonResponse({
    access_token: "unified-business-system-token-test",
    expires_in: 5_184_000,
  }));
  const completed = await successfulCallback;
  assert.equal(new URL(completed.headers.get("location")).searchParams.get("result"), "connected");
  assert.equal(stored, true);
  assert.equal(failureCount, 0);
});

test("callback does not fail an ambiguously claimed attempt when its receipt is lost", async () => {
  let stateHash;
  let failureCode;
  let pendingClaimFailureHash;
  const handler = createInstagramConnectionHandler({
    env: testEnvironment(),
    now,
    fetcher: async (input, init = {}) => {
      const url = String(input);
      const auth = authResponse(url);
      if (auth) return auth;
      if (url.endsWith("/rpc/create_instagram_oauth_attempt")) {
        stateHash = JSON.parse(init.body).p_state_hash;
        return jsonResponse("2026-10-23T16:10:00.000Z");
      }
      if (url.endsWith("/rpc/claim_instagram_oauth_attempt")) {
        assert.equal(JSON.parse(init.body).p_state_hash, stateHash);
        throw new Error("claim response lost after commit");
      }
      if (url.endsWith("/rpc/fail_instagram_oauth_claim_attempt")) {
        pendingClaimFailureHash = JSON.parse(init.body).p_state_hash;
        // The claim committed before its response was lost, so the pending-only
        // RPC is expected to be a no-op against the processing attempt.
        return jsonResponse(false);
      }
      if (url.endsWith("/rpc/fail_instagram_oauth_attempt")) {
        const payload = JSON.parse(init.body);
        assert.equal(payload.p_state_hash, stateHash);
        failureCode = payload.p_failure_code;
        return jsonResponse(true);
      }
      throw new Error(`unexpected request: ${url}`);
    },
  });

  const attempt = await (await handler(apiRequest({ action: "start", surface: "ios" }))).json();
  stateHash = await instagramConnectionInternals.hashState(attempt.state);
  const response = await handler(callbackRequest({ state: attempt.state }));

  assert.equal(response.status, 303);
  assert.equal(new URL(response.headers.get("location")).searchParams.get("result"), "failed");
  assert.equal(pendingClaimFailureHash, stateHash);
  assert.equal(failureCode, undefined);
});

test("callback claim RPC failure closes a still-pending attempt with a safe stage", async () => {
  let stateHash;
  let failurePayload;
  let providerCalled = false;
  const handler = createInstagramConnectionHandler({
    env: testEnvironment(),
    now,
    fetcher: async (input, init = {}) => {
      const url = String(input);
      const auth = authResponse(url);
      if (auth) return auth;
      if (url.endsWith("/rpc/create_instagram_oauth_attempt")) {
        stateHash = JSON.parse(init.body).p_state_hash;
        return jsonResponse("2026-10-23T16:10:00.000Z");
      }
      if (url.endsWith("/rpc/claim_instagram_oauth_attempt")) {
        assert.equal(JSON.parse(init.body).p_state_hash, stateHash);
        throw new Error("claim backend unavailable before transition");
      }
      if (url.endsWith("/rpc/fail_instagram_oauth_claim_attempt")) {
        failurePayload = JSON.parse(init.body);
        return jsonResponse(true);
      }
      if (url.includes("graph.facebook.com")) providerCalled = true;
      throw new Error(`unexpected request: ${url}`);
    },
  });

  const attempt = await (await handler(apiRequest({ action: "start", surface: "ios" }))).json();
  stateHash = await instagramConnectionInternals.hashState(attempt.state);
  const response = await handler(callbackRequest({ state: attempt.state }));
  const location = new URL(response.headers.get("location"));

  assert.equal(response.status, 303);
  assert.equal(location.protocol, "com.join-cosign.ios:");
  assert.equal(location.searchParams.get("state"), attempt.state);
  assert.equal(location.searchParams.get("result"), "failed");
  assert.deepEqual(failurePayload, { p_state_hash: stateHash });
  assert.equal(providerCalled, false);
});

test("provider access gate changes during OAuth finalize the pending app attempt", async () => {
  const env = testEnvironment();
  let stateHash;
  let failureCode;
  const handler = createInstagramConnectionHandler({
    env,
    now,
    fetcher: async (input, init = {}) => {
      const url = String(input);
      const auth = authResponse(url);
      if (auth) return auth;
      if (url.endsWith("/rpc/create_instagram_oauth_attempt")) {
        stateHash = JSON.parse(init.body).p_state_hash;
        return jsonResponse("2026-10-23T16:10:00.000Z");
      }
      if (url.endsWith("/rpc/claim_instagram_oauth_attempt")) {
        assert.equal(JSON.parse(init.body).p_state_hash, stateHash);
        return jsonResponse([{ creator_user_id: ownerID, completion_surface: "ios" }]);
      }
      if (url.endsWith("/rpc/fail_instagram_oauth_attempt")) {
        const payload = JSON.parse(init.body);
        assert.equal(payload.p_state_hash, stateHash);
        failureCode = payload.p_failure_code;
        return jsonResponse(true);
      }
      throw new Error(`unexpected request: ${url}`);
    },
  });

  const attempt = await (await handler(apiRequest({ action: "start", surface: "ios" }))).json();
  stateHash = await instagramConnectionInternals.hashState(attempt.state);
  env.COSIGN_INSTAGRAM_ENABLED = "false";
  env.COSIGN_INSTAGRAM_ADVANCED_ACCESS_APPROVED = "false";
  env.COSIGN_INSTAGRAM_STANDARD_ACCESS_TEST_APPROVED = "false";
  const response = await handler(callbackRequest({ state: attempt.state }));
  const location = new URL(response.headers.get("location"));

  assert.equal(response.status, 303);
  assert.equal(location.protocol, "com.join-cosign.ios:");
  assert.equal(location.searchParams.get("state"), attempt.state);
  assert.equal(location.searchParams.get("result"), "failed");
  assert.equal(failureCode, "token_exchange_failed");
});

test("disconnect clears the owner-bound Cosign connection without calling Meta", async () => {
  const calls = [];
  const handler = createInstagramConnectionHandler({
    env: testEnvironment({ COSIGN_INSTAGRAM_ENABLED: "false" }),
    fetcher: async (input, init = {}) => {
      const url = String(input);
      calls.push({ url, init });
      const auth = authResponse(url);
      if (auth) return auth;
      if (url.endsWith("/rpc/disconnect_instagram_oauth_connection")) {
        assert.deepEqual(JSON.parse(init.body), {
          p_creator_user_id: ownerID,
          p_connection_id: connectionID,
        });
        return jsonResponse({ id: connectionID, state: "disconnected" });
      }
      throw new Error(`unexpected request: ${url}`);
    },
  });

  const response = await handler(apiRequest({
    action: "disconnect", connection_id: connectionID,
  }));
  const body = await response.json();

  assert.equal(response.status, 200);
  assert.deepEqual(body, {
    ok: true,
    connection: { id: connectionID, state: "disconnected" },
    provider_revocation: "user_action_required",
  });
  assert.equal(calls.length, 2);
  assert.equal(calls.some(({ url }) => url.includes("graph.facebook.com")), false);
});

async function signedRequest(userID, secret = appSecret) {
  const payload = Buffer.from(JSON.stringify({
    algorithm: "HMAC-SHA256",
    user_id: userID,
  })).toString("base64url");
  const key = await crypto.subtle.importKey(
    "raw", new TextEncoder().encode(secret), { name: "HMAC", hash: "SHA-256" }, false, ["sign"],
  );
  const signature = Buffer.from(await crypto.subtle.sign(
    "HMAC", key, new TextEncoder().encode(payload),
  )).toString("base64url");
  return `${signature}.${payload}`;
}

test("Meta deauthorization verifies the provider signature before revoking by app-scoped ID", async () => {
  const revocations = [];
  const callbackHashes = new Set();
  const handler = createInstagramConnectionHandler({
    env: testEnvironment({ COSIGN_INSTAGRAM_ENABLED: "false" }),
    fetcher: async (input, init = {}) => {
      const url = String(input);
      if (url.endsWith("/rpc/revoke_instagram_oauth_connections")) {
        const parameters = JSON.parse(init.body);
        revocations.push(parameters);
        if (callbackHashes.has(parameters.p_callback_hash)) return jsonResponse(0);
        callbackHashes.add(parameters.p_callback_hash);
        return jsonResponse(1);
      }
      throw new Error(`unexpected request: ${url}`);
    },
  });
  const validSignature = await signedRequest(appScopedUserID);
  const valid = await handler(new Request(
    "https://project.supabase.co/functions/v1/instagram-connection/deauthorize",
    {
      method: "POST",
      headers: { "Content-Type": "application/x-www-form-urlencoded" },
      body: new URLSearchParams({ signed_request: validSignature }),
    },
  ));
  assert.equal(valid.status, 200);
  assert.deepEqual(await valid.json(), { ok: true });
  assert.deepEqual(revocations[0], {
    p_callback_hash: await instagramConnectionInternals.hashState(validSignature),
    p_app_scoped_user_id: appScopedUserID,
  });
  const replay = await handler(new Request(
    "https://project.supabase.co/functions/v1/instagram-connection/deauthorize",
    {
      method: "POST",
      headers: { "Content-Type": "application/x-www-form-urlencoded" },
      body: new URLSearchParams({ signed_request: validSignature }),
    },
  ));
  assert.equal(replay.status, 200);
  assert.equal(revocations.length, 2);
  assert.equal(callbackHashes.size, 1);

  const parts = validSignature.split(".");
  parts[0] = `${parts[0][0] === "A" ? "B" : "A"}${parts[0].slice(1)}`;
  const forged = await handler(new Request(
    "https://project.supabase.co/functions/v1/instagram-connection/deauthorize",
    {
      method: "POST",
      headers: { "Content-Type": "application/x-www-form-urlencoded" },
      body: new URLSearchParams({ signed_request: parts.join(".") }),
    },
  ));
  assert.equal(forged.status, 401);
  assert.equal(revocations.length, 2);
});

test("Meta deauthorization body is bounded while streaming", async () => {
  const handler = createInstagramConnectionHandler({
    env: testEnvironment(),
    fetcher: async () => {
      throw new Error("oversized request must not reach Supabase");
    },
  });
  const oversized = "x".repeat(9000);
  const response = await handler(new Request(
    "https://project.supabase.co/functions/v1/instagram-connection/deauthorize",
    {
      method: "POST",
      headers: { "Content-Type": "application/x-www-form-urlencoded" },
      body: new URLSearchParams({ signed_request: oversized }),
    },
  ));
  assert.equal(response.status, 413);
});

test("Meta data deletion verifies signed requests and returns a stable opaque status receipt", async () => {
  const callbacks = [];
  const completedHashes = new Set();
  const handler = createInstagramConnectionHandler({
    env: testEnvironment({ COSIGN_INSTAGRAM_ENABLED: "false" }),
    fetcher: async (input, init = {}) => {
      const url = String(input);
      if (url.endsWith("/rpc/complete_instagram_data_deletion")) {
        const parameters = JSON.parse(init.body);
        callbacks.push(parameters);
        completedHashes.add(parameters.p_callback_hash);
        return jsonResponse({ status: "completed" });
      }
      throw new Error(`unexpected request: ${url}`);
    },
  });
  const rawSignedRequest = await signedRequest(appScopedUserID);
  const request = () => new Request(
    "https://project.supabase.co/functions/v1/instagram-connection/data-deletion",
    {
      method: "POST",
      headers: { "Content-Type": "application/x-www-form-urlencoded" },
      body: new URLSearchParams({ signed_request: rawSignedRequest }),
    },
  );

  const first = await handler(request());
  const firstBody = await first.json();
  assert.equal(first.status, 200);
  assert.deepEqual(Object.keys(firstBody).sort(), ["confirmation_code", "url"]);
  assert.match(firstBody.confirmation_code, /^[0-9a-f]{64}$/);
  const statusURL = new URL(firstBody.url);
  assert.equal(statusURL.pathname,
    "/functions/v1/instagram-connection/data-deletion/status");
  assert.equal(statusURL.searchParams.get("confirmation_code"), firstBody.confirmation_code);
  assert.equal(firstBody.url.includes(appScopedUserID), false);
  assert.deepEqual(callbacks[0], {
    p_callback_hash: await instagramConnectionInternals.hashState(rawSignedRequest),
    p_confirmation_code_hash: await instagramConnectionInternals.hashState(firstBody.confirmation_code),
    p_app_scoped_user_id: appScopedUserID,
  });

  const replay = await handler(request());
  assert.equal(replay.status, 200);
  assert.deepEqual(await replay.json(), firstBody);
  assert.equal(callbacks.length, 2);
  assert.equal(completedHashes.size, 1);

  const forgedParts = rawSignedRequest.split(".");
  forgedParts[0] = `${forgedParts[0][0] === "A" ? "B" : "A"}${forgedParts[0].slice(1)}`;
  const forged = await handler(new Request(
    "https://project.supabase.co/functions/v1/instagram-connection/data-deletion",
    {
      method: "POST",
      headers: { "Content-Type": "application/x-www-form-urlencoded" },
      body: new URLSearchParams({ signed_request: forgedParts.join(".") }),
    },
  ));
  assert.equal(forged.status, 401);
  assert.equal(callbacks.length, 2);
});

test("Meta data deletion status checks only a hashed confirmation code and exposes no identity", async () => {
  const confirmationCode = "a".repeat(64);
  let statusHash;
  const handler = createInstagramConnectionHandler({
    env: testEnvironment(),
    fetcher: async (input, init = {}) => {
      const url = String(input);
      if (url.endsWith("/rpc/get_instagram_data_deletion_status")) {
        statusHash = JSON.parse(init.body).p_confirmation_code_hash;
        return jsonResponse("completed");
      }
      throw new Error(`unexpected request: ${url}`);
    },
  });
  const response = await handler(new Request(
    `https://project.supabase.co/functions/v1/instagram-connection/data-deletion/status?confirmation_code=${confirmationCode}`,
  ));
  const markup = await response.text();
  assert.equal(response.status, 200);
  assert.equal(statusHash, await instagramConnectionInternals.hashState(confirmationCode));
  assert.match(response.headers.get("cache-control"), /no-store/);
  assert.match(response.headers.get("referrer-policy"), /no-referrer/);
  assert.match(markup, /The Instagram account data connected to Cosign has been removed\./);
  assert.equal(markup.includes(appScopedUserID), false);

  let called = false;
  const missing = createInstagramConnectionHandler({
    env: testEnvironment(),
    fetcher: async () => {
      called = true;
      return jsonResponse(null);
    },
  });
  const malformed = await missing(new Request(
    "https://project.supabase.co/functions/v1/instagram-connection/data-deletion/status?confirmation_code=short",
  ));
  assert.equal(malformed.status, 400);
  assert.equal(called, false);
});

test("Meta data deletion callback rejects duplicate and extra form fields", async () => {
  let called = false;
  const handler = createInstagramConnectionHandler({
    env: testEnvironment(),
    fetcher: async () => {
      called = true;
      throw new Error("invalid callback must not call Supabase");
    },
  });
  const signed = await signedRequest(appScopedUserID);
  for (const body of [
    `signed_request=${encodeURIComponent(signed)}&signed_request=${encodeURIComponent(signed)}`,
    `signed_request=${encodeURIComponent(signed)}&unexpected=value`,
  ]) {
    const response = await handler(new Request(
      "https://project.supabase.co/functions/v1/instagram-connection/data-deletion",
      {
        method: "POST",
        headers: { "Content-Type": "application/x-www-form-urlencoded" },
        body,
      },
    ));
    assert.equal(response.status, 400);
  }
  assert.equal(called, false);
});
