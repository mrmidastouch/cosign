import assert from "node:assert/strict";
import test from "node:test";
import {
  createInstagramPerformanceHandler,
  instagramPerformanceInternals,
} from "../../_shared/instagram-performance.mjs";

const ownerID = "11111111-1111-4111-8111-111111111111";
const connectionID = "22222222-2222-4222-8222-222222222222";
const leaseID = "33333333-3333-4333-8333-333333333333";
const providerAccountID = "17841400000000001";
const integrationUserID = "17841400000000002";
const tokenKey = btoa(String.fromCharCode(...new Uint8Array(32).fill(8)));

function env(overrides = {}) {
  return {
    COSIGN_INSTAGRAM_ENABLED: "true",
    COSIGN_INSTAGRAM_STANDARD_ACCESS_TEST_APPROVED: "true",
    COSIGN_INSTAGRAM_TOKEN_ENCRYPTION_KEY: tokenKey,
    SUPABASE_URL: "https://staging-project.supabase.co",
    SUPABASE_PUBLISHABLE_KEY: "publishable-test-key",
    SUPABASE_SERVICE_ROLE_KEY: "service-role-test-key",
    ...overrides,
  };
}

test("Unified Login profile refresh reads the selected Graph API account with basic scope only", async () => {
  const config = instagramPerformanceInternals.configuration(env());
  const encrypted = await instagramPerformanceInternals.encryptTokenBundle(
    config,
    ownerID,
    providerAccountID,
    {
      access_token: "business-system-user-token-test",
      app_scoped_user_id: integrationUserID,
      client_business_id: "17841400000000003",
      config_id: "123456789012345",
      scopes: ["instagram_basic"],
    },
  );
  const calls = [];
  const handler = createInstagramPerformanceHandler({
    env: env(),
    now: () => new Date("2026-11-18T12:00:00.000Z"),
    fetcher: async (input, options = {}) => {
      const url = String(input);
      calls.push({ url, options });
      if (url === `${config.supabaseURL}/auth/v1/user`) {
        return Response.json({ id: ownerID });
      }
      if (url === `${config.supabaseURL}/rest/v1/rpc/begin_instagram_sync_lease`) {
        return Response.json({
          status: "ready",
          lease_id: leaseID,
          provider_account_id: providerAccountID,
          app_scoped_user_id: integrationUserID,
          granted_scopes: ["instagram_basic"],
          encrypted_tokens: encrypted.encrypted_tokens,
          nonce: encrypted.nonce,
          access_expires_at: "2027-01-01T00:00:00.000Z",
        });
      }
      if (url.startsWith(`https://graph.facebook.com/v27.0/${providerAccountID}?`)) {
        const query = new URL(url).searchParams;
        assert.equal(query.get("fields"), "id,username,followers_count,media_count");
        assert.equal(query.get("access_token"), "business-system-user-token-test");
        return Response.json({
          id: providerAccountID,
          username: "cosign_creator",
          followers_count: 1234,
          media_count: 87,
        });
      }
      if (url === `${config.supabaseURL}/rest/v1/rpc/finish_instagram_performance_sync_lease`) {
        const body = JSON.parse(options.body);
        assert.equal(body.p_creator_user_id, ownerID);
        assert.equal(body.p_connection_id, connectionID);
        assert.equal(body.p_follower_count, 1234);
        assert.equal(body.p_media_count, 87);
        return Response.json(true);
      }
      throw new Error(`unexpected_request:${url}`);
    },
  });
  const response = await handler(new Request(
    `${config.supabaseURL}/functions/v1/instagram-performance`,
    {
      method: "POST",
      headers: { authorization: "Bearer creator-session", "content-type": "application/json" },
      body: JSON.stringify({ action: "refresh", connection_id: connectionID }),
    },
  ));
  assert.equal(response.status, 200);
  assert.equal((await response.json()).follower_count, 1234);
  assert.ok(calls.some(({ url }) => url.startsWith("https://graph.facebook.com/v27.0/")));
  assert.equal(calls.some(({ url }) => url.includes("graph.instagram.com")), false);
});

test("near-expiry BISU profile token requests reconnect without attempting token refresh", async () => {
  const configuration = instagramPerformanceInternals.configuration(env());
  const encrypted = await instagramPerformanceInternals.encryptTokenBundle(
    configuration,
    ownerID,
    providerAccountID,
    {
      access_token: "business-system-user-token-test",
      app_scoped_user_id: integrationUserID,
      client_business_id: "17841400000000003",
      config_id: "123456789012345",
      scopes: ["instagram_basic"],
    },
  );
  const calls = [];
  const handler = createInstagramPerformanceHandler({
    env: env(),
    now: () => new Date("2026-11-18T12:00:00.000Z"),
    fetcher: async (input, options = {}) => {
      const url = String(input);
      calls.push({ url, options });
      if (url === `${configuration.supabaseURL}/auth/v1/user`) {
        return Response.json({ id: ownerID });
      }
      if (url === `${configuration.supabaseURL}/rest/v1/rpc/begin_instagram_sync_lease`) {
        return Response.json({
          status: "ready",
          lease_id: leaseID,
          provider_account_id: providerAccountID,
          app_scoped_user_id: integrationUserID,
          granted_scopes: ["instagram_basic"],
          encrypted_tokens: encrypted.encrypted_tokens,
          nonce: encrypted.nonce,
          access_expires_at: "2026-11-18T13:00:00.000Z",
        });
      }
      if (url === `${configuration.supabaseURL}/rest/v1/rpc/fail_instagram_sync_lease`) {
        assert.equal(JSON.parse(options.body).p_failure_code, "token_expired");
        return Response.json(true);
      }
      throw new Error(`unexpected_request:${url}`);
    },
  });

  const response = await handler(new Request(
    `${configuration.supabaseURL}/functions/v1/instagram-performance`,
    {
      method: "POST",
      headers: { authorization: "Bearer creator-session", "content-type": "application/json" },
      body: JSON.stringify({ action: "refresh", connection_id: connectionID }),
    },
  ));
  assert.equal(response.status, 502);
  assert.deepEqual(await response.json(), { error: "reconnect_instagram" });
  assert.equal(calls.some(({ url }) => url.startsWith("https://graph.facebook.com/")), false);
});

test("Instagram performance sync fences completion and provider failures to its exact lease", async (t) => {
  const config = instagramPerformanceInternals.configuration(env());
  const encrypted = await instagramPerformanceInternals.encryptTokenBundle(
    config, ownerID, providerAccountID, {
      access_token: "synthetic-instagram-access-token",
      app_scoped_user_id: integrationUserID,
      scopes: ["instagram_basic"],
    },
  );
  const scope = {
    p_creator_user_id: ownerID,
    p_connection_id: connectionID,
    p_sync_kind: "performance",
  };
  const retry = "instagram_metrics_unavailable";
  const cases = [
    { name: "stale finish", finish: false, status: 409, error: "connection_unavailable", calls: ["graph", "finish"] },
    { name: "stale failure", graphError: { code: 190 }, failureCode: "token_expired", failure: false,
      status: 409, error: "connection_unavailable", calls: ["graph", "fail"] },
    { name: "invalid lease", lease: "malformed", status: 502, error: retry, calls: [] },
    { name: "missing lease", lease: null, status: 502, error: retry, calls: [] },
    { name: "invalid parameter", graphError: { code: 100 }, failureCode: "provider_error",
      status: 502, error: retry, calls: ["graph", "fail"] },
    { name: "transient permission error", graphError: { code: 10, is_transient: true }, failureCode: "provider_error",
      status: 502, error: retry, calls: ["graph", "fail"] },
    { name: "rate-limited token error", graphError: { code: 190 }, graphStatus: 429, failureCode: "provider_error",
      status: 502, error: retry, calls: ["graph", "fail"] },
    { name: "server-side permission error", graphError: { code: 200 }, graphStatus: 503, failureCode: "provider_error",
      status: 502, error: retry, calls: ["graph", "fail"] },
    { name: "confirmed token expiry", graphError: { code: 102 }, failureCode: "token_expired",
      status: 502, error: "reconnect_instagram", calls: ["graph", "fail"] },
    { name: "confirmed revoked permission", graphError: { code: 299 }, failureCode: "permission_revoked",
      status: 502, error: "reconnect_instagram", calls: ["graph", "fail"] },
    { name: "failed error persistence", graphError: { code: 190 }, failureCode: "token_expired", failureStatus: 503,
      status: 502, error: retry, calls: ["graph", "fail"] },
    { name: "daily evidence off", enabled: false, status: 200, calls: ["graph", "finish"] },
    { name: "daily evidence on", enabled: true, status: 200, calls: ["graph", "finish"] },
  ];

  for (const fixture of cases) {
    await t.test(fixture.name, async () => {
      const calls = [];
      const payloads = {};
      const handler = createInstagramPerformanceHandler({
        env: env({ COSIGN_DAILY_QUEST_METRIC_EVIDENCE_ENABLED: String(fixture.enabled ?? false) }),
        now: () => new Date("2026-11-18T12:00:00.000Z"),
        fetcher: async (input, options) => {
          const url = new URL(input);
          if (url.pathname === "/auth/v1/user") return Response.json({ id: ownerID });
          if (url.pathname.endsWith("/begin_instagram_sync_lease")) {
            payloads.begin = JSON.parse(options.body);
            return Response.json({
              status: "ready",
              lease_id: Object.hasOwn(fixture, "lease") ? fixture.lease ?? undefined : leaseID,
              provider_account_id: providerAccountID,
              app_scoped_user_id: integrationUserID,
              granted_scopes: ["instagram_basic"],
              ...encrypted,
              access_expires_at: "2027-01-01T00:00:00.000Z",
            });
          }
          if (url.hostname === "graph.facebook.com") {
            calls.push("graph");
            return fixture.graphError
              ? Response.json({ error: fixture.graphError }, { status: fixture.graphStatus ?? 400 })
              : Response.json({ id: providerAccountID, followers_count: 2, media_count: 1 });
          }
          if (url.pathname.endsWith("/finish_instagram_performance_sync_lease")) {
            calls.push("finish");
            payloads.finish = JSON.parse(options.body);
            return Response.json(fixture.finish ?? true);
          }
          if (url.pathname.endsWith("/fail_instagram_sync_lease")) {
            calls.push("fail");
            payloads.fail = JSON.parse(options.body);
            return Response.json(fixture.failure ?? true, { status: fixture.failureStatus ?? 200 });
          }
          calls.push("unexpected");
          throw new Error(`unexpected_request:${url.pathname}`);
        },
      });
      const response = await handler(new Request(`${config.supabaseURL}/functions/v1/instagram-performance`, {
        method: "POST",
        headers: { authorization: "Bearer creator-session", "content-type": "application/json" },
        body: JSON.stringify({ action: "refresh", connection_id: connectionID }),
      }));
      assert.equal(response.status, fixture.status);
      if (fixture.error) assert.deepEqual(await response.json(), { error: fixture.error });
      assert.deepEqual(calls, fixture.calls);
      assert.deepEqual(payloads.begin, { ...scope, p_deal_id: null });
      if (calls.includes("finish")) {
        assert.equal(payloads.finish.p_lease_id, leaseID);
        assert.equal(payloads.finish.p_record_daily_evidence, fixture.enabled ?? false);
      }
      if (calls.includes("fail")) {
        assert.deepEqual(payloads.fail, {
          ...scope,
          p_lease_id: leaseID,
          p_failure_code: fixture.failureCode,
        });
      }
    });
  }
});
