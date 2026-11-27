import assert from "node:assert/strict";
import test from "node:test";
import { ApplicationReviewSession } from "../src/lib/application-review-session.ts";
import { markBrandApplicationUnderReview } from "../src/lib/supabase/brand-applicants.ts";

const applicationId = "22222222-2222-4222-8222-222222222222";
const workspaceId = "11111111-1111-4111-8111-111111111111";
const requestId = "33333333-3333-4333-8333-333333333333";
const attempt = { applicationId, brandWorkspaceId: workspaceId,
  campaignVersion: 2, expectedState: "submitted", requestId };

test("lost review-update response retries the same authenticated attempt", async () => {
  const sent = [];
  let first = true;
  const session = new ApplicationReviewSession(async (value) => {
    sent.push({ ...value });
    if (first) { first = false; throw new Error("response lost"); }
    return "under_review";
  }, async () => "under_review", () => requestId);

  await assert.rejects(session.markUnderReview(applicationId, workspaceId, 2), /response lost/);
  assert.equal(session.hasPendingResult, true);
  await assert.rejects(session.markUnderReview(applicationId, workspaceId, 2), /Resolve the previous/);
  assert.equal(await session.retryPending(), "under_review");
  assert.equal(session.hasPendingResult, false);
  assert.deepEqual(sent, [attempt, attempt]);
});

test("review retry does not resend when reconciliation cannot read state", async () => {
  let sends = 0;
  const session = new ApplicationReviewSession(async () => {
    sends++;
    throw new Error("response lost");
  }, async () => { throw new Error("status unavailable"); }, () => requestId);
  await assert.rejects(session.markUnderReview(applicationId, workspaceId, 2), /response lost/);
  await assert.rejects(session.retryPending(), /status unavailable/);
  assert.equal(sends, 1);
  assert.equal(session.hasPendingResult, true);
});

test("definitive stale-state conflict releases the review attempt", async () => {
  const session = new ApplicationReviewSession(async () => {
    throw { code: "P0001" };
  }, async () => "accepted", () => requestId);
  await assert.rejects(session.markUnderReview(applicationId, workspaceId, 2),
    (error) => error.code === "P0001");
  assert.equal(session.hasPendingResult, false);
});

test("review RPC includes the exact workspace, campaign version, state, and request key", async () => {
  const calls = [];
  const client = { rpc: async (name, args) => {
    calls.push({ name, args });
    return { data: "under_review", error: null };
  } };
  assert.equal(await markBrandApplicationUnderReview(client, attempt), "under_review");
  assert.deepEqual(calls, [{ name: "mark_campaign_application_under_review", args: {
    p_application_id: applicationId, p_brand_workspace_id: workspaceId,
    p_campaign_version: 2, p_expected_state: "submitted", p_request_id: requestId,
  } }]);
  await assert.rejects(markBrandApplicationUnderReview(client,
    { ...attempt, expectedState: "under_review" }), /Invalid application review/);
  assert.equal(calls.length, 1);
});
