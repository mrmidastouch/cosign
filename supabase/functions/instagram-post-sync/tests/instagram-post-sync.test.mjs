import assert from "node:assert/strict";
import test from "node:test";
import {
  createInstagramPostSyncHandler,
  instagramPostSyncInternals,
} from "../../_shared/instagram-post-sync.mjs";
import { instagramPerformanceInternals } from "../../_shared/instagram-performance.mjs";

const ownerID = "11111111-1111-4111-8111-111111111111";
const connectionID = "22222222-2222-4222-8222-222222222222";
const dealID = "44444444-4444-4444-8444-444444444444";
const leaseID = "33333333-3333-4333-8333-333333333333";
const providerAccountID = "1234567890";
const appScopedUserID = "9876543210";
const tokenKey = btoa(String.fromCharCode(...new Uint8Array(32).fill(7)));

function env(overrides = {}) {
  return {
    COSIGN_INSTAGRAM_ENABLED: "true",
    COSIGN_INSTAGRAM_ADVANCED_ACCESS_APPROVED: "true",
    COSIGN_INSTAGRAM_POST_SYNC_ENABLED: "true",
    COSIGN_INSTAGRAM_TOKEN_ENCRYPTION_KEY: tokenKey,
    SUPABASE_URL: "https://staging-project.supabase.co",
    SUPABASE_PUBLISHABLE_KEY: "publishable-test-key",
    SUPABASE_SERVICE_ROLE_KEY: "service-role-test-key",
    ...overrides,
  };
}

function syncRequest(body = { action: "refresh", deal_id: dealID, connection_id: connectionID }) {
  return new Request("https://staging-project.supabase.co/functions/v1/instagram-post-sync", {
    method: "POST",
    headers: { authorization: "Bearer owner-session-token", "content-type": "application/json" },
    body: JSON.stringify(body),
  });
}

function mediaRow(id, permalinkSuffix, timestamp = "2026-11-17T15:30:00.000Z") {
  return {
    id,
    media_type: "VIDEO",
    permalink: `https://www.instagram.com/reel/${permalinkSuffix}/`,
    timestamp,
  };
}

test("Instagram media feed rejects untrusted or malformed provider links", () => {
  assert.throws(() => instagramPostSyncInternals.parseMediaPage({
    data: [{ ...mediaRow("1", "abc"), id: "provider-id-not-numeric" }],
  }), /provider_error/);
  assert.throws(() => instagramPostSyncInternals.parseMediaPage({
    data: [{ ...mediaRow("1", "abc"), permalink: "https://attacker.example/reel/abc/" }],
  }), /provider_error/);
  assert.throws(() => instagramPostSyncInternals.parseMediaPage({
    data: [{ ...mediaRow("1", "abc"), timestamp: "yesterday" }],
  }), /provider_error/);
});

test("Instagram feed refresh stores only provider-verified recent media for the signed-in owner", async () => {
  const configuration = instagramPerformanceInternals.configuration(env());
  const bundle = {
    access_token: "verified-instagram-token-value",
    app_scoped_user_id: appScopedUserID,
    scopes: ["instagram_basic"],
  };
  const encrypted = await instagramPerformanceInternals.encryptTokenBundle(
    configuration, ownerID, providerAccountID, bundle
  );
  const saved = [];
  const calls = [];
  const handler = createInstagramPostSyncHandler({
    env: env(),
    now: () => new Date("2026-11-18T12:00:00.000Z"),
    fetcher: async (input, options = {}) => {
      const url = String(input);
      calls.push({ url, options });
      if (url === `${configuration.supabaseURL}/auth/v1/user`) {
        return Response.json({ id: ownerID });
      }
      if (url === `${configuration.supabaseURL}/rest/v1/rpc/begin_instagram_sync_lease`) {
        const payload = JSON.parse(options.body);
        assert.equal(payload.p_creator_user_id, ownerID);
        assert.equal(payload.p_connection_id, connectionID);
        assert.equal(payload.p_deal_id, dealID);
        assert.equal(payload.p_sync_kind, "campaign");
        return Response.json({
          status: "ready",
          lease_id: leaseID,
          provider_account_id: providerAccountID,
          app_scoped_user_id: appScopedUserID,
          granted_scopes: ["instagram_basic"],
          encrypted_tokens: encrypted.encrypted_tokens,
          nonce: encrypted.nonce,
          access_expires_at: "2027-01-01T00:00:00.000Z",
        });
      }
      if (url.startsWith(`https://graph.facebook.com/v27.0/${providerAccountID}/media?`)) {
        const query = new URL(url).searchParams;
        assert.equal(query.get("fields"), "id,media_type,permalink,timestamp");
        assert.equal(query.get("limit"), "50");
        assert.equal(query.get("access_token"), bundle.access_token);
        return Response.json({ data: [mediaRow("246810", "C0s1gnFeedPost")] });
      }
      if (url === `${configuration.supabaseURL}/rest/v1/rpc/finish_instagram_campaign_sync_lease`) {
        const payload = JSON.parse(options.body);
        assert.equal(payload.p_creator_user_id, ownerID);
        assert.equal(payload.p_connection_id, connectionID);
        assert.equal(payload.p_lease_id, leaseID);
        assert.equal(payload.p_coverage, "ready");
        saved.push(...payload.p_media);
        return Response.json(true);
      }
      throw new Error(`unexpected_request:${url}`);
    },
  });

  const response = await handler(syncRequest());
  assert.equal(response.status, 200);
  assert.deepEqual(await response.json(), {
    ok: true,
    platform: "instagram",
    post_count: 1,
    coverage: "ready",
    refreshed_at: "2026-11-18T12:00:00.000Z",
  });
  assert.deepEqual(saved, [{
    content_id: "246810",
    content_url: "https://www.instagram.com/reel/C0s1gnFeedPost/",
    content_created_at: "2026-11-17T15:30:00.000Z",
    media_type: "VIDEO",
  }]);
  assert.equal(calls.some(({ url }) => url.includes("https://www.instagram.com")), false);
});

test("Instagram refresh refuses a connection not selected for the requested deal", async () => {
  const configuration = instagramPerformanceInternals.configuration(env());
  let providerCalled = false;
  let receivedDealID;
  const handler = createInstagramPostSyncHandler({
    env: env(),
    fetcher: async (input, options = {}) => {
      const url = String(input);
      if (url === `${configuration.supabaseURL}/auth/v1/user`) {
        return Response.json({ id: ownerID });
      }
      if (url === `${configuration.supabaseURL}/rest/v1/rpc/begin_instagram_sync_lease`) {
        const payload = JSON.parse(options.body);
        receivedDealID = payload.p_deal_id;
        assert.equal(payload.p_creator_user_id, ownerID);
        assert.equal(payload.p_connection_id, connectionID);
        return Response.json({ status: "connection_unavailable" });
      }
      if (url.startsWith("https://graph.facebook.com/")) providerCalled = true;
      throw new Error(`unexpected_request:${url}`);
    },
  });

  const response = await handler(syncRequest());

  assert.equal(response.status, 404);
  assert.deepEqual(await response.json(), { error: "connection_unavailable" });
  assert.equal(receivedDealID, dealID);
  assert.equal(providerCalled, false);
});

test("near-expiry BISU media token requests reconnect without attempting token refresh", async () => {
  const configuration = instagramPerformanceInternals.configuration(env());
  const encrypted = await instagramPerformanceInternals.encryptTokenBundle(
    configuration,
    ownerID,
    providerAccountID,
    {
      access_token: "verified-instagram-token-value",
      app_scoped_user_id: appScopedUserID,
      scopes: ["instagram_basic"],
    },
  );
  const calls = [];
  const handler = createInstagramPostSyncHandler({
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
          app_scoped_user_id: appScopedUserID,
          granted_scopes: ["instagram_basic"],
          encrypted_tokens: encrypted.encrypted_tokens,
          nonce: encrypted.nonce,
          access_expires_at: "2026-11-18T13:00:00.000Z",
        });
      }
      if (url === `${configuration.supabaseURL}/rest/v1/rpc/fail_instagram_sync_lease`) {
        const body = JSON.parse(options.body);
        assert.equal(body.p_creator_user_id, ownerID);
        assert.equal(body.p_connection_id, connectionID);
        assert.equal(body.p_lease_id, leaseID);
        assert.equal(body.p_failure_code, "token_expired");
        return Response.json(true);
      }
      throw new Error(`unexpected_request:${url}`);
    },
  });

  const response = await handler(syncRequest());
  assert.equal(response.status, 502);
  assert.deepEqual(await response.json(), { error: "reconnect_instagram" });
  assert.equal(calls.some(({ url }) => url.startsWith("https://graph.facebook.com/")), false);
});

test("Instagram feed refresh remains fail-closed when the Staging sync switch is off", async () => {
  let requestCount = 0;
  const handler = createInstagramPostSyncHandler({
    env: env({ COSIGN_INSTAGRAM_POST_SYNC_ENABLED: "false" }),
    fetcher: async () => {
      requestCount += 1;
      throw new Error("should_not_call_backend");
    },
  });

  const response = await handler(syncRequest());
  assert.equal(response.status, 503);
  assert.deepEqual(await response.json(), { error: "provider_not_configured" });
  assert.equal(requestCount, 0);
});

test("Instagram campaign sync fences completion and provider failures to its exact lease", async (t) => {
  const config = instagramPerformanceInternals.configuration(env());
  const encrypted = await instagramPerformanceInternals.encryptTokenBundle(
    config, ownerID, providerAccountID, {
      access_token: "synthetic-instagram-access-token",
      app_scoped_user_id: appScopedUserID,
      scopes: ["instagram_basic"],
    },
  );
  const scope = {
    p_creator_user_id: ownerID,
    p_connection_id: connectionID,
    p_sync_kind: "campaign",
  };
  const retry = "instagram_posts_unavailable";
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
  ];

  for (const fixture of cases) {
    await t.test(fixture.name, async () => {
      const calls = [];
      const payloads = {};
      const handler = createInstagramPostSyncHandler({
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
              app_scoped_user_id: appScopedUserID,
              granted_scopes: ["instagram_basic"],
              ...encrypted,
              access_expires_at: "2027-01-01T00:00:00.000Z",
            });
          }
          if (url.hostname === "graph.facebook.com") {
            calls.push("graph");
            return fixture.graphError
              ? Response.json({ error: fixture.graphError }, { status: fixture.graphStatus ?? 400 })
              : Response.json({ data: [] });
          }
          if (url.pathname.endsWith("/finish_instagram_campaign_sync_lease")) {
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
      const response = await handler(syncRequest());
      assert.equal(response.status, fixture.status);
      if (fixture.error) assert.deepEqual(await response.json(), { error: fixture.error });
      assert.deepEqual(calls, fixture.calls);
      assert.deepEqual(payloads.begin, { ...scope, p_deal_id: dealID });
      if (calls.includes("finish")) {
        assert.equal(payloads.finish.p_lease_id, leaseID);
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
