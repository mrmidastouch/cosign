import assert from "node:assert/strict";
import test from "node:test";
import { CampaignOutreachSendSession } from "../src/lib/campaign-outreach-send-session.ts";
import { sendCampaignOutreachOffer } from "../src/lib/supabase/campaign-outreach.ts";

const uuid = (digit) => `${digit.repeat(8)}-${digit.repeat(4)}-4${digit.repeat(3)}-8${digit.repeat(3)}-${digit.repeat(12)}`;
const request = {
  workspaceId: uuid("1"), campaignId: uuid("2"), expectedVersion: 7,
  creatorProfileId: uuid("3"), requestId: uuid("4"), messageId: uuid("5"),
  message: "  We would like to invite you.  ",
};

test("outreach RPC sends normalized text and validates the canonical deal ID", async () => {
  let call;
  const client = { rpc: async (name, args) => {
    call = { name, args };
    return { data: uuid("6"), error: null };
  } };
  assert.equal(await sendCampaignOutreachOffer(client, request), uuid("6"));
  assert.equal(call.name, "send_campaign_outreach_offer");
  assert.deepEqual(call.args, {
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
  const client = { rpc: async () => { called = true; return { data: uuid("6"), error: null }; } };
  await assert.rejects(sendCampaignOutreachOffer(client, { ...request, campaignId: "bad" }), /Invalid/);
  await assert.rejects(sendCampaignOutreachOffer(client, { ...request, expectedVersion: 0 }), /Invalid/);
  await assert.rejects(sendCampaignOutreachOffer(client, { ...request, message: "  " }), /Invalid/);
  assert.equal(called, false);
  await assert.rejects(sendCampaignOutreachOffer({ rpc: async () => ({
    data: "not-a-deal-id", error: null,
  }) }, request), /not confirmed/);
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
