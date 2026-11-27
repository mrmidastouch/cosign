import assert from "node:assert/strict";
import test from "node:test";
import { CampaignPublishSession } from "../src/lib/campaign-publish-session.ts";
import {
  loadOwnCampaignPublication, publishPublicCampaign,
} from "../src/lib/supabase/publish-public-campaign.ts";

test("lost publication response reads state then retries the same request key", async () => {
  const attempts = [];
  const states = [];
  let committed = false;
  const session = new CampaignPublishSession(async (attempt) => {
    attempts.push({ ...attempt });
    if (!committed) {
      committed = true;
      throw new Error("response lost");
    }
    return 2;
  }, async () => {
    states.push({ state: "published", publishedVersion: 2 });
    return states.at(-1);
  }, () => "publish-key");
  await assert.rejects(session.publish(2), /response lost/);
  assert.equal(session.hasPendingResult, true);
  await assert.rejects(session.publish(3), /Resolve the previous/);
  assert.equal(await session.retryPending(), 2);
  assert.deepEqual(attempts, [
    { expectedVersion: 2, requestId: "publish-key" },
    { expectedVersion: 2, requestId: "publish-key" },
  ]);
  assert.equal(states.length, 1);
  assert.equal(session.hasPendingResult, false);
});

test("read failure preserves the pinned publication before any resend", async () => {
  let sends = 0;
  let reads = 0;
  const session = new CampaignPublishSession(async () => {
    sends++;
    throw new Error("unknown result");
  }, async () => {
    reads++;
    throw new Error("read unavailable");
  }, () => "publish-key");
  await assert.rejects(session.publish(4), /unknown result/);
  await assert.rejects(session.retryPending(), /read unavailable/);
  assert.equal(sends, 1);
  assert.equal(reads, 1);
  assert.equal(session.hasPendingResult, true);
});

test("a failed read after replay preserves the exact confirmed receipt", async () => {
  const attempts = [];
  const cleared = [];
  const session = new CampaignPublishSession(async (attempt) => {
    attempts.push({ ...attempt });
    if (attempts.length === 1) throw new Error("response lost");
    return 2;
  }, async () => ({ state: "published", publishedVersion: 3 }), () => "publish-key",
  (attempt, clearedId) => { if (!attempt) cleared.push(clearedId); });
  await assert.rejects(session.publish(2), /response lost/);
  await assert.rejects(session.retryPending(async () => { throw { code: "42501" }; }),
    { code: "42501" });
  assert.equal(session.hasPendingResult, true);
  assert.deepEqual(cleared, []);
  await session.retryPending(async (confirmed) => assert.equal(confirmed, 2));
  assert.equal(session.hasPendingResult, false);
  assert.deepEqual(attempts, [attempts[0], attempts[0], attempts[0]]);
  assert.deepEqual(cleared, ["publish-key"]);
});

test("definitive server rejection permits a corrected new attempt", async () => {
  let id = 0;
  const session = new CampaignPublishSession(async (attempt) => {
    if (attempt.expectedVersion === 1) {
      throw { code: "22023", message: "campaign_brief_incomplete" };
    }
    return 2;
  }, async () => null, () => `key-${++id}`);
  await assert.rejects(session.publish(1),
    (error) => error.code === "22023");
  assert.equal(session.hasPendingResult, false);
  assert.equal(await session.publish(2), 2);
  assert.equal(id, 2);
});

test("publish service requires the server's exact version and direct read stays scoped", async () => {
  const calls = [];
  const client = {
    rpc: async (operation, args) => {
      calls.push({ operation, args });
      return { data: 2, error: null };
    },
    from: (table) => {
      assert.equal(table, "campaigns");
      return { select: (columns) => {
        assert.equal(columns, "state,published_version");
        return {
          eq(field, id) { calls.push({ filter: [field, id] }); return this; },
          maybeSingle: async () => ({
            data: { state: "published", published_version: 2 }, error: null,
          }),
        };
      } };
    },
  };
  assert.equal(await publishPublicCampaign(client, {
    campaignId: "campaign-id", expectedVersion: 2, requestId: "request-id",
  }), 2);
  assert.deepEqual(calls, [{ operation: "publish_public_campaign", args: {
    p_campaign_id: "campaign-id", p_expected_version: 2, p_request_id: "request-id",
  } }]);
  assert.deepEqual(await loadOwnCampaignPublication(client, "campaign-id", "workspace-id"), {
    state: "published", publishedVersion: 2,
  });
  assert.deepEqual(calls.slice(-2), [
    { filter: ["id", "campaign-id"] },
    { filter: ["brand_workspace_id", "workspace-id"] },
  ]);
  await assert.rejects(publishPublicCampaign(client, {
    campaignId: "campaign-id", expectedVersion: 3, requestId: "other",
  }), /not confirmed/);
});
