import assert from "node:assert/strict";
import test from "node:test";
import {
  createCreatorPerformanceHandler,
  creatorPerformanceInternals,
} from "../../_shared/creator-performance.mjs";
import { tiktokConnectionInternals as TikTok } from "../../_shared/tiktok-connection.mjs";

const ownerID = "11111111-1111-4111-8111-111111111111";
const connectionID = "22222222-2222-4222-8222-222222222222";
const dealID = "33333333-3333-4333-8333-333333333333";
const providerAccountID = "1234567890123456789";
const tokenKey = btoa(String.fromCharCode(...new Uint8Array(32).fill(4)));
const requestTime = Date.parse("2026-11-18T12:00:00.000Z");

function env(overrides = {}) {
  return {
    COSIGN_TIKTOK_ENABLED: "true",
    COSIGN_TIKTOK_VIDEO_LIST_ENABLED: "true",
    COSIGN_TIKTOK_CLIENT_KEY: "staging-client-key",
    COSIGN_TIKTOK_CLIENT_SECRET: "staging-client-secret",
    COSIGN_TIKTOK_TOKEN_ENCRYPTION_KEY: tokenKey,
    SUPABASE_URL: "https://staging-project.supabase.co",
    SUPABASE_PUBLISHABLE_KEY: "sb_publishable_test",
    SUPABASE_SERVICE_ROLE_KEY: "service-role-test",
    ...overrides,
  };
}

function manualRequest(body = { action: "refresh", connection_id: connectionID }) {
  return new Request("https://staging-project.supabase.co/functions/v1/creator-performance", {
    method: "POST",
    headers: { authorization: "Bearer creator-session", "content-type": "application/json" },
    body: JSON.stringify(body),
  });
}

function campaignRequest() {
  return manualRequest({ action: "refresh_campaign_posts", connection_id: connectionID, deal_id: dealID });
}

test("TikTok video.list gate blocks manual and scheduled feeds before RPCs when disabled", async () => {
  let calls = 0;
  const disabledEnv = env({
    COSIGN_TIKTOK_VIDEO_LIST_ENABLED: "false",
    COSIGN_BACKEND_ENV: "staging",
    COSIGN_TIKTOK_SCHEDULED_SYNC_ENABLED: "true",
    COSIGN_TIKTOK_SCHEDULED_SYNC_SECRET: "approved-worker-secret-with-at-least-32-chars",
  });
  const handler = createCreatorPerformanceHandler({
    env: disabledEnv,
    fetcher: async () => {
      calls += 1;
      throw new Error("provider and database must not be reached");
    },
  });
  const manual = await handler(manualRequest());
  assert.equal(manual.status, 503);
  assert.deepEqual(await manual.json(), { error: "provider_not_configured" });
  const campaign = await handler(campaignRequest());
  assert.equal(campaign.status, 503);
  assert.deepEqual(await campaign.json(), { error: "provider_not_configured" });

  const scheduled = await handler(new Request(
    "https://staging-project.supabase.co/functions/v1/creator-performance",
    {
      method: "POST",
      headers: { authorization: "Bearer approved-worker-secret-with-at-least-32-chars", "content-type": "application/json" },
      body: JSON.stringify({ action: "scheduled_refresh" }),
    },
  ));
  assert.equal(scheduled.status, 503);
  assert.deepEqual(await scheduled.json(), { error: "scheduled_sync_not_configured" });
  assert.equal(calls, 0);
});

test("TikTok campaign refresh requires the deal and preserves the general request contract", async () => {
  const handler = createCreatorPerformanceHandler({
    env: env(),
    fetcher: async () => assert.fail("an invalid refresh request must stop before fetching"),
  });
  for (const body of [
    { action: "refresh_campaign_posts", connection_id: connectionID },
    { action: "refresh_campaign_posts", connection_id: connectionID, deal_id: "invalid" },
    { action: "refresh", connection_id: connectionID, deal_id: dealID },
  ]) {
    const response = await handler(manualRequest(body));
    assert.equal(response.status, 400);
    assert.deepEqual(await response.json(), { error: "invalid_request" });
  }
});

test("TikTok campaign refresh stops locally when selection or the scoped RPC is unavailable", async () => {
  const config = TikTok.tiktokConfiguration(env());
  for (const missingRPC of [false, true]) {
    const calls = [];
    const handler = createCreatorPerformanceHandler({
      env: env(),
      fetcher: async (input, options) => {
        const url = String(input);
        calls.push(new URL(url).pathname);
        if (url === `${config.supabaseURL}/auth/v1/user`) return Response.json({ id: ownerID });
        if (url === `${config.supabaseURL}/rest/v1/rpc/begin_tiktok_performance_sync_for_deal`) {
          assert.deepEqual(JSON.parse(options.body), {
            p_creator_user_id: ownerID, p_connection_id: connectionID, p_deal_id: dealID,
          });
          return missingRPC ? Response.json({ code: "PGRST202" }, { status: 404 })
            : Response.json({ status: "campaign_post_tracking_unavailable" });
        }
        assert.fail("the scoped refresh must stop before another database or TikTok call");
      },
    });
    const response = await handler(campaignRequest());
    assert.equal(response.status, missingRPC ? 503 : 404);
    assert.deepEqual(await response.json(), {
      error: missingRPC ? "performance_unavailable" : "campaign_post_tracking_unavailable",
    });
    assert.deepEqual(calls, ["/auth/v1/user", "/rest/v1/rpc/begin_tiktok_performance_sync_for_deal"]);
  }
});

test("TikTok basic-profile connections cannot refresh performance without video.list", async () => {
  const config = TikTok.tiktokConfiguration(env());
  const calls = [];
  const handler = createCreatorPerformanceHandler({
    env: env(),
    fetcher: async (input) => {
      const url = String(input);
      calls.push(url);
      if (url === `${config.supabaseURL}/auth/v1/user`) return Response.json({ id: ownerID });
      if (url === `${config.supabaseURL}/rest/v1/rpc/begin_tiktok_performance_sync`) {
        return Response.json({ status: "permission_required" });
      }
      throw new Error(`unexpected_request:${url}`);
    },
  });
  const response = await handler(manualRequest());
  assert.equal(response.status, 409);
  assert.deepEqual(await response.json(), { error: "permission_required" });
  assert.equal(calls.some((url) => url.includes("tiktokapis.com")), false);
});

test("TikTok video.list refresh stores only provider-returned read metrics", async () => {
  assert.ok(creatorPerformanceInternals.providerVideo({
    id: "7654321098765432101",
    create_time: Math.floor(Date.parse("2026-11-17T12:00:00.000Z") / 1000),
    share_url: "https://www.tiktok.com/@creator/video/7654321098765432101",
    view_count: 100, like_count: 10, comment_count: 2, share_count: 1,
  }));
  const config = TikTok.tiktokConfiguration(env());
  const token = {
    access_token: "tiktok-access-token-test-only",
    refresh_token: "tiktok-refresh-token-test-only",
    open_id: providerAccountID,
    scopes: ["user.info.basic", "video.list"],
    access_expires_at: new Date(requestTime + 3_600_000).toISOString(),
    refresh_expires_at: new Date(requestTime + 30 * 86_400_000).toISOString(),
  };
  const encrypted = await TikTok.encryptTokenBundle(
    config.encryptionKey, ownerID, providerAccountID, token,
  );
  const calls = [];
  let failedSync;
  const handler = createCreatorPerformanceHandler({
    env: env(),
    now: () => requestTime,
    fetcher: async (input, options = {}) => {
      const url = String(input);
      calls.push({ url, options });
      if (url === `${config.supabaseURL}/auth/v1/user`) {
        return Response.json({ id: ownerID });
      }
      if (url === `${config.supabaseURL}/rest/v1/rpc/begin_tiktok_performance_sync`
          || url === `${config.supabaseURL}/rest/v1/rpc/begin_tiktok_performance_sync_for_deal`) {
        const campaign = url.endsWith("_for_deal");
        assert.deepEqual(JSON.parse(options.body), {
          p_creator_user_id: ownerID, p_connection_id: connectionID,
          ...(campaign ? { p_deal_id: dealID } : {}),
        });
        return Response.json({
          status: "ready",
          provider_account_id: providerAccountID,
          granted_scopes: ["user.info.basic", "video.list"],
          encrypted_tokens: encrypted.encrypted_tokens,
          nonce: encrypted.nonce,
          access_expires_at: token.access_expires_at,
          refresh_expires_at: token.refresh_expires_at,
        });
      }
      if (url.startsWith("https://open.tiktokapis.com/v2/video/list/?")) {
        assert.equal(options.method, "POST");
        assert.equal(options.headers.Authorization, `Bearer ${token.access_token}`);
        const body = JSON.parse(options.body);
        assert.equal(body.max_count, 20);
        assert.equal("fields" in body, false);
        return Response.json({
          error: { code: "ok" },
          data: {
            videos: [{
              id: "7654321098765432101",
              create_time: Math.floor(Date.parse("2026-11-17T12:00:00.000Z") / 1000),
              share_url: "https://www.tiktok.com/@creator/video/7654321098765432101",
              view_count: 100,
              like_count: 10,
              comment_count: 2,
              share_count: 1,
            }],
            has_more: false,
          },
        });
      }
      if (url === `${config.supabaseURL}/rest/v1/rpc/record_tiktok_performance_snapshot_with_coverage`) {
        const body = JSON.parse(options.body);
        assert.equal(body.p_creator_user_id, ownerID);
        assert.equal(body.p_connection_id, connectionID);
        assert.equal(body.p_provider_account_id, providerAccountID);
        assert.deepEqual(body.p_granted_scopes, ["user.info.basic", "video.list"]);
        assert.equal(body.p_feed_coverage_complete, true);
        assert.deepEqual(body.p_videos, [{
          content_id: "7654321098765432101",
          content_url: "https://www.tiktok.com/@creator/video/7654321098765432101",
          content_created_at: "2026-11-17T12:00:00.000Z",
          view_count: 100,
          like_count: 10,
          comment_count: 2,
          share_count: 1,
        }]);
        return Response.json(1);
      }
      if (url === `${config.supabaseURL}/rest/v1/rpc/fail_tiktok_performance_sync`) {
        failedSync = JSON.parse(options.body);
        return Response.json(true);
      }
      throw new Error(`unexpected_request:${url}`);
    },
  });
  const response = await handler(manualRequest());
  const result = await response.json();
  assert.equal(response.status, 200, JSON.stringify({ result, failedSync, calls: calls.map(({ url }) => url) }));
  assert.deepEqual(result, {
    ok: true,
    platform: "tiktok",
    video_count: 1,
    feed_coverage_complete: true,
    reporting_period: "lifetime_snapshot",
    refreshed_at: new Date(requestTime).toISOString(),
  });
  const campaignResponse = await handler(campaignRequest());
  assert.equal(campaignResponse.status, 200);
  assert.deepEqual(await campaignResponse.json(), { ...result, deal_id: dealID, connection_id: connectionID });
  assert.equal(calls.some(({ url }) => /publish|upload|post\/publish/i.test(url)), false);
});


test("only manual TikTok metrics refresh selects daily evidence writer", async () => {
  const base = env({SUPABASE_URL:'https://uezrfdruqotvwzlzglqi.supabase.co', COSIGN_BACKEND_ENV:'staging', COSIGN_DAILY_QUEST_METRIC_EVIDENCE_ENABLED:'true', COSIGN_TIKTOK_SCHEDULED_SYNC_ENABLED:'true', COSIGN_TIKTOK_SCHEDULED_SYNC_SECRET:'test-worker-secret-at-least-thirty-two-characters'});
  const config = TikTok.tiktokConfiguration(base);
  const token = {access_token:'test-access', refresh_token:'test-refresh', open_id:providerAccountID, scopes:['user.info.basic','video.list'], access_expires_at:new Date(requestTime+3600000).toISOString(), refresh_expires_at:new Date(requestTime+86400000).toISOString()};
  const encrypted = await TikTok.encryptTokenBundle(config.encryptionKey, ownerID, providerAccountID, token);
  for (const mode of ['manual', 'campaign', 'scheduled']) {
    const writers=[];
    const handler=createCreatorPerformanceHandler({env:base,now:()=>requestTime,fetcher:async (input)=>{
      const url=new URL(String(input));
      if (url.pathname==='/auth/v1/user') return Response.json({id:ownerID});
      if (url.pathname.endsWith('/claim_due_tiktok_performance_syncs')) return Response.json([{creator_user_id:ownerID,connection_id:connectionID,lease_token:'44444444-4444-4444-8444-444444444444'}]);
      if (url.pathname.includes('/begin_tiktok_performance_sync')) return Response.json({status:'ready',provider_account_id:providerAccountID,granted_scopes:token.scopes,encrypted_tokens:encrypted.encrypted_tokens,nonce:encrypted.nonce,access_expires_at:token.access_expires_at,refresh_expires_at:token.refresh_expires_at});
      if (url.hostname==='open.tiktokapis.com') return Response.json({error:{code:'ok'},data:{videos:[{id:'7654321098765432101',create_time:Math.floor(requestTime/1000)-60,share_url:'https://www.tiktok.com/@creator/video/7654321098765432101',view_count:1,like_count:0,comment_count:0,share_count:0}],has_more:false}});
      if (url.pathname.includes('/record_tiktok_performance_snapshot')) {writers.push(url.pathname.split('/').at(-1));return Response.json(1);}
      if (url.pathname.endsWith('/finish_tiktok_performance_scheduled_sync')) return Response.json(true);
      throw new Error(`unexpected_request:${url.pathname}`);
    }});
    const request=mode==='scheduled' ? new Request('https://uezrfdruqotvwzlzglqi.supabase.co/functions/v1/creator-performance',{method:'POST',headers:{authorization:'Bearer test-worker-secret-at-least-thirty-two-characters','content-type':'application/json'},body:JSON.stringify({action:'scheduled_refresh'})}) : mode==='campaign' ? campaignRequest() : manualRequest();
    const response=await handler(request);
    assert.equal(response.status,200,mode);
    assert.deepEqual(writers,[mode==='manual'?'record_tiktok_performance_snapshot_with_daily_evidence':'record_tiktok_performance_snapshot_with_coverage']);
  }
});
