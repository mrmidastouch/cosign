import assert from "node:assert/strict";
import test from "node:test";
import { ApplicationAcceptSession } from "../src/lib/application-accept-session.ts";
import { acceptBrandApplication } from "../src/lib/supabase/brand-applicants.ts";

const applicationId = "22222222-2222-4222-8222-222222222222";
const requestId = "33333333-3333-4333-8333-333333333333";
const dealId = "44444444-4444-4444-8444-444444444444";

test("lost Accept response reuses the exact key to prove the original deal", async () => {
  const sent = [];
  let first = true;
  const session = new ApplicationAcceptSession(async (attempt) => {
    sent.push({ ...attempt });
    if (first) { first = false; throw new Error("response lost"); }
    return dealId;
  }, async () => "accepted", () => requestId);
  await assert.rejects(session.accept(applicationId, "submitted"), /response lost/);
  assert.equal(session.hasPendingResult, true);
  await assert.rejects(session.accept(applicationId, "submitted"), /Resolve the previous/);
  assert.equal(await session.retryPending(), dealId);
  assert.equal(session.hasPendingResult, false);
  assert.deepEqual(sent, [
    { applicationId, expectedState: "submitted", requestId },
    { applicationId, expectedState: "submitted", requestId },
  ]);
});

test("unavailable reconciliation keeps the original Accept attempt", async () => {
  let sends = 0;
  const session = new ApplicationAcceptSession(async () => {
    sends++;
    throw new Error("unknown result");
  }, async () => { throw new Error("state unavailable"); });
  await assert.rejects(session.accept(applicationId, "under_review"), /unknown result/);
  await assert.rejects(session.retryPending(), /state unavailable/);
  assert.equal(sends, 1);
  assert.equal(session.hasPendingResult, true);
});

test("definitive capacity failure releases the Accept attempt", async () => {
  const session = new ApplicationAcceptSession(async () => {
    throw { code: "55000" };
  }, async () => "submitted");
  await assert.rejects(session.accept(applicationId, "submitted"),
    (error) => error.code === "55000");
  assert.equal(session.hasPendingResult, false);
});

test("Accept RPC sends the pinned application, state, and request key", async () => {
  const calls = [];
  const client = { rpc: async (name, args) => {
    calls.push({ name, args });
    return { data: dealId, error: null };
  } };
  assert.equal(await acceptBrandApplication(client, {
    applicationId, expectedState: "under_review", requestId,
  }), dealId);
  assert.deepEqual(calls, [{ name: "accept_campaign_application", args: {
    p_application_id: applicationId, p_expected_state: "under_review",
    p_request_id: requestId,
  } }]);
  await assert.rejects(acceptBrandApplication(client, {
    applicationId, expectedState: "passed", requestId,
  }), /Invalid application decision/);
  assert.equal(calls.length, 1);
});
