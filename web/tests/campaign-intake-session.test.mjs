import assert from "node:assert/strict";
import test from "node:test";
import { CampaignIntakeSession } from "../src/lib/campaign-intake-session.ts";
import {
  loadOwnCampaignIntake, setCampaignApplicationIntake,
} from "../src/lib/supabase/campaigns.ts";

test("unknown pause reads authoritative state then reuses the original request", async () => {
  const attempts = [];
  let first = true;
  const session = new CampaignIntakeSession(async (attempt) => {
    attempts.push({ ...attempt });
    if (first) {
      first = false;
      throw new Error("response lost");
    }
    return "paused";
  }, async () => ({ state: "published", publishedVersion: 4, intake: "paused" }),
  () => "same-key");
  await assert.rejects(session.transition(4, "open"), /response lost/);
  await assert.rejects(session.transition(4, "paused"), /Resolve the previous/);
  assert.equal(await session.retryPending(), "paused");
  assert.equal(session.hasPendingResult, false);
  assert.deepEqual(attempts, [
    { expectedPublishedVersion: 4, expectedIntake: "open", nextIntake: "paused", requestId: "same-key" },
    { expectedPublishedVersion: 4, expectedIntake: "open", nextIntake: "paused", requestId: "same-key" },
  ]);
});

test("a read failure keeps the request without resending", async () => {
  let sends = 0;
  const session = new CampaignIntakeSession(async () => {
    sends++;
    throw new Error("unknown result");
  }, async () => { throw new Error("read unavailable"); });
  await assert.rejects(session.transition(2, "paused"), /unknown result/);
  await assert.rejects(session.retryPending(), /read unavailable/);
  assert.equal(sends, 1);
  assert.equal(session.hasPendingResult, true);
});

test("resume sends the reverse transition with a new request key", async () => {
  const attempts = [];
  const session = new CampaignIntakeSession(async (attempt) => {
    attempts.push(attempt);
    return "open";
  }, async () => null, () => "resume-key");
  assert.equal(await session.transition(7, "paused"), "open");
  assert.deepEqual(attempts, [{
    expectedPublishedVersion: 7, expectedIntake: "paused",
    nextIntake: "open", requestId: "resume-key",
  }]);
});

test("a definitive conflict releases the request so current state can be reloaded", async () => {
  const session = new CampaignIntakeSession(async () => {
    throw { code: "P0001" };
  }, async () => ({ state: "published", publishedVersion: 5, intake: "paused" }));
  await assert.rejects(session.transition(4, "open"), (error) => error.code === "P0001");
  assert.equal(session.hasPendingResult, false);
  assert.deepEqual(await session.load(), {
    state: "published", publishedVersion: 5, intake: "paused",
  });
});

test("the service sends an exact transition and reads only its campaign", async () => {
  const calls = [];
  const client = {
    rpc: async (name, args) => {
      calls.push({ name, args });
      return { data: "paused", error: null };
    },
    from: (table) => {
      assert.equal(table, "campaigns");
      return { select: (columns) => {
        assert.equal(columns, "state,published_version,application_intake");
        return { eq: (field, id) => {
          assert.deepEqual([field, id], ["id", "campaign-id"]);
          return { maybeSingle: async () => ({
            data: { state: "published", published_version: 4, application_intake: "paused" },
            error: null,
          }) };
        } };
      } };
    },
  };
  assert.equal(await setCampaignApplicationIntake(client, {
    campaignId: "campaign-id", expectedPublishedVersion: 4,
    expectedIntake: "open", nextIntake: "paused", requestId: "request-id",
  }), "paused");
  assert.deepEqual(calls, [{ name: "set_campaign_application_intake", args: {
    p_campaign_id: "campaign-id", p_expected_published_version: 4,
    p_expected_intake: "open", p_next_intake: "paused", p_request_id: "request-id",
  } }]);
  assert.deepEqual(await loadOwnCampaignIntake(client, "campaign-id"), {
    state: "published", publishedVersion: 4, intake: "paused",
  });
});
