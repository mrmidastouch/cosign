import assert from "node:assert/strict";
import test from "node:test";
import { CampaignDraftCreateSession, CampaignDraftSaveSession } from "../src/lib/campaign-draft-save.ts";

const campaignId = "fd83a450-6b6d-4c20-bf5a-f3a157b11aaa";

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
