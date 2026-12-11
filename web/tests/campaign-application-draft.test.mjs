import assert from "node:assert/strict";
import test from "node:test";
import { readFileSync } from "node:fs";
import {
  createCampaignApplicationDraft, restoreCampaignApplicationDraft, restoreCampaignApplicationPitch,
} from "../src/lib/campaign-application-draft.ts";

const campaignId = "11111111-1111-4111-8111-111111111111";
const connectionA = "22222222-2222-4222-8222-222222222222";
const connectionB = "33333333-3333-4333-8333-333333333333";
const source = readFileSync(new URL(
  "../src/components/board/campaign-application.tsx", import.meta.url,
), "utf8");

test("application drafts restore only for their exact campaign version", () => {
  const draft = createCampaignApplicationDraft(campaignId, 4, [connectionA], "A short pitch.");
  assert.deepEqual(restoreCampaignApplicationDraft(draft, campaignId, 4, [connectionA]), {
    selectedConnectionIds: [connectionA], pitch: "A short pitch.", unavailableSelectionCount: 0,
  });
  assert.equal(restoreCampaignApplicationDraft(draft, campaignId, 5, [connectionA]), null);
  assert.equal(restoreCampaignApplicationDraft(draft, "44444444-4444-4444-8444-444444444444",
    4, [connectionA]), null);
});

test("draft restores discard accounts that are no longer eligible and preserve the pitch", () => {
  const draft = createCampaignApplicationDraft(campaignId, 4, [connectionA, connectionB], "Keep my pitch.");
  assert.deepEqual(restoreCampaignApplicationDraft(draft, campaignId, 4, [connectionB]), {
    selectedConnectionIds: [connectionB], pitch: "Keep my pitch.", unavailableSelectionCount: 1,
  });
});

test("malformed or over-limit drafts are rejected before entering the form", () => {
  const invalidAccount = { campaignId, expectedPublishedVersion: 4,
    selectedConnectionIds: ["not-a-uuid"], pitch: "Pitch" };
  const longPitch = { campaignId, expectedPublishedVersion: 4,
    selectedConnectionIds: [], pitch: "x".repeat(1501) };
  assert.equal(restoreCampaignApplicationDraft(invalidAccount, campaignId, 4, []), null);
  assert.equal(restoreCampaignApplicationDraft(longPitch, campaignId, 4, []), null);
});

test("the application form stores private drafts per signed-in user and clears them on receipt", () => {
  assert.match(source,
    /cosign:campaign-application-draft:\$\{userId\}:\$\{detail\.campaign_id\}:\$\{detail\.published_version\}/);
  assert.match(source, /restoreCampaignApplicationDraft\(JSON\.parse\(savedDraft\)/);
  assert.match(source, /storeDraft\(nextSelected, pitch\)/);
  assert.match(source, /storeDraft\(selected, nextPitch\)/);
  assert.match(source, /window\.sessionStorage\.removeItem\(draftStorageKey\)/);
  assert.match(source, /Draft restored\. Changes save in this tab\./);
});

test("an updated brief receives only a valid pitch from an earlier version of that campaign", () => {
  const earlier = createCampaignApplicationDraft(campaignId, 4, [connectionA], "Keep this pitch.");
  assert.equal(restoreCampaignApplicationPitch(earlier, campaignId, 5), "Keep this pitch.");
  assert.equal(restoreCampaignApplicationPitch(earlier, campaignId, 4), null);
  assert.equal(restoreCampaignApplicationPitch(earlier, campaignId, 2), null);
  assert.equal(restoreCampaignApplicationPitch(earlier, connectionB, 5), null);
  assert.equal(restoreCampaignApplicationPitch({ ...earlier, pitch: "x".repeat(1501) }, campaignId, 5), null);
  assert.match(source, /cosign:campaign-application-pitch:\$\{userId\}:\$\{detail\.campaign_id\}/);
  assert.match(source, /draft = \{ pitch: carriedPitch, selectedConnectionIds: \[\],/);
  assert.match(source, /const canSubmit = open && !versionChanged/);
  assert.match(source, /<a href=\{latestBriefHref\}>Review updated brief<\/a>/);
});
