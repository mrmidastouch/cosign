import assert from "node:assert/strict";
import test from "node:test";

import {
  createYouTubeCampaignPostSyncHandler,
  youtubeCampaignPostSyncInternals,
} from "../../_shared/youtube-campaign-post-sync.mjs";
import { youtubeConnectionInternals } from "../../_shared/youtube-connection.mjs";

const ownerID = "81000000-0000-4000-8000-000000000001";
const connectionID = "81100000-0000-4000-8000-000000000001";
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
    if (url.endsWith("/rpc/begin_youtube_campaign_media_sync")) {
      seen.push(JSON.parse(init.body)); return jsonResponse(material);
    }
    if (url.includes("youtube/v3/channels?")) return jsonResponse({items: [{id: channelID, contentDetails: {relatedPlaylists: {uploads: "UUcosignQAUploads123456"}}}]});
    if (url.includes("youtube/v3/playlistItems?")) return jsonResponse({items: [{contentDetails: {videoId: publicVideoID}}]});
    if (url.includes("youtube/v3/videos?")) return jsonResponse({items: [{id: publicVideoID, snippet: {channelId: channelID, title: "Public", publishedAt: "2026-11-10T12:00:00Z"}, status: {privacyStatus: "public"}}]});
    if (url.endsWith("/rpc/record_youtube_campaign_media_snapshot")) return jsonResponse(JSON.parse(init.body).p_rows.length);
    throw new Error(`unexpected request: ${url}`);
  }});
  const result = await handler(apiRequest({action: "refresh_daily_posts", connection_id: connectionID}, {origin: "https://join-cosign.com"}));
  assert.equal(result.status, 200);
  assert.deepEqual(seen, [{p_creator_user_id: ownerID, p_connection_id: connectionID}]);
  assert.equal((await result.json()).post_count, 1);
  assert.equal((await handler(apiRequest({action: "refresh_daily_posts", connection_id: connectionID, deal_id: dealID}))).status, 400);
  assert.equal((await handler(apiRequest({action: "refresh", connection_id: connectionID, deal_id: dealID}))).status, 503);

  let providerCalled = false;
  const denied = createYouTubeCampaignPostSyncHandler({env, now, fetcher: async (input) => {
    const url = String(input);
    if (url.endsWith("/auth/v1/user")) return jsonResponse({id: ownerID});
    if (url.endsWith("/rpc/begin_youtube_campaign_media_sync")) return jsonResponse({status: "connection_unavailable"});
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
      if (url.endsWith("/rpc/begin_youtube_campaign_media_sync_for_deal")) {
        assert.equal(init.headers.Authorization, "Bearer service-role-test");
        assert.deepEqual(JSON.parse(init.body), {
          p_creator_user_id: ownerID,
          p_connection_id: connectionID,
          p_deal_id: dealID,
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
      if (url.endsWith("/rpc/record_youtube_campaign_media_snapshot")) {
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
      if (url.endsWith("/rpc/begin_youtube_campaign_media_sync_for_deal")) {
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
