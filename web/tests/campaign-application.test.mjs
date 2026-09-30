import assert from "node:assert/strict";
import test from "node:test";
import { CampaignApplicationSession } from "../src/lib/campaign-application-session.ts";
import {
  eligibleApplicationAccounts, hasDuplicateApplicationPlatforms,
  missingRequiredAccountPairs, wouldDuplicateApplicationPlatform,
} from "../src/lib/campaign-application-eligibility.ts";
import {
  getApplicationReceipt, submitCampaignApplication,
} from "../src/lib/supabase/applications.ts";

const applicationId = "11111111-1111-4111-8111-111111111111";
const base = {
  campaignId: "22222222-2222-4222-8222-222222222222",
  expectedPublishedVersion: 3,
  selectedConnectionIds: ["account-a"],
  pitch: "I can create this",
};

test("an unknown submission keeps its full input and exact request key", async () => {
  const sent = [];
  let first = true;
  const mutableInput = { ...base, selectedConnectionIds: ["account-a"] };
  const session = new CampaignApplicationSession(async (attempt) => {
    sent.push({ ...attempt, selectedConnectionIds: [...attempt.selectedConnectionIds] });
    if (first) {
      first = false;
      throw new Error("response lost");
    }
    return applicationId;
  }, async (campaignId, version) => {
    assert.deepEqual([campaignId, version], [base.campaignId, 3]);
    return applicationId;
  }, () => "same-request-key");
  await assert.rejects(session.submit(mutableInput), /response lost/);
  mutableInput.selectedConnectionIds.push("account-b");
  await assert.rejects(session.submit(mutableInput), /Resolve the previous/);
  assert.equal(await session.retryPending(), applicationId);
  assert.equal(session.hasPendingResult, false);
  assert.deepEqual(sent, [
    { ...base, selectedConnectionIds: ["account-a"], requestId: "same-request-key" },
    { ...base, selectedConnectionIds: ["account-a"], requestId: "same-request-key" },
  ]);
});

test("a receipt read cannot by itself confirm a different request", async () => {
  let sends = 0;
  const session = new CampaignApplicationSession(async () => {
    sends++;
    throw new Error("network unavailable");
  }, async () => applicationId, () => "same-key");
  await assert.rejects(session.submit(base), /network unavailable/);
  await assert.rejects(session.retryPending(), /network unavailable/);
  assert.equal(sends, 2);
  assert.equal(session.hasPendingResult, true);
});

test("a failed receipt read preserves the original attempt without resending", async () => {
  let sends = 0;
  const session = new CampaignApplicationSession(async () => {
    sends++;
    throw new Error("response lost");
  }, async () => { throw new Error("read unavailable"); });
  await assert.rejects(session.submit(base), /response lost/);
  await assert.rejects(session.retryPending(), /read unavailable/);
  assert.equal(sends, 1);
  assert.equal(session.hasPendingResult, true);
});

test("a definitive server rejection releases the attempt for correction", async () => {
  let id = 0;
  const session = new CampaignApplicationSession(async (attempt) => {
    if (attempt.pitch === "invalid") throw { code: "22023" };
    return applicationId;
  }, async () => null, () => `key-${++id}`);
  await assert.rejects(session.submit({ ...base, pitch: "invalid" }),
    (error) => error.code === "22023");
  assert.equal(session.hasPendingResult, false);
  assert.equal(await session.submit(base), applicationId);
  assert.equal(id, 2);
});

test("eligibility uses only provider verified accounts of the required type", () => {
  const connection = (id, platform, state = "healthy", verified = "2026-09-25") => ({
    id, platform, state, ownership_verified_at: verified,
  });
  const connections = [
    connection("shop", "tiktok_shop"),
    connection("instagram", "instagram", "sync_pending"),
    connection("unverified", "tiktok_shop", "healthy", null),
    connection("revoked", "tiktok_shop", "revoked"),
  ];
  assert.deepEqual(eligibleApplicationAccounts({ campaign_type: "tiktok_shop", ugc: null },
    connections).accounts.map((account) => account.id), ["shop"]);
  assert.deepEqual(eligibleApplicationAccounts({ campaign_type: "meta_ads", ugc: null },
    connections).accounts.map((account) => account.id), ["instagram"]);
  assert.deepEqual(eligibleApplicationAccounts({ campaign_type: "ugc",
    ugc: { required_platform: "TikTok Shop" } }, connections).accounts.map((account) => account.id),
  ["shop"]);
  assert.equal(eligibleApplicationAccounts({ campaign_type: "ugc",
    ugc: { required_platform: "unknown provider" } }, connections).ruleAvailable, false);
  assert.equal(eligibleApplicationAccounts({ campaign_type: "ugc",
    ugc: { required_platform: null } }, connections).accountRequired, false);
});

test("applications allow different platforms and only the required platform pair", () => {
  const accounts = [
    { id: "instagram-one", platform: "instagram" },
    { id: "instagram-two", platform: "instagram" },
    { id: "instagram-three", platform: "instagram" },
    { id: "tiktok-one", platform: "tiktok" },
  ];
  assert.equal(hasDuplicateApplicationPlatforms(
    ["instagram-one", "tiktok-one"], accounts), false);
  assert.equal(hasDuplicateApplicationPlatforms(
    ["instagram-one", "instagram-two"], accounts), true);
  assert.equal(wouldDuplicateApplicationPlatform(
    ["instagram-one"], "instagram-two", accounts), true);
  assert.equal(wouldDuplicateApplicationPlatform(
    ["instagram-one"], "tiktok-one", accounts), false);
  assert.equal(hasDuplicateApplicationPlatforms(
    ["instagram-one", "instagram-two"], accounts, ["instagram"]), false);
  assert.equal(wouldDuplicateApplicationPlatform(
    ["instagram-one"], "instagram-two", accounts, ["instagram"]), false);
  assert.equal(wouldDuplicateApplicationPlatform(
    ["instagram-one", "instagram-two"], "instagram-three", accounts, ["instagram"]), true);
  assert.deepEqual(missingRequiredAccountPairs(
    ["instagram-one"], accounts, ["instagram"]), ["instagram"]);
  assert.deepEqual(missingRequiredAccountPairs(
    ["instagram-one", "instagram-two"], accounts, ["instagram"]), []);
  assert.equal(hasDuplicateApplicationPlatforms(
    ["instagram-one", "instagram-two", "instagram-three"], accounts, ["instagram"]), true);
});

test("submission and own receipt call only the narrow authenticated RPCs", async () => {
  const calls = [];
  const client = { rpc: async (operation, args) => {
    calls.push({ operation, args });
    return { data: operation === "get_application_receipt" ? null : applicationId, error: null };
  } };
  assert.equal(await submitCampaignApplication(client, { ...base, requestId: "request-key" }),
    applicationId);
  assert.equal(await getApplicationReceipt(client, base.campaignId, 3), null);
  assert.deepEqual(calls, [
    { operation: "submit_campaign_application", args: {
      p_campaign_id: base.campaignId, p_expected_published_version: 3,
      p_selected_connection_ids: ["account-a"], p_pitch: base.pitch,
      p_request_id: "request-key",
    } },
    { operation: "get_application_receipt", args: {
      p_campaign_id: base.campaignId, p_campaign_version: 3,
    } },
  ]);
});
