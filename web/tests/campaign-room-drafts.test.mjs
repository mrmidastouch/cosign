import assert from "node:assert/strict";
import test from "node:test";
import {
  campaignRoomDraftKey, clearConfirmedCampaignRoomDraft, readCampaignRoomDraft, writeCampaignRoomDraft,
} from "../src/lib/campaign-room-drafts.ts";

function makeStorage(initial = {}) {
  const values = new Map(Object.entries(initial));
  return {
    getItem: (key) => values.get(key) ?? null,
    setItem: (key, value) => values.set(key, value),
    removeItem: (key) => values.delete(key),
    values,
  };
}

test("campaign room drafts stay separate by channel and persist for the same room", () => {
  const storage = makeStorage();
  const base = "cosign:campaign-room:brand:user-1:campaign-1";
  const mainKey = campaignRoomDraftKey(base, "main");
  const announcementKey = campaignRoomDraftKey(base, "announcement");

  assert.notEqual(mainKey, announcementKey);
  assert.equal(writeCampaignRoomDraft(storage, mainKey, "Main chat draft"), true);
  assert.equal(writeCampaignRoomDraft(storage, announcementKey, "Announcement draft"), true);
  assert.equal(readCampaignRoomDraft(storage, mainKey), "Main chat draft");
  assert.equal(readCampaignRoomDraft(storage, announcementKey), "Announcement draft");
});

test("oversized saved drafts are discarded and oversized writes are rejected", () => {
  const key = "campaign:main";
  const storage = makeStorage({ [key]: "😀".repeat(4001) });

  assert.equal(readCampaignRoomDraft(storage, key), "");
  assert.equal(storage.values.has(key), false);
  assert.equal(writeCampaignRoomDraft(storage, key, "😀".repeat(4001)), false);
  assert.equal(storage.values.has(key), false);
  assert.equal(writeCampaignRoomDraft(storage, key, "😀".repeat(4000)), true);
  assert.equal(Array.from(readCampaignRoomDraft(storage, key)).length, 4000);
});

test("confirming a send clears only its matching draft in the same channel", () => {
  const mainKey = campaignRoomDraftKey("room", "main");
  const announcementKey = campaignRoomDraftKey("room", "announcement");
  const storage = makeStorage({ [mainKey]: "New draft", [announcementKey]: "  Sent text\n" });

  assert.equal(clearConfirmedCampaignRoomDraft(storage, mainKey, "Sent text"), false);
  assert.equal(clearConfirmedCampaignRoomDraft(storage, announcementKey, "Sent text"), true);
  assert.equal(clearConfirmedCampaignRoomDraft(storage, announcementKey, "Sent text"), false);
  assert.equal(readCampaignRoomDraft(storage, mainKey), "New draft");
  assert.equal(readCampaignRoomDraft(storage, announcementKey), "");
});

test("draft storage failures fail softly", () => {
  const storage = {
    getItem() { throw new Error("blocked"); },
    setItem() { throw new Error("blocked"); },
    removeItem() { throw new Error("blocked"); },
  };
  assert.equal(readCampaignRoomDraft(storage, "main"), "");
  assert.equal(writeCampaignRoomDraft(storage, "main", "keep in memory"), false);
});
