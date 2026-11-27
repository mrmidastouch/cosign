import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import test from "node:test";
import {
  brandCampaignPublicationState, recoveredCampaignPublicationMessage,
} from "../src/lib/brand-campaign-publication-state.ts";

const editor = await readFile(new URL(
  "../src/components/brand/brand-campaign-editor.tsx", import.meta.url,
), "utf8");

test("a new public draft exposes the first-publication path", () => {
  assert.deepEqual(brandCampaignPublicationState({
    campaignState: "draft", visibility: "public", published: false,
    publishedVersion: null, latestVersion: 1,
  }), {
    firstPublicDraft: true,
    pausedListing: false,
    canUpdateListing: false,
    canShowPublication: true,
    canStartPublication: true,
  });
});

test("a saved version can update an active public listing", () => {
  const state = brandCampaignPublicationState({
    campaignState: "published", visibility: "public", published: true,
    publishedVersion: 3, latestVersion: 4,
  });
  assert.equal(state.canUpdateListing, true);
  assert.equal(state.canShowPublication, true);
  assert.equal(state.canStartPublication, true);
});

test("a paused public listing keeps draft editing while its publish gate stays closed", () => {
  const state = brandCampaignPublicationState({
    campaignState: "paused", visibility: "public", published: false,
    publishedVersion: 3, latestVersion: 4,
  });
  assert.equal(state.pausedListing, true);
  assert.equal(state.canUpdateListing, false);
  assert.equal(state.canShowPublication, true);
  assert.equal(state.canStartPublication, false);
  assert.match(editor, /Saved changes cannot be published while this campaign is paused\./);
  assert.match(editor, /Draft saving is available above\./);
  assert.match(editor, /publicationActionAvailable && incompletePublicationChecks/);
});

test("invite-only publication requires the outreach preview", () => {
  const state = brandCampaignPublicationState({
    campaignState: "draft", visibility: "invite_only", published: false,
    publishedVersion: null, latestVersion: 1,
  });
  assert.equal(state.canShowPublication, false);
  assert.equal(state.canStartPublication, false);
  const inviteOnly = brandCampaignPublicationState({
    campaignState: "draft", visibility: "invite_only", published: false,
    publishedVersion: null, latestVersion: 2, inviteOnlyReady: true,
  });
  assert.equal(inviteOnly.firstPublicDraft, false);
  assert.equal(inviteOnly.canStartPublication, true);
  assert.match(editor, /inviteOnly \? publishInviteOnlyCampaign : publishPublicCampaign/);
  assert.match(editor, /published && !inviteOnly && <BrandCampaignIntakeControl/);
});

test("a historical publication receipt reflects the current listing and application state", () => {
  const live = {
    state: "published", visibility: "public", published_version: 3,
    application_intake: "paused", applications_close_at: null,
  };
  assert.equal(recoveredCampaignPublicationMessage(2, live),
    "Version 2 was published. Version 3 is live. Applications are paused.");
  assert.equal(recoveredCampaignPublicationMessage(3, { ...live, state: "filled_or_closed" }),
    "Version 3 was published. This listing is now closed.");
  assert.equal(recoveredCampaignPublicationMessage(3, { ...live, application_intake: "open",
    applications_close_at: "2000-01-01T00:00:00Z" }),
    "Version 3 is live. Applications are closed.");
  assert.equal(recoveredCampaignPublicationMessage(3, { ...live, visibility: "invite_only" }),
    "Version 3 is live.");
});
