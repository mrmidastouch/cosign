import assert from "node:assert/strict";
import test from "node:test";
import { CampaignDraftCreateSession, CampaignDraftSaveSession } from "../src/lib/campaign-draft-save.ts";
import {
  clearBrandCampaignCreateAttempt, getOrCreateBrandCampaignCreateAttempt,
  readPendingBrandCampaignCreate,
} from "../src/lib/brand-campaign-create-attempt.mjs";

const campaignId = "fd83a450-6b6d-4c20-bf5a-f3a157b11aaa";
const userId = "11111111-1111-4111-8111-111111111111";
const workspaceId = "22222222-2222-4222-8222-222222222222";

test("an uncertain create retries its original kind and request key", async () => {
  const attempts = [];
  const session = new CampaignDraftCreateSession(async (attempt) => {
    attempts.push(structuredClone(attempt));
    if (attempts.length === 1) throw new Error("response lost");
    return campaignId;
  }, () => "create-key");
  await assert.rejects(session.create("ugc"), /response lost/);
  await assert.rejects(session.create("meta_ads"), /Resolve the previous/);
  assert.equal(await session.retryPending(), campaignId);
  assert.deepEqual(attempts, [
    { input: "ugc", requestId: "create-key" },
    { input: "ugc", requestId: "create-key" },
  ]);
  assert.equal(session.hasPendingResult, false);
});

test("a draft creation attempt survives reload with the exact workspace, kind, visibility, and request ID", () => {
  const values = new Map();
  const storage = {
    getItem: (key) => values.get(key) ?? null,
    setItem: (key, value) => values.set(key, value),
    removeItem: (key) => values.delete(key),
  };
  const attempt = getOrCreateBrandCampaignCreateAttempt(storage, userId, workspaceId,
    { kind: "ugc", visibility: "invite_only" }, () => "33333333-3333-4333-8333-333333333333");
  assert.deepEqual(readPendingBrandCampaignCreate(storage, userId, workspaceId), attempt);
  assert.deepEqual(getOrCreateBrandCampaignCreateAttempt(storage, userId, workspaceId,
    { kind: "ugc", visibility: "invite_only" }, () => { throw new Error("must reuse the original request"); }), attempt);
  assert.throws(() => getOrCreateBrandCampaignCreateAttempt(storage, userId, workspaceId,
    { kind: "ugc", visibility: "public" }), /Resolve the pending/);
  assert.equal(readPendingBrandCampaignCreate(storage,
    "44444444-4444-4444-8444-444444444444", workspaceId), null);
  assert.equal(readPendingBrandCampaignCreate(storage, userId,
    "55555555-5555-4555-8555-555555555555"), null);
  assert.throws(() => getOrCreateBrandCampaignCreateAttempt(storage, userId, workspaceId,
    { kind: "meta_ads", visibility: "public" }), /Resolve the pending/);
  clearBrandCampaignCreateAttempt(storage, userId, workspaceId,
    "66666666-6666-4666-8666-666666666666");
  assert.deepEqual(readPendingBrandCampaignCreate(storage, userId, workspaceId), attempt,
    "a stale completion cannot clear another attempt");
  clearBrandCampaignCreateAttempt(storage, userId, workspaceId, attempt.requestId);
  assert.equal(readPendingBrandCampaignCreate(storage, userId, workspaceId), null);
});

test("malformed persisted create attempts are discarded and generated IDs are validated", () => {
  const values = new Map();
  const storage = {
    getItem: (key) => values.get(key) ?? null,
    setItem: (key, value) => values.set(key, value),
    removeItem: (key) => values.delete(key),
  };
  const key = `cosign:campaign-create:v1:${userId}:${workspaceId}`;
  storage.setItem(key, JSON.stringify({ kind: "not-a-campaign", requestId: "bad" }));
  assert.deepEqual(getOrCreateBrandCampaignCreateAttempt(storage, userId, workspaceId,
    { kind: "tiktok_shop", visibility: "public" }, () => "77777777-7777-4777-8777-777777777777"), {
    kind: "tiktok_shop", visibility: "public", requestId: "77777777-7777-4777-8777-777777777777",
  });
  clearBrandCampaignCreateAttempt(storage, userId, workspaceId);
  assert.throws(() => getOrCreateBrandCampaignCreateAttempt(storage, userId, workspaceId,
    { kind: "ugc", visibility: "public" }, () => "bad"), /request ID is invalid/);
  const requestId = "77777777-7777-4777-8777-777777777777";
  storage.setItem(key, JSON.stringify({ kind: "ugc", requestId }));
  assert.deepEqual(readPendingBrandCampaignCreate(storage, userId, workspaceId),
    { kind: "ugc", visibility: "public", requestId });
  clearBrandCampaignCreateAttempt(storage, userId, workspaceId);
});

test("a lost response retries the original payload and request ID once", async () => {
  const attempts = [];
  let committed = false;
  const session = new CampaignDraftSaveSession(3, async (attempt) => {
    attempts.push(structuredClone(attempt));
    if (!committed) {
      committed = true;
      throw new Error("network response lost");
    }
    return 4;
  }, () => "save-one");
  const input = { title: "Original", examples: ["https://example.com/one"] };
  await assert.rejects(session.save(input), /response lost/);
  input.title = "Changed after timeout";
  input.examples.push("https://example.com/two");
  assert.equal(session.hasPendingResult, true);
  await assert.rejects(session.save(input), /Resolve the previous/);
  const result = await session.retryPending();
  assert.equal(result.version, 4);
  assert.equal(session.confirmedVersion, 4);
  assert.equal(session.hasPendingResult, false);
  assert.deepEqual(attempts, [attempts[0], attempts[0]]);
  assert.deepEqual(result.savedInput, {
    title: "Original", examples: ["https://example.com/one"],
  });
});

test("a new edit gets a fresh version and key only after confirmation", async () => {
  const attempts = [];
  let sequence = 0;
  const session = new CampaignDraftSaveSession(1, async (attempt) => {
    attempts.push(attempt);
    return attempt.expectedVersion + 1;
  }, () => `request-${++sequence}`);
  await session.save({ title: "One" });
  await session.save({ title: "Two" });
  assert.deepEqual(attempts.map(({ expectedVersion, requestId }) =>
    [expectedVersion, requestId]), [[1, "request-1"], [2, "request-2"]]);
  assert.equal(session.confirmedVersion, 3);
});

test("a definite server rejection releases the pinned attempt for correction", async () => {
  let key = 0;
  const session = new CampaignDraftSaveSession(2, async (attempt) => {
    if (attempt.input.title === "bad") {
      throw { code: "22023", message: "campaign_example_url_invalid" };
    }
    return 3;
  }, () => `request-${++key}`);
  await assert.rejects(session.save({ title: "bad" }),
    (error) => error.code === "22023" && error.message === "campaign_example_url_invalid");
  assert.equal(session.hasPendingResult, false);
  assert.equal(session.confirmedVersion, 2);
  await session.save({ title: "corrected" });
  assert.equal(key, 2);
});

test("unexpected version remains uncertain and cannot silently advance", async () => {
  const session = new CampaignDraftSaveSession(5, async () => 9, () => "request");
  await assert.rejects(session.save({ title: "Draft" }), /unexpected version/);
  assert.equal(session.confirmedVersion, 5);
  assert.equal(session.hasPendingResult, true);
});

test("a restored save keeps its exact attempt when the current version read fails", async () => {
  const attempt = { input: { title: "Submitted" }, expectedVersion: 2, requestId: "original-key" };
  const responses = [];
  const storageChanges = [];
  const session = new CampaignDraftSaveSession(4, async (request) => {
    responses.push(structuredClone(request));
    return request.expectedVersion + 1;
  }, undefined, (request, pending) => storageChanges.push([request.requestId, pending]));
  session.restorePending(attempt);
  await assert.rejects(session.retryPending(async () => { throw { code: "42501" }; }),
    { code: "42501" });
  await assert.rejects(session.retryPending(async () => 3), /latest campaign version/);
  assert.equal(session.hasPendingResult, true);
  assert.equal(session.confirmedVersion, 4);
  assert.deepEqual(storageChanges, []);
  const receipt = await session.retryPending(async () => 5);
  assert.deepEqual(receipt, { savedInput: attempt.input, version: 3 });
  assert.equal(session.confirmedVersion, 5);
  assert.equal(session.hasPendingResult, false);
  assert.deepEqual(responses, [attempt, attempt, attempt]);
  assert.deepEqual(storageChanges, [["original-key", false]]);
});

test("a publication read can advance an idle editor without rewriting a pending save", async () => {
  const attempts = [];
  const session = new CampaignDraftSaveSession(2, async (attempt) => {
    attempts.push(attempt);
    throw new Error("response lost");
  }, () => "new-edit");
  session.syncConfirmedVersion(4);
  await assert.rejects(session.save({ title: "Current edits" }), /response lost/);
  assert.equal(attempts[0].expectedVersion, 4);
  assert.throws(() => session.syncConfirmedVersion(5), /unresolved/);
  assert.equal(session.confirmedVersion, 4);
});
