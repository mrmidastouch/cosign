import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import test from "node:test";
import {
  CampaignOutreachSendSession, canSubmitCampaignOutreach,
} from "../src/lib/campaign-outreach-send-session.ts";
import {
  listBrandOutreachCampaigns, loadCreatorPrivateCampaignAccess, sendCampaignOutreachOffer,
} from "../src/lib/supabase/campaign-outreach.ts";

const discoverySource = await readFile(new URL(
  "../src/components/brand/brand-creator-discovery.tsx", import.meta.url,
), "utf8");

const uuid = (digit) => `${digit.repeat(8)}-${digit.repeat(4)}-4${digit.repeat(3)}-8${digit.repeat(3)}-${digit.repeat(12)}`;

test("invite-only eligibility reads the exact Creator and workspace and requires a confirmed boolean", async () => {
  const workspaceId = uuid("1");
  const creatorProfileId = uuid("2");
  const calls = [];
  const makeClient = (data) => ({ rpc: async (name, args) => { calls.push({ name, args }); return { data }; } });
  assert.equal(await loadCreatorPrivateCampaignAccess(makeClient({ private_campaign_access: true }), workspaceId, creatorProfileId), true);
  assert.equal(await loadCreatorPrivateCampaignAccess(makeClient({ private_campaign_access: false }), workspaceId, creatorProfileId), false);
  assert.deepEqual(calls[0], { name: "get_brand_creator_invite_eligibility", args: {
    p_workspace_id: workspaceId, p_creator_profile_id: creatorProfileId,
  } });
  await assert.rejects(loadCreatorPrivateCampaignAccess(makeClient({ rank_name: "Featured" }), workspaceId, creatorProfileId), /not confirmed/);
  await assert.rejects(loadCreatorPrivateCampaignAccess(makeClient(null), "invalid", creatorProfileId), /Invalid/);
  assert.equal(calls.length, 3);
});
const request = {
  expectedActorId: uuid("7"),
  workspaceId: uuid("1"), campaignId: uuid("2"), expectedVersion: 7,
  creatorProfileId: uuid("3"), requestId: uuid("4"), messageId: uuid("5"),
  message: "  We would like to invite you.  ",
};

test("outreach message limit counts Unicode code points", async () => {
  const body = "😀".repeat(4000);
  const client = {auth: {getUser: async () => ({data: {user: {id: request.expectedActorId}}, error: null})},
    rpc: async (_name, args) => { assert.equal(args.p_message, body); return {data: uuid("6"), error: null}; }};
  assert.equal(await sendCampaignOutreachOffer(client, {...request, message: body}), uuid("6"));
  await assert.rejects(sendCampaignOutreachOffer(client, {...request, message: body + "😀"}), /Invalid/);
});

test("Brand outreach submit state requires a valid campaign and message but preserves retries", () => {
  const ready = {
    busy: false, hasPendingAttempt: false,
    campaignId: request.campaignId, campaignVersion: request.expectedVersion,
    message: "We would like to invite you.",
  };
  assert.equal(canSubmitCampaignOutreach(ready), true);
  assert.equal(canSubmitCampaignOutreach({ ...ready, busy: true }), false);
  assert.equal(canSubmitCampaignOutreach({ ...ready, campaignId: "" }), false);
  assert.equal(canSubmitCampaignOutreach({ ...ready, campaignVersion: null }), false);
  assert.equal(canSubmitCampaignOutreach({ ...ready, message: "  \n" }), false);
  assert.equal(canSubmitCampaignOutreach({ ...ready, message: "x".repeat(4_001) }), false);
  assert.equal(canSubmitCampaignOutreach({
    ...ready, hasPendingAttempt: true, campaignId: "", campaignVersion: null,
  }), true);
  assert.match(discoverySource, /disabled=\{!canSubmit\}/);
  assert.match(discoverySource, /Choose a campaign/);
  assert.match(discoverySource, /Choose a published campaign before sending\./);
  assert.match(discoverySource, /\(\(campaignState === "ready" && campaigns\.length > 0\) \|\| canRetry\) && !dealId && <form/,
    "A saved exact retry stays available after a failed refresh of a known catalog.");
});

test("outreach uses the scoped catalog and carries the exact cursor across pages", async () => {
  const campaigns = Array.from({ length: 51 }, (_, index) => ({
    campaign_id: `11111111-1111-4111-8111-${String(index + 1).padStart(12, "0")}`,
    campaign_type: "ugc", visibility: "public", title: `Published brief ${index}`,
    published_version: 2, updated_at: "2026-11-25T14:00:00.123456Z",
  }));
  const calls = [];
  const client = { rpc: async (name, args) => {
    assert.equal(name, "list_brand_outreach_campaigns");
    calls.push(args);
    return { data: calls.length === 1 ? campaigns.slice(0, 50) : campaigns.slice(50), error: null };
  } };
  assert.deepEqual(await listBrandOutreachCampaigns(client, uuid("1"), uuid("7")), { campaigns, legacy: false });
  assert.deepEqual(calls, [
    { p_workspace_id: uuid("1"), p_before_at: null, p_before_id: null, p_limit: 50 },
    { p_workspace_id: uuid("1"), p_before_at: campaigns[49].updated_at, p_before_id: campaigns[49].campaign_id, p_limit: 50 },
  ]);
});

test("older outreach backends check active owner membership before offering campaigns", async () => {
  const rpcCalls = [];
  const membership = [];
  let role = "member";
  const campaign = {
    campaign_id: uuid("2"), campaign_type: "ugc", visibility: "public", campaign_state: "published",
    title: "Published brief", latest_version: 2, published_version: 1,
    applicant_count: 0, pending_review_count: 0, updated_at: "2026-11-25T14:00:00Z",
  };
  const query = {
    select: () => query,
    eq: (field, value) => { membership.push([field, value]); return query; },
    is: (field, value) => { membership.push([field, value]); return query; },
    maybeSingle: async () => ({ data: { role }, error: null }),
  };
  const client = {
    from: (name) => { assert.equal(name, "brand_memberships"); return query; },
    rpc: async (name) => {
      rpcCalls.push(name);
      return name === "list_brand_outreach_campaigns"
        ? { data: null, error: { code: "PGRST202" } }
        : { data: [campaign, { ...campaign, campaign_id: uuid("3"), campaign_state: "draft" }], error: null };
    },
  };
  assert.equal(await listBrandOutreachCampaigns(client, uuid("1"), uuid("7")), null);
  assert.deepEqual(rpcCalls, ["list_brand_outreach_campaigns"]);
  assert.deepEqual(membership, [["workspace_id", uuid("1")], ["user_id", uuid("7")], ["revoked_at", null]]);
  role = "owner";
  const ownerCatalog = await listBrandOutreachCampaigns(client, uuid("1"), uuid("7"));
  assert.equal(ownerCatalog.legacy, true);
  assert.deepEqual(ownerCatalog.campaigns.map(({ campaign_id }) => campaign_id), [uuid("2")]);
  assert.equal(rpcCalls.at(-1), "list_brand_campaign_summaries");
});

test("outreach RPC sends normalized text and validates the canonical deal ID", async () => {
  let call;
  const client = { auth: { getUser: async () => ({ data: { user: { id: request.expectedActorId } }, error: null }) },
    rpc: async (name, args) => {
    call = { name, args };
    return { data: uuid("6"), error: null };
  } };
  assert.equal(await sendCampaignOutreachOffer(client, request), uuid("6"));
  assert.equal(call.name, "send_campaign_outreach_offer");
  assert.deepEqual(call.args, {
    p_expected_actor_id: request.expectedActorId,
    p_workspace_id: request.workspaceId,
    p_campaign_id: request.campaignId,
    p_expected_version: 7,
    p_creator_profile_id: request.creatorProfileId,
    p_request_id: request.requestId,
    p_message_id: request.messageId,
    p_message: "We would like to invite you.",
  });
});

test("outreach RPC rejects invalid input before sending", async () => {
  let called = false;
  const client = {
    auth: { getUser: async () => ({ data: { user: { id: request.expectedActorId } }, error: null }) },
    rpc: async () => { called = true; return { data: uuid("6"), error: null }; },
  };
  await assert.rejects(sendCampaignOutreachOffer(client, { ...request, campaignId: "bad" }), /Invalid/);
  await assert.rejects(sendCampaignOutreachOffer(client, { ...request, expectedActorId: "bad" }), /Invalid/);
  await assert.rejects(sendCampaignOutreachOffer(client, { ...request, expectedVersion: 0 }), /Invalid/);
  await assert.rejects(sendCampaignOutreachOffer(client, { ...request, message: "  " }), /Invalid/);
  assert.equal(called, false);
  await assert.rejects(sendCampaignOutreachOffer({
    auth: { getUser: async () => ({ data: { user: { id: request.expectedActorId } }, error: null }) },
    rpc: async () => ({
    data: "not-a-deal-id", error: null,
  }) }, request), /not confirmed/);
});

test("outreach RPC rejects a pending actor from a different signed-in session", async () => {
  let called = false;
  const client = {
    auth: { getUser: async () => ({ data: { user: { id: uuid("8") } }, error: null }) },
    rpc: async () => { called = true; return { data: uuid("6"), error: null }; },
  };
  await assert.rejects(sendCampaignOutreachOffer(client, request), /account changed/);
  assert.equal(called, false);
});

test("legacy outreach callers bind to the current authenticated actor", async () => {
  let args;
  const client = {
    auth: { getUser: async () => ({ data: { user: { id: uuid("8") } }, error: null }) },
    rpc: async (_name, value) => { args = value; return { data: uuid("6"), error: null }; },
  };
  const { expectedActorId: _expectedActorId, ...legacyRequest } = request;
  await sendCampaignOutreachOffer(client, legacyRequest);
  assert.equal(args.p_expected_actor_id, uuid("8"));
});

test("uncertain outreach retries preserve exact request IDs and message", async () => {
  const sent = [];
  const saved = [];
  let calls = 0;
  const session = new CampaignOutreachSendSession(async (attempt) => {
    sent.push(attempt);
    calls++;
    if (calls === 1) throw new Error("connection lost");
    return uuid("6");
  }, (() => { let index = 4; return () => uuid(String(++index)); })(),
  (attempt) => saved.push(attempt));
  await assert.rejects(session.sendNew({
    workspaceId: request.workspaceId, campaignId: request.campaignId,
    expectedVersion: request.expectedVersion,
    creatorProfileId: request.creatorProfileId, message: request.message,
  }), /connection lost/);
  const pending = session.pendingAttempt;
  assert.equal(saved[0].requestId, uuid("5"));
  assert.equal(saved[0].messageId, uuid("6"));
  assert.equal(pending.message, "We would like to invite you.");
  assert.equal(await session.retryPending(), uuid("6"));
  assert.deepEqual(sent[0], sent[1]);
  assert.equal(session.pendingAttempt, null);
  assert.equal(saved.at(-1), null);
});

test("restored outreach attempt cannot change identity or message", async () => {
  const session = new CampaignOutreachSendSession(async () => uuid("6"));
  const attempt = { ...request, message: "We would like to invite you." };
  session.restorePending(attempt);
  assert.deepEqual(session.pendingAttempt, attempt);
  assert.throws(() => session.restorePending({ ...attempt, messageId: uuid("7") }), /Invalid/);
  await assert.rejects(session.sendNew({
    workspaceId: request.workspaceId, campaignId: request.campaignId,
    expectedVersion: request.expectedVersion,
    creatorProfileId: request.creatorProfileId, message: request.message,
  }), /previous outreach/);
});

test("definitive outreach rejection clears the retry", async () => {
  const session = new CampaignOutreachSendSession(async () => {
    throw Object.assign(new Error("Creator is no longer available."), { code: "42501" });
  });
  await assert.rejects(session.sendNew({
    workspaceId: request.workspaceId, campaignId: request.campaignId,
    expectedVersion: request.expectedVersion,
    creatorProfileId: request.creatorProfileId, message: request.message,
  }), /no longer available/);
  assert.equal(session.pendingAttempt, null);
});

test("a temporarily denied receipt lookup preserves the original outreach attempt", async () => {
  let hasGrant = false;
  const saved = [];
  const attempt = { ...request, message: request.message.trim() };
  const session = new CampaignOutreachSendSession(async (value) => {
    assert.deepEqual(value, attempt);
    if (!hasGrant) throw Object.assign(new Error("campaign_outreach_unavailable"), { code: "42501" });
    return uuid("6");
  }, undefined, (value) => saved.push(value));
  session.restorePending(attempt);
  await assert.rejects(session.retryPending(), /campaign_outreach_unavailable/);
  assert.deepEqual(session.pendingAttempt, attempt);
  assert.deepEqual(saved, []);
  hasGrant = true;
  assert.equal(await session.retryPending(), uuid("6"));
  assert.deepEqual(saved, [null]);
});
