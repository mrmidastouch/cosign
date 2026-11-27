import assert from "node:assert/strict";
import test from "node:test";
import {
  createInstagramPerformanceHandler,
  instagramPerformanceInternals,
} from "../../_shared/instagram-performance.mjs";

const ownerID = "11111111-1111-4111-8111-111111111111";
const connectionID = "22222222-2222-4222-8222-222222222222";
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
      if (url === `${config.supabaseURL}/rest/v1/rpc/begin_instagram_performance_sync`) {
        return Response.json({
          status: "ready",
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
      if (url === `${config.supabaseURL}/rest/v1/rpc/finish_instagram_performance_sync`) {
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
      if (url === `${configuration.supabaseURL}/rest/v1/rpc/begin_instagram_performance_sync`) {
        return Response.json({
          status: "ready",
          provider_account_id: providerAccountID,
          app_scoped_user_id: integrationUserID,
          granted_scopes: ["instagram_basic"],
          encrypted_tokens: encrypted.encrypted_tokens,
          nonce: encrypted.nonce,
          access_expires_at: "2026-11-18T13:00:00.000Z",
        });
      }
      if (url === `${configuration.supabaseURL}/rest/v1/rpc/fail_instagram_performance_sync`) {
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


test("manual Instagram refresh selects evidence writer only when enabled", async () => {
  const config=instagramPerformanceInternals.configuration(env());
  const encrypted=await instagramPerformanceInternals.encryptTokenBundle(config,ownerID,providerAccountID,{access_token:'synthetic-instagram-access-token',app_scoped_user_id:integrationUserID,client_business_id:'17841400000000003',config_id:'123456789012345',scopes:['instagram_basic']});
  for (const enabled of [false,true]) {
    const writers=[];
    const handler=createInstagramPerformanceHandler({env:env({COSIGN_DAILY_QUEST_METRIC_EVIDENCE_ENABLED:String(enabled)}),now:()=>new Date('2026-11-18T12:00:00.000Z'),fetcher:async (input)=>{
      const url=new URL(String(input));
      if (url.pathname==='/auth/v1/user') return Response.json({id:ownerID});
      if (url.pathname.endsWith('/begin_instagram_performance_sync')) return Response.json({status:'ready',provider_account_id:providerAccountID,app_scoped_user_id:integrationUserID,granted_scopes:['instagram_basic'],encrypted_tokens:encrypted.encrypted_tokens,nonce:encrypted.nonce,access_expires_at:'2027-01-01T00:00:00.000Z'});
      if (url.hostname==='graph.facebook.com') return Response.json({id:providerAccountID,username:'creator',followers_count:0,media_count:0});
      if (url.pathname.includes('/finish_instagram_performance_sync')) {writers.push(url.pathname.split('/').at(-1));return Response.json(true);}
      throw new Error(`unexpected_request:${url.pathname}`);
    }});
    const response=await handler(new Request(`${config.supabaseURL}/functions/v1/instagram-performance`,{method:'POST',headers:{authorization:'Bearer creator-session','content-type':'application/json'},body:JSON.stringify({action:'refresh',connection_id:connectionID})}));
    assert.equal(response.status,200);
    assert.deepEqual(writers,[enabled?'finish_instagram_performance_sync_with_daily_evidence':'finish_instagram_performance_sync']);
  }
});
