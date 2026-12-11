import test from "node:test";
import assert from "node:assert/strict";
import {
  createYouTubePerformanceHandler,
  youtubePerformanceInternals,
} from "../../_shared/youtube-performance.mjs";
import { youtubeConnectionInternals } from "../../_shared/youtube-connection.mjs";

const headers = [
  "video",
  "views",
  "likes",
  "comments",
  "shares",
  "estimatedMinutesWatched",
];

function row(videoID, values = {}) {
  return [
    videoID,
    values.views ?? 120,
    values.likes ?? 12,
    values.comments ?? 3,
    values.shares ?? 4,
    values.minutes ?? 95,
  ];
}

const ownerID = "b9ea6d5c-4f27-4a9d-8e71-20f68f855771";
const syncID = "b9ea6d5c-4f27-4a9d-8e71-20f68f855772";
const connectionID = "a9ea6d5c-4f27-4a9d-8e71-20f68f855771";
const channelID = "UCyoutubeQAChannel12345";
const projectURL = "https://cosign-staging.supabase.co";
const fixedNow = Date.parse("2026-11-12T12:00:00.000Z");

function environment() {
  return {
    SUPABASE_URL: projectURL,
    SUPABASE_PUBLISHABLE_KEY: "staging-public-key",
    SUPABASE_SERVICE_ROLE_KEY: "staging-service-role-key",
    COSIGN_YOUTUBE_CLIENT_ID: "cosign.apps.googleusercontent.com",
    COSIGN_YOUTUBE_CLIENT_SECRET: "staging-client-secret",
    COSIGN_YOUTUBE_TOKEN_ENCRYPTION_KEY: Buffer.alloc(32, 7).toString("base64"),
    COSIGN_YOUTUBE_REDIRECT_URI: `${projectURL}/functions/v1/youtube-connection/callback`,
    COSIGN_YOUTUBE_IOS_CALLBACK_SCHEME: "com.join-cosign.ios",
    COSIGN_YOUTUBE_ENABLED: "true",
  };
}

function authorizedRequest(body = { action: "refresh", connection_id: connectionID }) {
  return new Request("https://cosign-staging.supabase.co/functions/v1/youtube-performance", {
    method: "POST",
    headers: {
      authorization: "Bearer synthetic-creator-session",
      "content-type": "application/json",
    },
    body: JSON.stringify(body),
  });
}

function validReport(rows = [row("abcdefghijk")]) {
  return {
    columnHeaders: headers.map((name) => ({ name })),
    rows,
  };
}

async function encryptedBundle(owner = ownerID, channel = channelID) {
  const config = youtubeConnectionInternals.configuration(environment());
  return await youtubeConnectionInternals.encryptTokenBundle(config, owner, channel, {
    access_token: "synthetic-youtube-access-token",
    refresh_token: "synthetic-youtube-refresh-token",
    granted_scopes: youtubeConnectionInternals.requiredScopes,
  });
}

function providerResponse(payload, status = 200) {
  return Response.json(payload, { status });
}

function credentialsMaterial(bundle, expiresAt = fixedNow + 3_600_000) {
  return {
    status: "ready",
    sync_id: syncID,
    channel_id: channelID,
    encrypted_tokens: bundle.encrypted_tokens,
    nonce: bundle.nonce,
    access_expires_at: new Date(expiresAt).toISOString(),
  };
}

test("YouTube Analytics report accepts valid rows regardless of provider column order", () => {
  const orderedHeaders = ["likes", "video", "estimatedMinutesWatched", "views", "shares", "comments"];
  const orderedRow = [12, "abcdefghijk", 95, 120, 4, 3];
  const parsed = youtubePerformanceInternals.parseReport({
    columnHeaders: orderedHeaders.map((name) => ({ name })),
    rows: [orderedRow],
  }, "2026-10-01", "2026-10-28");

  assert.deepEqual(parsed, [{
    video_id: "abcdefghijk",
    view_count: 120,
    like_count: 12,
    comment_count: 3,
    share_count: 4,
    estimated_minutes_watched: 95,
  }]);
});

test("YouTube Analytics accepts an omitted rows field only for a valid empty report", () => {
  const empty = { columnHeaders: headers.map((name) => ({ name })) };
  assert.deepEqual(youtubePerformanceInternals.parseReport(empty, "2026-10-01", "2026-10-28"), []);
  assert.throws(() => youtubePerformanceInternals.parseReport({ ...empty, rows: null }, "2026-10-01", "2026-10-28"), { message: "provider_response_invalid" });
  assert.throws(() => youtubePerformanceInternals.parseReport({ columnHeaders: [] }, "2026-10-01", "2026-10-28"), { message: "provider_response_invalid" });
});

test("authenticated refresh stores a valid empty YouTube report", async () => {
  const bundle = await encryptedBundle();
  let stored = false;
  const handler = createYouTubePerformanceHandler({
    env: environment(), now: () => fixedNow,
    fetcher: async (input, init = {}) => {
      const url = new URL(input);
      if (url.pathname === "/auth/v1/user") return providerResponse({ id: ownerID });
      if (url.pathname === "/rest/v1/rpc/begin_youtube_sync_lease") return providerResponse(credentialsMaterial(bundle));
      if (url.hostname === "youtubeanalytics.googleapis.com") return providerResponse({ columnHeaders: headers.map((name) => ({ name })) });
      if (url.pathname === "/rest/v1/rpc/finish_youtube_performance_sync") {
        assert.deepEqual(JSON.parse(init.body).p_rows, []);
        stored = true;
        return providerResponse(0);
      }
      assert.fail(`unexpected request: ${url.href}`);
    },
  });
  const response = await handler(authorizedRequest());
  assert.equal(response.status, 200);
  assert.equal((await response.json()).video_count, 0);
  assert.equal(stored, true);
});

test("YouTube Analytics report rejects duplicate video rows instead of double-counting them", () => {
  assert.throws(() => youtubePerformanceInternals.parseReport({
    columnHeaders: headers.map((name) => ({ name })),
    rows: [row("abcdefghijk"), row("abcdefghijk", { views: 1200 })],
  }, "2026-10-01", "2026-10-28"), { message: "provider_response_invalid" });
});

test("YouTube Analytics preserves a negative net likes value", () => {
  const parsed = youtubePerformanceInternals.parseReport(validReport([row("abcdefghijk", { likes: -2 })]), "2026-10-01", "2026-10-28");
  assert.equal(parsed[0].like_count, -2);
});

test("authenticated YouTube refresh sends signed likes to the snapshot writer", async () => {
  const bundle = await encryptedBundle();
  let savedLikes;
  const handler = createYouTubePerformanceHandler({
    env: environment(), now: () => fixedNow,
    fetcher: async (input, init = {}) => {
      const url = new URL(input);
      if (url.pathname === "/auth/v1/user") return providerResponse({ id: ownerID });
      if (url.pathname === "/rest/v1/rpc/begin_youtube_sync_lease") return providerResponse(credentialsMaterial(bundle));
      if (url.hostname === "youtubeanalytics.googleapis.com") return providerResponse(validReport([row("abcdefghijk", { likes: -2 })]));
      if (url.pathname === "/rest/v1/rpc/finish_youtube_performance_sync") {
        savedLikes = JSON.parse(init.body).p_rows[0].like_count;
        return providerResponse(1);
      }
      assert.fail(`unexpected request: ${url.href}`);
    },
  });
  const response = await handler(authorizedRequest());
  assert.equal(response.status, 200);
  assert.equal(savedLikes, -2);
});

test("YouTube Analytics report rejects malformed, duplicate, missing, and unexpected columns", () => {
  const valid = {
    columnHeaders: headers.map((name) => ({ name })),
    rows: [row("abcdefghijk")],
  };

  assert.throws(() => youtubePerformanceInternals.parseReport({
    ...valid,
    columnHeaders: valid.columnHeaders.slice(1),
  }, "2026-10-01", "2026-10-28"), { message: "provider_response_invalid" });
  assert.throws(() => youtubePerformanceInternals.parseReport({
    ...valid,
    columnHeaders: [...valid.columnHeaders.slice(0, 5), { name: "views" }],
  }, "2026-10-01", "2026-10-28"), { message: "provider_response_invalid" });
  assert.throws(() => youtubePerformanceInternals.parseReport({
    ...valid,
    columnHeaders: [...valid.columnHeaders, { name: "subscribersGained" }],
  }, "2026-10-01", "2026-10-28"), { message: "provider_response_invalid" });
  assert.throws(() => youtubePerformanceInternals.parseReport({
    ...valid,
    rows: [["abcdefghijk", 120, 12, 3, 4]],
  }, "2026-10-01", "2026-10-28"), { message: "provider_response_invalid" });
});

test("YouTube Analytics report rejects invalid IDs, negative counts, unsafe counts, and over-limit reports", () => {
  for (const invalidRow of [
    row("too-short"),
    row("abcdefghijk", { views: -1 }),
    row("abcdefghijk", { minutes: Number.MAX_SAFE_INTEGER + 1 }),
  ]) {
    assert.throws(() => youtubePerformanceInternals.parseReport({
      columnHeaders: headers.map((name) => ({ name })),
      rows: [invalidRow],
    }, "2026-10-01", "2026-10-28"), { message: "provider_response_invalid" });
  }
  assert.throws(() => youtubePerformanceInternals.parseReport({
    columnHeaders: headers.map((name) => ({ name })),
    rows: Array.from({ length: 201 }, (_, index) => row(`v${String(index).padStart(10, "0")}`)),
  }, "2026-10-01", "2026-10-28"), { message: "provider_response_invalid" });
});

test("YouTube report window is exactly 28 UTC dates and ends three days before refresh day", () => {
  const period = youtubePerformanceInternals.reportingWindow(Date.parse("2026-11-12T23:59:59.000Z"));
  assert.deepEqual(period, { start: "2026-10-13", end: "2026-11-09" });
  const dayCount = (Date.parse(`${period.end}T00:00:00.000Z`) - Date.parse(`${period.start}T00:00:00.000Z`)) / 86_400_000 + 1;
  assert.equal(dayCount, 28);
});

test("authenticated refresh reads credentials for the caller, requests the exact window, and stores one verified snapshot", async () => {
  const bundle = await encryptedBundle();
  const rpcCalls = [];
  let providerCalls = 0;
  const handler = createYouTubePerformanceHandler({
    env: environment(),
    now: () => fixedNow,
    fetcher: async (input, init = {}) => {
      const url = new URL(input);
      if (url.pathname === "/auth/v1/user") {
        assert.equal(init.headers.authorization, "Bearer synthetic-creator-session");
        return providerResponse({ id: ownerID });
      }
      if (url.pathname === "/rest/v1/rpc/begin_youtube_sync_lease") {
        const parameters = JSON.parse(init.body);
        rpcCalls.push([url.pathname, parameters]);
        assert.deepEqual(parameters, {
          p_creator_user_id: ownerID, p_connection_id: connectionID,
          p_sync_kind: "performance", p_deal_id: null,
        });
        assert.equal(init.headers.authorization, "Bearer staging-service-role-key");
        return providerResponse(credentialsMaterial(bundle));
      }
      if (url.hostname === "youtubeanalytics.googleapis.com") {
        providerCalls += 1;
        assert.equal(init.headers.authorization, "Bearer synthetic-youtube-access-token");
        assert.equal(url.searchParams.get("ids"), `channel==${channelID}`);
        assert.equal(url.searchParams.get("startDate"), "2026-10-13");
        assert.equal(url.searchParams.get("endDate"), "2026-11-09");
        assert.equal(url.searchParams.get("maxResults"), "200");
        return providerResponse(validReport());
      }
      if (url.pathname === "/rest/v1/rpc/finish_youtube_performance_sync") {
        const parameters = JSON.parse(init.body);
        rpcCalls.push([url.pathname, parameters]);
        assert.equal(parameters.p_creator_user_id, ownerID);
        assert.equal(parameters.p_connection_id, connectionID);
        assert.equal(parameters.p_channel_id, channelID);
        assert.equal(parameters.p_sync_id, syncID);
        assert.equal(parameters.p_with_daily_evidence, false);
        assert.equal(parameters.p_period_start, "2026-10-13");
        assert.equal(parameters.p_period_end, "2026-11-09");
        assert.deepEqual(parameters.p_rows, [{
          video_id: "abcdefghijk",
          view_count: 120,
          like_count: 12,
          comment_count: 3,
          share_count: 4,
          estimated_minutes_watched: 95,
        }]);
        return providerResponse(1);
      }
      assert.fail(`unexpected request: ${url.href}`);
    },
  });

  const response = await handler(authorizedRequest());
  const body = await response.json();
  assert.equal(response.status, 200);
  assert.deepEqual(body, {
    ok: true,
    platform: "youtube",
    video_count: 1,
    reporting_period: "28d",
    period_start: "2026-10-13",
    period_end: "2026-11-09",
    refreshed_at: "2026-11-12T12:00:00.000Z",
  });
  assert.equal(Object.hasOwn(body, "access_token"), false);
  assert.equal(providerCalls, 1);
  assert.equal(rpcCalls.length, 2);
});

test("expired YouTube access tokens refresh and persist encrypted credentials before reading analytics", async () => {
  const bundle = await encryptedBundle();
  const callOrder = [];
  const handler = createYouTubePerformanceHandler({
    env: environment(),
    now: () => fixedNow,
    fetcher: async (input, init = {}) => {
      const url = new URL(input);
      if (url.pathname === "/auth/v1/user") return providerResponse({ id: ownerID });
      if (url.pathname === "/rest/v1/rpc/begin_youtube_sync_lease") {
        return providerResponse(credentialsMaterial(bundle, fixedNow - 1));
      }
      if (url.href === "https://oauth2.googleapis.com/token") {
        callOrder.push("refresh-token");
        assert.match(init.body.toString(), /grant_type=refresh_token/);
        return providerResponse({
          access_token: "rotated-youtube-access-token",
          refresh_token: "rotated-youtube-refresh-token",
          token_type: "Bearer",
          expires_in: 3600,
          scope: youtubeConnectionInternals.requiredScopes.join(" "),
        });
      }
      if (url.pathname === "/rest/v1/rpc/refresh_youtube_sync_credentials") {
        callOrder.push("persist-credentials");
        const parameters = JSON.parse(init.body);
        assert.equal(parameters.p_creator_user_id, ownerID);
        assert.equal(parameters.p_connection_id, connectionID);
        assert.equal(parameters.p_sync_kind, "performance");
        assert.equal(parameters.p_sync_id, syncID);
        assert.deepEqual(parameters.p_granted_scopes, [...youtubeConnectionInternals.requiredScopes].sort());
        assert.ok(parameters.p_encrypted_tokens);
        assert.ok(parameters.p_nonce);
        assert.equal(parameters.p_access_expires_at, "2026-11-12T13:00:00.000Z");
        assert.equal(init.headers.authorization, "Bearer staging-service-role-key");
        return providerResponse(true);
      }
      if (url.hostname === "youtubeanalytics.googleapis.com") {
        callOrder.push("read-report");
        assert.equal(init.headers.authorization, "Bearer rotated-youtube-access-token");
        return providerResponse(validReport());
      }
      if (url.pathname === "/rest/v1/rpc/finish_youtube_performance_sync") {
        callOrder.push("save-report");
        return providerResponse(1);
      }
      assert.fail(`unexpected request: ${url.href}`);
    },
  });

  const response = await handler(authorizedRequest());
  assert.equal(response.status, 200);
  assert.deepEqual(callOrder, ["refresh-token", "persist-credentials", "read-report", "save-report"]);
});

test("a malformed provider report marks sync failed and never replaces the verified snapshot", async () => {
  const bundle = await encryptedBundle();
  const calls = [];
  const warnings = [];
  const handler = createYouTubePerformanceHandler({
    env: environment(),
    now: () => fixedNow,
    logger: { warn: (...args) => warnings.push(args) },
    fetcher: async (input, init = {}) => {
      const url = new URL(input);
      if (url.pathname === "/auth/v1/user") return providerResponse({ id: ownerID });
      if (url.pathname === "/rest/v1/rpc/begin_youtube_sync_lease") {
        return providerResponse(credentialsMaterial(bundle));
      }
      if (url.hostname === "youtubeanalytics.googleapis.com") {
        return providerResponse(validReport([row("abcdefghijk"), row("abcdefghijk", { views: 999 })]));
      }
      if (url.pathname === "/rest/v1/rpc/fail_youtube_sync") {
        calls.push([url.pathname, JSON.parse(init.body)]);
        return providerResponse(true);
      }
      if (url.pathname === "/rest/v1/rpc/finish_youtube_performance_sync") {
        calls.push([url.pathname]);
        return providerResponse(2);
      }
      assert.fail(`unexpected request: ${url.href}`);
    },
  });

  const response = await handler(authorizedRequest());
  assert.equal(response.status, 502);
  assert.deepEqual(warnings, [["youtube_performance_refresh_failed", { stage: "parse_report", failure_code: "provider_error" }]]);
  assert.deepEqual(await response.json(), { error: "performance_refresh_failed" });
  assert.equal(calls.length, 1);
  assert.equal(calls[0][0], "/rest/v1/rpc/fail_youtube_sync");
  assert.equal(calls[0][1].p_creator_user_id, ownerID);
  assert.equal(calls[0][1].p_connection_id, connectionID);
  assert.equal(calls[0][1].p_failure_code, "provider_error");
  assert.equal(calls[0][1].p_sync_kind, "performance");
  assert.equal(calls[0][1].p_sync_id, syncID);
});

test("unauthenticated and unavailable connections cannot reach the YouTube provider", async () => {
  let providerCalls = 0;
  let connectionUnavailable = false;
  const handler = createYouTubePerformanceHandler({
    env: environment(),
    fetcher: async (input) => {
      const url = new URL(input);
      if (url.pathname === "/auth/v1/user") return providerResponse({ id: ownerID }, 401);
      if (url.pathname === "/rest/v1/rpc/begin_youtube_sync_lease") {
        connectionUnavailable = true;
        return providerResponse({ status: "connection_unavailable" });
      }
      providerCalls += 1;
      return providerResponse({});
    },
  });

  const unauthenticated = await handler(authorizedRequest());
  assert.equal(unauthenticated.status, 401);
  assert.equal(connectionUnavailable, false);
  assert.equal(providerCalls, 0);

  const unavailableHandler = createYouTubePerformanceHandler({
    env: environment(),
    fetcher: async (input) => {
      const url = new URL(input);
      if (url.pathname === "/auth/v1/user") return providerResponse({ id: ownerID });
      if (url.pathname === "/rest/v1/rpc/begin_youtube_sync_lease") {
        connectionUnavailable = true;
        return providerResponse({ status: "connection_unavailable" });
      }
      providerCalls += 1;
      return providerResponse({});
    },
  });
  const unavailable = await unavailableHandler(authorizedRequest());
  assert.equal(unavailable.status, 404);
  assert.deepEqual(await unavailable.json(), { error: "connection_unavailable" });
  assert.equal(connectionUnavailable, true);
  assert.equal(providerCalls, 0);
});

test("manual report dispatches same leased writer with the verified evidence flag only when enabled", async () => {
  const bundle = await encryptedBundle();
  for (const enabled of [false, true]) {
    const writers = [];
    const handler = createYouTubePerformanceHandler({
      env: {...environment(), COSIGN_DAILY_QUEST_METRIC_EVIDENCE_ENABLED: String(enabled)},
      now: () => fixedNow,
      fetcher: async (input, init = {}) => {
        const url = new URL(String(input));
        if (url.pathname === '/auth/v1/user') return providerResponse({ id: ownerID });
        if (url.pathname === '/rest/v1/rpc/begin_youtube_sync_lease') return providerResponse(credentialsMaterial(bundle));
        if (url.hostname === 'youtubeanalytics.googleapis.com') return providerResponse(validReport());
        if (url.pathname === '/rest/v1/rpc/finish_youtube_performance_sync') {
          writers.push(JSON.parse(init.body).p_with_daily_evidence);
          return providerResponse(1);
        }
        assert.fail(`unexpected request: ${url.pathname}`);
      },
    });
    const response = await handler(authorizedRequest());
    assert.equal(response.status, 200);
    assert.deepEqual(writers, [enabled]);
  }
});

async function performanceLeaseFixture({
  ready = true, leaseOverrides = {}, refreshReply, analyticsReply = () => providerResponse(validReport()),
  finishReply = () => providerResponse(1), failReply = () => providerResponse(true),
} = {}) {
  const bundle = await encryptedBundle();
  const calls = [];
  const handler = createYouTubePerformanceHandler({
    env: environment(), now: () => fixedNow, logger: { warn: () => {} },
    fetcher: async (input, init = {}) => {
      const url = new URL(input);
      calls.push({ url, init });
      switch (url.pathname) {
        case "/auth/v1/user": return providerResponse({ id: ownerID });
        case "/rest/v1/rpc/begin_youtube_sync_lease": return providerResponse({
          ...credentialsMaterial(bundle, refreshReply ? fixedNow - 1 : undefined),
          ...(!ready ? { status: "sync_in_progress" } : {}),
          ...leaseOverrides,
        });
        case "/rest/v1/rpc/refresh_youtube_sync_credentials": return providerResponse(true);
        case "/rest/v1/rpc/finish_youtube_performance_sync": return finishReply();
        case "/rest/v1/rpc/fail_youtube_sync": return failReply();
        case "/token": return refreshReply();
        case "/v2/reports": return analyticsReply();
        default: assert.fail(`Unexpected fixture request: ${url.pathname}`);
      }
    },
  });
  return { calls, sync: () => handler(authorizedRequest()) };
}

test("Performance sync_in_progress and malformed ready leases stop all provider work", async () => {
  const busy = await performanceLeaseFixture({ ready: false });
  const existing = await busy.sync();
  assert.equal(existing.status, 409);
  assert.deepEqual(await existing.json(), { error: "sync_in_progress" });
  assert.equal(busy.calls.length, 2);

  for (const sync_id of [undefined, false, "missing"]) {
    const { calls, sync } = await performanceLeaseFixture({ leaseOverrides: { sync_id } });
    const invalid = await sync();
    assert.equal(invalid.status, 503);
    assert.equal(calls.length, 2);
  }
});

test("late Analytics finish returns connection_unavailable with no fallback or lease failure write", async () => {
  for (const finishReply of [
    () => providerResponse(false),
    () => providerResponse(null),
    () => providerResponse({ code: "55000", message: "youtube_sync_lease_stale" }, 400),
  ]) {
    const { calls, sync } = await performanceLeaseFixture({ finishReply });
    const result = await sync();
    assert.equal(result.status, 409);
    assert.deepEqual(await result.json(), { error: "connection_unavailable" });
    assert.equal(calls.at(-1).url.pathname, "/rest/v1/rpc/finish_youtube_performance_sync");
    assert.equal(JSON.parse(calls.at(-1).init.body).p_sync_id, syncID);
    assert.ok(calls.every(({ url }) => !url.pathname.endsWith("/fail_youtube_sync")));
  }
});

test("Google Analytics-only scope errors stay scoped and quota or generic forbidden stays transient", async () => {
  const cases = [
    [403, { error: { errors: [{ reason: "quotaExceeded" }] } }, "provider_unavailable", 502, "performance_refresh_failed"],
    [403, { error: { errors: [{ reason: "forbidden" }] } }, "provider_unavailable", 502, "performance_refresh_failed"],
    [403, { error: { errors: [{ reason: "insufficientPermissions" }] } }, "permission_revoked", 409, "permission_required"],
    [403, { error: { details: [{ reason: "ACCESS_TOKEN_SCOPE_INSUFFICIENT" }] } }, "permission_revoked", 409, "permission_required"],
    [401, {}, "token_expired", 409, "reconnect_required"],
  ];
  for (const [providerStatus, providerBody, code, status, error] of cases) {
    const { calls, sync } = await performanceLeaseFixture({ analyticsReply: () => providerResponse(providerBody, providerStatus) });
    const result = await sync();
    assert.equal(result.status, status);
    assert.deepEqual(await result.json(), { error });
    const failure = calls.at(-1);
    assert.equal(failure.url.pathname, "/rest/v1/rpc/fail_youtube_sync");
    assert.deepEqual(JSON.parse(failure.init.body), {
      p_creator_user_id: ownerID, p_connection_id: connectionID, p_sync_id: syncID,
      p_sync_kind: "performance", p_failure_code: code,
    });
  }
});

test("narrowed Data-only credentials are persisted before Performance reports missing Analytics scope", async () => {
  const dataScope = "https://www.googleapis.com/auth/youtube.readonly";
  const { calls, sync } = await performanceLeaseFixture({
    refreshReply: () => providerResponse({
      access_token: "rotated-data", refresh_token: "rotated-data-refresh", token_type: "Bearer",
      expires_in: 3600, scope: dataScope,
    }),
  });
  const result = await sync();
  assert.equal(result.status, 409);
  assert.deepEqual(await result.json(), { error: "permission_required" });
  assert.deepEqual(calls.slice(-2).map(({ url }) => url.pathname), [
    "/rest/v1/rpc/refresh_youtube_sync_credentials", "/rest/v1/rpc/fail_youtube_sync",
  ]);
  const renewal = JSON.parse(calls.at(-2).init.body);
  assert.deepEqual(renewal.p_granted_scopes, [dataScope]);
  const saved = await youtubeConnectionInternals.decryptTokenBundle(
    youtubeConnectionInternals.configuration(environment()),
    ownerID, channelID, renewal.p_encrypted_tokens, renewal.p_nonce,
  );
  assert.deepEqual(saved.granted_scopes, [dataScope]);
  assert.equal(saved.refresh_token, "rotated-data-refresh");
  assert.equal(JSON.parse(calls.at(-1).init.body).p_failure_code, "permission_revoked");
  assert.ok(calls.every(({ url }) => url.hostname !== "youtubeanalytics.googleapis.com"));
});

test("definitive invalid_grant prompts reconnect only while the Performance lease is current", async () => {
  for (const [failReply, error] of [
    [() => providerResponse(true), "reconnect_required"],
    [() => providerResponse(false), "connection_unavailable"],
    [() => providerResponse({ code: "55000", message: "youtube_sync_lease_stale" }, 400), "connection_unavailable"],
  ]) {
    const { calls, sync } = await performanceLeaseFixture({
      refreshReply: () => providerResponse({ error: "invalid_grant" }, 400), failReply,
    });
    const response = await sync();
    assert.equal(response.status, 409);
    assert.deepEqual(await response.json(), { error });
    assert.equal(JSON.parse(calls.at(-1).init.body).p_failure_code, "token_expired");
    assert.ok(calls.every(({ url }) => url.hostname !== "youtubeanalytics.googleapis.com"));
  }
});
