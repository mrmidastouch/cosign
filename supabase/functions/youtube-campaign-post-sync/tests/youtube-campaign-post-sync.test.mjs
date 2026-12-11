import assert from "node:assert/strict";
import test from "node:test";

import {
  createYouTubeCampaignPostSyncHandler,
  youtubeCampaignPostSyncInternals,
} from "../../_shared/youtube-campaign-post-sync.mjs";
import { youtubeConnectionInternals } from "../../_shared/youtube-connection.mjs";

const ownerID = "81000000-0000-4000-8000-000000000001";
const connectionID = "81100000-0000-4000-8000-000000000001";
const syncID = "81300000-0000-4000-8000-000000000001";
const dealID = "81200000-0000-4000-8000-000000000001";
const channelID = "UCcosignQAChannel123456";
const publicVideoID = "abcdefghijk";
const privateVideoID = "lmnopqrstuv";
const scopes = [
  "https://www.googleapis.com/auth/youtube.readonly",
  "https://www.googleapis.com/auth/yt-analytics.readonly",
];
const now = () => Date.parse("2026-11-11T18:00:00.000Z");

function testEnvironment(overrides = {}) {
  return {
    COSIGN_YOUTUBE_ENABLED: "true",
    COSIGN_YOUTUBE_CAMPAIGN_POST_SYNC_ENABLED: "true",
    COSIGN_YOUTUBE_CLIENT_ID: "youtube-test.apps.googleusercontent.com",
    COSIGN_YOUTUBE_CLIENT_SECRET: "youtube-client-secret-test-only",
    COSIGN_YOUTUBE_TOKEN_ENCRYPTION_KEY: Buffer.alloc(32, 19).toString("base64"),
    COSIGN_YOUTUBE_IOS_CALLBACK_SCHEME: "com.join-cosign.ios",
    COSIGN_YOUTUBE_ALLOWED_WEB_ORIGINS: "https://join-cosign.com",
    COSIGN_YOUTUBE_REDIRECT_URI:
      "https://project.supabase.co/functions/v1/youtube-connection/callback",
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
  return new Request("https://project.supabase.co/functions/v1/youtube-campaign-post-sync", {
    method: "POST",
    headers: {
      "Content-Type": "application/json",
      ...(origin ? { Origin: origin } : {}),
      ...(authorization ? { Authorization: authorization } : {}),
    },
    body: JSON.stringify(body),
  });
}

async function encryptedMaterial(env = testEnvironment(), overrides = {}) {
  const config = youtubeConnectionInternals.configuration(env);
  const encrypted = await youtubeConnectionInternals.encryptTokenBundle(
    config,
    ownerID,
    channelID,
    { access_token: "youtube-access-token-test", refresh_token: "youtube-refresh-token-test", granted_scopes: scopes },
  );
  return {
    status: "ready",
    sync_id: syncID,
    channel_id: channelID,
    encrypted_tokens: encrypted.encrypted_tokens,
    nonce: encrypted.nonce,
    access_expires_at: "2026-11-11T19:00:00.000Z",
    ...overrides,
  };
}

test("YouTube campaign sync is fail-closed unless both provider gates and credentials are configured", async () => {
  let calls = 0;
  const handler = createYouTubeCampaignPostSyncHandler({
    env: testEnvironment({ COSIGN_YOUTUBE_CAMPAIGN_POST_SYNC_ENABLED: "false" }),
    fetcher: async () => { calls += 1; throw new Error("must not call network"); },
  });
  const response = await handler(apiRequest({
    action: "refresh", deal_id: dealID, connection_id: connectionID,
  }));
  assert.equal(response.status, 503);
  assert.deepEqual(await response.json(), { error: "provider_not_configured" });
  assert.equal(calls, 0);
});

test("daily public-post refresh is separately gated and binds the connection to the verified owner", async () => {
  let calls = 0;
  const gated = createYouTubeCampaignPostSyncHandler({ env: testEnvironment(),
    fetcher: async () => { calls++; throw new Error("unexpected request"); } });
  assert.equal((await gated(apiRequest({action: "refresh_daily_posts", connection_id: connectionID}))).status, 503);
  assert.equal(calls, 0);

  const env = testEnvironment({ COSIGN_YOUTUBE_CAMPAIGN_POST_SYNC_ENABLED: "false", COSIGN_DAILY_QUEST_YOUTUBE_SYNC_ENABLED: "true" });
  const material = await encryptedMaterial(env);
  const seen = [];
  const handler = createYouTubeCampaignPostSyncHandler({ env, now, fetcher: async (input, init = {}) => {
    const url = String(input);
    if (url.endsWith("/auth/v1/user")) return jsonResponse({id: ownerID});
    if (url.endsWith("/rpc/begin_youtube_sync_lease")) {
      seen.push(JSON.parse(init.body)); return jsonResponse(material);
    }
    if (url.includes("youtube/v3/channels?")) return jsonResponse({items: [{id: channelID, contentDetails: {relatedPlaylists: {uploads: "UUcosignQAUploads123456"}}}]});
    if (url.includes("youtube/v3/playlistItems?")) return jsonResponse({items: [{contentDetails: {videoId: publicVideoID}}]});
    if (url.includes("youtube/v3/videos?")) return jsonResponse({items: [{id: publicVideoID, snippet: {channelId: channelID, title: "Public", publishedAt: "2026-11-10T12:00:00Z"}, status: {privacyStatus: "public"}}]});
    if (url.endsWith("/rpc/finish_youtube_campaign_media_sync")) return jsonResponse(JSON.parse(init.body).p_rows.length);
    throw new Error(`unexpected request: ${url}`);
  }});
  const result = await handler(apiRequest({action: "refresh_daily_posts", connection_id: connectionID}, {origin: "https://join-cosign.com"}));
  assert.equal(result.status, 200);
  assert.deepEqual(seen, [{p_creator_user_id: ownerID, p_connection_id: connectionID, p_sync_kind: "campaign", p_deal_id: null}]);
  assert.equal((await result.json()).post_count, 1);
  assert.equal((await handler(apiRequest({action: "refresh_daily_posts", connection_id: connectionID, deal_id: dealID}))).status, 400);
  assert.equal((await handler(apiRequest({action: "refresh", connection_id: connectionID, deal_id: dealID}))).status, 503);

  let providerCalled = false;
  const denied = createYouTubeCampaignPostSyncHandler({env, now, fetcher: async (input) => {
    const url = String(input);
    if (url.endsWith("/auth/v1/user")) return jsonResponse({id: ownerID});
    if (url.endsWith("/rpc/begin_youtube_sync_lease")) return jsonResponse({status: "connection_unavailable"});
    providerCalled = true;
    throw new Error("foreign connection must not reach provider");
  }});
  assert.equal((await denied(apiRequest({action: "refresh_daily_posts", connection_id: connectionID}))).status, 404);
  assert.equal(providerCalled, false);
});

test("refresh snapshots only provider-returned public videos from the exact selected channel", async () => {
  const env = testEnvironment();
  const material = await encryptedMaterial(env);
  const saved = [];
  const requested = [];
  const handler = createYouTubeCampaignPostSyncHandler({
    env,
    now,
    fetcher: async (input, init = {}) => {
      const url = String(input);
      if (url.endsWith("/auth/v1/user")) return jsonResponse({ id: ownerID });
      if (url.endsWith("/rpc/begin_youtube_sync_lease")) {
        assert.equal(init.headers.Authorization, "Bearer service-role-test");
        assert.deepEqual(JSON.parse(init.body), {
          p_creator_user_id: ownerID,
          p_connection_id: connectionID,
          p_deal_id: dealID,
          p_sync_kind: "campaign",
        });
        return jsonResponse(material);
      }
      if (url.includes("youtube/v3/channels?")) {
        requested.push(url);
        return jsonResponse({ items: [{ id: channelID, contentDetails: {
          relatedPlaylists: { uploads: "UUcosignQAUploads123456" },
        } }] });
      }
      if (url.includes("youtube/v3/playlistItems?")) {
        requested.push(url);
        return jsonResponse({ items: [
          { contentDetails: { videoId: publicVideoID } },
          { contentDetails: { videoId: privateVideoID } },
        ] });
      }
      if (url.includes("youtube/v3/videos?")) {
        requested.push(url);
        assert.equal(new URL(url).searchParams.get("part"), "snippet,status");
        assert.deepEqual(new URL(url).searchParams.get("id").split(","), [publicVideoID, privateVideoID]);
        return jsonResponse({ items: [
          { id: publicVideoID, snippet: {
            channelId: channelID, title: "  New campaign video  ", publishedAt: "2026-11-10T12:00:00.000Z",
          }, status: { privacyStatus: "public" } },
          { id: privateVideoID, snippet: {
            channelId: channelID, title: "Private draft", publishedAt: "2026-11-10T13:00:00.000Z",
          }, status: { privacyStatus: "private" } },
        ] });
      }
      if (url.endsWith("/rpc/finish_youtube_campaign_media_sync")) {
        const payload = JSON.parse(init.body);
        saved.push(payload);
        return jsonResponse(payload.p_rows.length);
      }
      throw new Error(`unexpected request: ${url}`);
    },
  });

  const response = await handler(apiRequest({
    action: "refresh", deal_id: dealID, connection_id: connectionID,
  }));
  const body = await response.json();
  assert.equal(response.status, 200);
  assert.equal(body.ok, true);
  assert.equal(body.platform, "youtube");
  assert.equal(body.coverage, "ready");
  assert.equal(body.post_count, 1);
  assert.equal(saved.length, 1);
  assert.equal(saved[0].p_creator_user_id, ownerID);
  assert.equal(saved[0].p_connection_id, connectionID);
  assert.equal(saved[0].p_sync_id, syncID);
  assert.equal(saved[0].p_channel_id, channelID);
  assert.deepEqual(saved[0].p_rows, [{
    video_id: publicVideoID,
    title: "New campaign video",
    published_at: "2026-11-10T12:00:00.000Z",
  }]);
  assert.equal(requested.length, 3);
  assert.equal(JSON.stringify(body).includes("youtube-access-token-test"), false);
});

test("refresh rejects malformed requests and untrusted web origins before provider access", async () => {
  let calls = 0;
  const handler = createYouTubeCampaignPostSyncHandler({
    env: testEnvironment(),
    fetcher: async () => { calls += 1; return jsonResponse({ id: ownerID }); },
  });
  const malformed = await handler(apiRequest({
    action: "refresh", deal_id: dealID, connection_id: connectionID, channel_id: channelID,
  }));
  const missingDeal = await handler(apiRequest({
    action: "refresh", connection_id: connectionID,
  }));
  assert.equal(malformed.status, 400);
  assert.equal(missingDeal.status, 400);
  const untrusted = await handler(apiRequest(
    { action: "refresh", connection_id: connectionID }, { origin: "https://attacker.example" },
  ));
  assert.equal(untrusted.status, 403);
  assert.equal(calls, 0);
});

test("refresh is unavailable when the connection is not selected for the requested deal", async () => {
  let providerCalled = false;
  let receivedDealID;
  const handler = createYouTubeCampaignPostSyncHandler({
    env: testEnvironment(),
    fetcher: async (input, init = {}) => {
      const url = String(input);
      if (url.endsWith("/auth/v1/user")) return jsonResponse({ id: ownerID });
      if (url.endsWith("/rpc/begin_youtube_sync_lease")) {
        const payload = JSON.parse(init.body);
        receivedDealID = payload.p_deal_id;
        assert.equal(payload.p_creator_user_id, ownerID);
        assert.equal(payload.p_connection_id, connectionID);
        return jsonResponse({ status: "connection_unavailable" });
      }
      if (url.startsWith("https://www.googleapis.com/")
          || url.startsWith("https://oauth2.googleapis.com/")) providerCalled = true;
      throw new Error(`unexpected request: ${url}`);
    },
  });

  const response = await handler(apiRequest({
    action: "refresh", deal_id: dealID, connection_id: connectionID,
  }));

  assert.equal(response.status, 404);
  assert.deepEqual(await response.json(), { error: "connection_unavailable" });
  assert.equal(receivedDealID, dealID);
  assert.equal(providerCalled, false);
});

test("provider snapshots reject videos from another channel, malformed IDs, future dates, and duplicates", () => {
  const requested = [publicVideoID];
  const video = {
    id: publicVideoID,
    snippet: { channelId: channelID, title: "QA", publishedAt: "2026-11-10T12:00:00.000Z" },
    status: { privacyStatus: "public" },
  };
  assert.throws(() => youtubeCampaignPostSyncInternals.parsePublicVideos(
    { items: [{ ...video, snippet: { ...video.snippet, channelId: "UCother" } }] },
    requested, channelID, now,
  ), /provider_error/);
  assert.throws(() => youtubeCampaignPostSyncInternals.parsePublicVideos(
    { items: [{ ...video, id: "bad-id" }] }, requested, channelID, now,
  ), /provider_error/);
  assert.throws(() => youtubeCampaignPostSyncInternals.parsePublicVideos(
    { items: [{ ...video, snippet: { ...video.snippet, publishedAt: "2026-11-12T12:00:00.000Z" } }] },
    requested, channelID, now,
  ), /provider_error/);
  assert.throws(() => youtubeCampaignPostSyncInternals.parsePublicVideos(
    { items: [video, video] }, requested, channelID, now,
  ), /provider_error/);
  assert.throws(() => youtubeCampaignPostSyncInternals.parsePublicVideos(
    { items: [{ ...video, status: undefined }] }, requested, channelID, now,
  ), /provider_error/, "Missing privacy status must not be treated as a private video.");
  assert.throws(() => youtubeCampaignPostSyncInternals.parsePublicVideos(
    { items: [{ ...video, status: { privacyStatus: "unknown" } }] }, requested, channelID, now,
  ), /provider_error/, "Unknown privacy status must not produce a successful partial snapshot.");
});

test("upload playlist pagination stops at 200 and reports partial coverage", async () => {
  let page = 0;
  const fetcher = async (input) => {
    const url = new URL(String(input));
    assert.equal(url.searchParams.get("maxResults"), "50");
    page += 1;
    const start = (page - 1) * 50;
    const items = Array.from({ length: 50 }, (_, offset) => ({
      contentDetails: { videoId: `v${String(start + offset).padStart(10, "0")}` },
    }));
    return jsonResponse({ items, ...(page < 6 ? { nextPageToken: `next-${page}` } : {}) });
  };
  const result = await youtubeCampaignPostSyncInternals.listUploadIDs(fetcher, "token", "UUuploads");
  assert.equal(page, 4);
  assert.equal(result.videoIDs.length, 200);
  assert.equal(result.coverage, "partial");
});

async function campaignLeaseFixture({
  materialOverrides = {}, refreshReply, channelReply, finishReply = () => jsonResponse(0),
  failReply = () => jsonResponse(true), renewalReply = () => jsonResponse(true),
} = {}) {
  const env = testEnvironment();
  const material = await encryptedMaterial(env, materialOverrides);
  const calls = [];
  const handler = createYouTubeCampaignPostSyncHandler({
    env, now, fetcher: async (input, init = {}) => {
      const url = new URL(input);
      calls.push({ url, init });
      switch (url.pathname) {
        case "/auth/v1/user": return jsonResponse({ id: ownerID });
        case "/rest/v1/rpc/begin_youtube_sync_lease": return jsonResponse(material);
        case "/rest/v1/rpc/refresh_youtube_sync_credentials": return renewalReply();
        case "/rest/v1/rpc/finish_youtube_campaign_media_sync": return finishReply();
        case "/rest/v1/rpc/fail_youtube_sync": return failReply();
        case "/token": return refreshReply?.() ?? jsonResponse({ error: "fixture_unexpected" }, 500);
        case "/youtube/v3/channels": return channelReply?.() ?? jsonResponse({
          items: [{ id: channelID, contentDetails: { relatedPlaylists: { uploads: "UUcosignQAUploads123456" } } }],
        });
        case "/youtube/v3/playlistItems": return jsonResponse({ items: [] });
        default: assert.fail(`Unexpected fixture request: ${url.pathname}`);
      }
    },
  });
  return { calls, sync: () => handler(apiRequest({ action: "refresh", deal_id: dealID, connection_id: connectionID })) };
}

const oldExpiry = "2026-11-10T19:00:00.000Z";
const staleReply = () => jsonResponse({ code: "55000", message: "youtube_sync_lease_stale" }, 400);

test("campaign sync requires a ready exact lease and no provider work starts with an invalid lease", async () => {
  for (const sync_id of [undefined, null, "not-a-lease"]) {
    const { calls, sync } = await campaignLeaseFixture({ materialOverrides: { sync_id } });
    const result = await sync();
    assert.equal(result.status, 503);
    assert.deepEqual(calls.map(({ url }) => url.pathname), [
      "/auth/v1/user", "/rest/v1/rpc/begin_youtube_sync_lease",
    ]);
  }
  for (const [status, error] of [
    ["token_expired", "reconnect_required"], ["sync_in_progress", "sync_in_progress"],
  ]) {
    const { calls, sync } = await campaignLeaseFixture({ materialOverrides: { status, sync_id: null } });
    const result = await sync();
    assert.equal(result.status, 409);
    assert.deepEqual(await result.json(), { error });
    assert.equal(calls.length, 2);
  }
});

test("late campaign finish and renewal return connection_unavailable without touching the replacement", async () => {
  for (const finishReply of [() => jsonResponse(false), () => jsonResponse(null), staleReply]) {
    const { calls, sync } = await campaignLeaseFixture({ finishReply });
    const result = await sync();
    assert.equal(result.status, 409);
    assert.deepEqual(await result.json(), { error: "connection_unavailable" });
    assert.equal(JSON.parse(calls.at(-1).init.body).p_sync_id, syncID);
    assert.ok(calls.every(({ url }) => !url.pathname.endsWith("/fail_youtube_sync")));
  }
  const { calls, sync } = await campaignLeaseFixture({
    materialOverrides: { access_expires_at: oldExpiry },
    renewalReply: staleReply,
    refreshReply: () => jsonResponse({ access_token: "rotated", token_type: "Bearer", expires_in: 3600 }),
  });
  const stale = await sync();
  assert.equal(stale.status, 409);
  assert.deepEqual(await stale.json(), { error: "connection_unavailable" });
  assert.deepEqual(JSON.parse(calls.at(-1).init.body).p_granted_scopes, scopes);
  assert.ok(calls.every(({ url }) => !url.pathname.startsWith("/youtube/v3/") && !url.pathname.endsWith("/fail_youtube_sync")));
});

test("campaign can persist narrowed Data-only credentials and still read the selected channel", async () => {
  const { calls, sync } = await campaignLeaseFixture({
    materialOverrides: { access_expires_at: oldExpiry },
    refreshReply: () => jsonResponse({
      access_token: "rotated-data", refresh_token: "rotated-data-refresh", token_type: "Bearer", expires_in: 3600,
      scope: scopes[0],
    }),
  });
  assert.equal((await sync()).status, 200);
  const renewal = calls.find(({ url }) => url.pathname.endsWith("/refresh_youtube_sync_credentials"));
  const params = JSON.parse(renewal.init.body);
  assert.deepEqual(params.p_granted_scopes, [scopes[0]]);
  assert.equal(params.p_sync_kind, "campaign");
  assert.equal(params.p_sync_id, syncID);
  const saved = await youtubeConnectionInternals.decryptTokenBundle(
    youtubeConnectionInternals.configuration(testEnvironment()),
    ownerID, channelID, params.p_encrypted_tokens, params.p_nonce,
  );
  assert.deepEqual(saved.granted_scopes, [scopes[0]]);
  const read = calls.find(({ url }) => url.pathname.endsWith("/youtube/v3/channels"));
  assert.equal(read.init.headers.Authorization, "Bearer rotated-data");
  assert.ok(calls.indexOf(renewal) < calls.indexOf(read));
});

test("campaign quota and generic provider errors stay transient; stale failure cannot prompt reconnect", async () => {
  for (const reason of ["quotaExceeded", "rateLimitExceeded", "forbidden"]) {
    const { calls, sync } = await campaignLeaseFixture({
      channelReply: () => jsonResponse({ error: { errors: [{ reason }] } }, 403),
    });
    const result = await sync();
    assert.equal(result.status, 502);
    assert.deepEqual(await result.json(), { error: "campaign_post_sync_failed" });
    assert.equal(JSON.parse(calls.at(-1).init.body).p_failure_code, "provider_error");
  }
  for (const [refreshReply, expected] of [
    [() => jsonResponse({ error: "invalid_grant" }, 400), "reconnect_required"],
    [() => jsonResponse({ access_token: "analytics-only", token_type: "Bearer", expires_in: 1800, scope: scopes[1] }), "reconnect_required"],
  ]) {
    for (const accepted of [true, false]) {
      const { calls, sync } = await campaignLeaseFixture({
        materialOverrides: { access_expires_at: oldExpiry }, refreshReply,
        failReply: () => jsonResponse(accepted),
      });
      const result = await sync();
      assert.equal(result.status, 409);
      assert.deepEqual(await result.json(), { error: accepted ? expected : "connection_unavailable" });
      assert.deepEqual(JSON.parse(calls.at(-1).init.body), {
        p_creator_user_id: ownerID, p_connection_id: connectionID, p_sync_id: syncID,
        p_sync_kind: "campaign", p_failure_code: "token_expired",
      });
      assert.ok(calls.every(({ url }) => !url.pathname.endsWith("/refresh_youtube_sync_credentials")));
    }
  }

  const explicitDenial = await campaignLeaseFixture({
    channelReply: () => jsonResponse({ error: { errors: [{ reason: "insufficientPermissions" }] } }, 403),
  });
  assert.deepEqual(await (await explicitDenial.sync()).json(), { error: "permission_required" });
  assert.equal(JSON.parse(explicitDenial.calls.at(-1).init.body).p_failure_code, "permission_revoked");
});
