import assert from "node:assert/strict";
import test from "node:test";
import { ApplicationPassSession } from "../src/lib/application-pass-session.ts";
import {
  loadBrandApplicationState, passBrandApplication,
} from "../src/lib/supabase/brand-applicants.ts";

const campaignId = "11111111-1111-4111-8111-111111111111";
const applicationId = "22222222-2222-4222-8222-222222222222";
const requestId = "33333333-3333-4333-8333-333333333333";

test("unknown Pass result reads state but retries the exact request to prove the decision", async () => {
  const sent = [];
  let first = true;
  const session = new ApplicationPassSession(async (attempt) => {
    sent.push({ ...attempt });
    if (first) { first = false; throw new Error("response lost"); }
    return "passed";
  }, async () => "passed", () => requestId);
  await assert.rejects(session.pass(applicationId, "submitted"), /response lost/);
  assert.equal(session.hasPendingResult, true);
  await assert.rejects(session.pass(applicationId, "submitted"), /Resolve the previous/);
  assert.equal(await session.retryPending(), "passed");
  assert.equal(session.hasPendingResult, false);
  assert.deepEqual(sent, [
    { applicationId, expectedState: "submitted", requestId },
    { applicationId, expectedState: "submitted", requestId },
  ]);
});

test("read failure keeps the original Pass attempt without resending", async () => {
  let sends = 0;
  const session = new ApplicationPassSession(async () => {
    sends++;
    throw new Error("unknown result");
  }, async () => { throw new Error("status unavailable"); });
  await assert.rejects(session.pass(applicationId, "under_review"), /unknown result/);
  await assert.rejects(session.retryPending(), /status unavailable/);
  assert.equal(sends, 1);
  assert.equal(session.hasPendingResult, true);
});

test("server state conflict releases the Pass attempt for a fresh review", async () => {
  const session = new ApplicationPassSession(async () => {
    throw { code: "P0001" };
  }, async () => "accepted");
  await assert.rejects(session.pass(applicationId, "submitted"),
    (error) => error.code === "P0001");
  assert.equal(session.hasPendingResult, false);
});

test("Pass RPC sends the pinned identity, state, and key", async () => {
  const calls = [];
  const client = { rpc: async (name, args) => {
    calls.push({ name, args });
    return { data: "passed", error: null };
  } };
  assert.equal(await passBrandApplication(client, {
    applicationId, expectedState: "under_review", requestId,
  }), "passed");
  assert.deepEqual(calls, [{ name: "pass_campaign_application", args: {
    p_application_id: applicationId, p_expected_state: "under_review",
    p_request_id: requestId,
  } }]);
  await assert.rejects(passBrandApplication(client, {
    applicationId, expectedState: "accepted", requestId,
  }), /Invalid application decision/);
  assert.equal(calls.length, 1);
});

test("Pass reconciliation reads only the expected application and campaign", async () => {
  const client = { from: (table) => {
    assert.equal(table, "campaign_applications");
    return { select: (columns) => {
      assert.equal(columns, "campaign_id,campaign_version,state");
      return { eq: (field, value) => {
        assert.deepEqual([field, value], ["id", applicationId]);
        return { maybeSingle: async () => ({ data: {
          campaign_id: campaignId, campaign_version: 2, state: "passed",
        }, error: null }) };
      } };
    } };
  } };
  assert.equal(await loadBrandApplicationState(client, applicationId, campaignId, 2), "passed");
  await assert.rejects(loadBrandApplicationState(client, applicationId, campaignId, 3),
    /not confirmed/);
});
