import assert from "node:assert/strict";
import test from "node:test";
import { CampaignPublishSession } from "../src/lib/campaign-publish-session.ts";
import {
  clearPendingBrandCampaignPublish, readPendingBrandCampaignPublish,
  savePendingBrandCampaignPublish,
} from "../src/lib/brand-campaign-publish-attempt.mjs";

const scope = {
  userId: "11111111-1111-4111-8111-111111111111",
  workspaceId: "22222222-2222-4222-8222-222222222222",
  campaignId: "33333333-3333-4333-8333-333333333333",
};
const otherScope = {
  userId: "44444444-4444-4444-8444-444444444444",
  workspaceId: "55555555-5555-4555-8555-555555555555",
  campaignId: "66666666-6666-4666-8666-666666666666",
};

function createStorage() {
  const values = new Map();
  return {
    getItem: (key) => values.get(key) ?? null,
    setItem: (key, value) => values.set(key, value),
    removeItem: (key) => values.delete(key),
  };
}

function persist(storage, targetScope) {
  return (attempt) => attempt
    ? savePendingBrandCampaignPublish(storage, targetScope, attempt)
    : clearPendingBrandCampaignPublish(storage, targetScope);
}

test("publication attempts are isolated by owner, workspace, and campaign", () => {
  const storage = createStorage();
  const attempt = {
    expectedVersion: 7,
    requestId: "77777777-7777-4777-8777-777777777777",
  };
  savePendingBrandCampaignPublish(storage, scope, attempt);

  assert.deepEqual(readPendingBrandCampaignPublish(storage, scope), attempt);
  assert.equal(readPendingBrandCampaignPublish(storage, { ...scope, ...otherScope }), null);
  assert.equal(readPendingBrandCampaignPublish(storage, {
    ...scope, workspaceId: otherScope.workspaceId,
  }), null);
  assert.equal(readPendingBrandCampaignPublish(storage, {
    ...scope, campaignId: otherScope.campaignId,
  }), null);
});

test("a lost publish response restores and retries the exact attempt after reload", async () => {
  const storage = createStorage();
  const sent = [];
  const requestId = "88888888-8888-4888-8888-888888888888";
  const initial = new CampaignPublishSession(async (attempt) => {
    sent.push({ ...attempt });
    throw new Error("response lost");
  }, async () => null, () => requestId, persist(storage, scope));

  await assert.rejects(initial.publish(8), /response lost/);
  assert.deepEqual(readPendingBrandCampaignPublish(storage, scope), {
    expectedVersion: 8, requestId,
  });

  // A new session represents a page reload. Repeated restoration is safe for
  // React Strict Mode's development effect replay.
  const restored = new CampaignPublishSession(async (attempt) => {
    sent.push({ ...attempt });
    return 8;
  }, async () => ({ state: "draft", publishedVersion: null }), undefined, persist(storage, scope));
  const pending = readPendingBrandCampaignPublish(storage, scope);
  assert.equal(restored.restorePending(pending), true);
  assert.equal(restored.restorePending(pending), true);
  assert.equal(await restored.retryPending(), 8);
  assert.deepEqual(sent, [
    { expectedVersion: 8, requestId },
    { expectedVersion: 8, requestId },
  ]);
  assert.equal(readPendingBrandCampaignPublish(storage, scope), null);
});

test("confirmed publication and definitive rejection clear their saved attempts", async () => {
  const storage = createStorage();
  const confirmedId = "99999999-9999-4999-8999-999999999999";
  const confirmed = new CampaignPublishSession(async ({ expectedVersion }) => expectedVersion,
    async () => null, () => confirmedId, persist(storage, scope));

  assert.equal(await confirmed.publish(9), 9);
  assert.equal(readPendingBrandCampaignPublish(storage, scope), null);

  const rejectedId = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa";
  const rejected = new CampaignPublishSession(async () => {
    throw { code: "22023", message: "campaign_brief_incomplete" };
  }, async () => null, () => rejectedId, persist(storage, scope));
  await assert.rejects(rejected.publish(10), (error) => error.code === "22023");
  assert.equal(readPendingBrandCampaignPublish(storage, scope), null);
});

test("publication fails closed when the exact retry cannot be persisted", async () => {
  let sends = 0;
  const session = new CampaignPublishSession(async () => {
    sends++;
    return 11;
  }, async () => null, () => "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb",
  persist(undefined, scope));

  await assert.rejects(session.publish(11), /nothing was published/);
  assert.equal(sends, 0);
  assert.equal(session.hasPendingResult, false);
});
