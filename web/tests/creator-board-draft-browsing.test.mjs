import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

const read = (path) => readFileSync(new URL(path, import.meta.url), "utf8");
const boardPage = read("../src/app/board/page.tsx");
const campaignRoute = read("../src/app/board/campaigns/[id]/page.tsx");
const campaignPage = read("../src/components/campaigns/campaign-detail-page.tsx");
const dealsPage = read("../src/app/deals/page.tsx");
const board = read("../src/components/board/creator-board.tsx");
const navigation = read("../src/components/desks/desk-navigation.tsx");

test("only authenticated Creator setup drafts and ready profiles can open the Board", () => {
  assert.match(boardPage, /getRequestAuthResponse\(client\)/);
  assert.match(boardPage, /if \(error \|\| !data\.user\) return redirectToSignIn\(\)/);
  assert.match(boardPage, /loadCreatorOnboardingResume\(client\)/);
  assert.match(boardPage, /resume\.kind !== "creator_ready" && resume\.kind !== "creator_draft"/);
  assert.match(boardPage, /browseOnly=\{resume\.kind === "creator_draft"\}/);
  assert.match(boardPage, /if \(!boardPreviewReady\(\)\) notFound\(\)/);
});

test("draft Creators browse public campaign details without private application reads or controls", () => {
  assert.match(campaignRoute, /resume\.kind !== "creator_ready" && resume\.kind !== "creator_draft"/);
  assert.match(campaignPage, /const browseOnly = resume\?\.kind === "creator_draft"/);
  assert.match(campaignPage, /createAnonymousSupabaseClient\(\)/);
  assert.match(campaignPage, /getPublicCampaignDetail\(publicClient, id, expectedVersion\)/);
  const gatedReads = campaignPage.slice(campaignPage.indexOf("let applicationStatus = null"),
    campaignPage.indexOf("const media = await getPublicCampaignDetailMedia"));
  assert.match(gatedReads, /if \(creatorReady && user\) \{[\s\S]*?getCreatorApplicationStatus\(client/);
  assert.match(gatedReads, /if \(creatorReady && user\) \{[\s\S]*?getApplicationReceipt\(client/);
  assert.match(gatedReads, /if \(creatorReady && user && !existingReceipt && openForApplications && !applicationReadFailed\)/);
  assert.match(campaignPage,
    /viewerRole === "creator" && browseOnly[\s\S]*?applicationEntry === "setup"[\s\S]*?Complete setup to apply[\s\S]*?href=\{creatorSetupReturn\}>Continue setup[\s\S]*?applicationEntry === "application" && user[\s\S]*?<CampaignApplication/);
});

test("draft Board browsing uses public briefs and skips the authenticated application-status RPC", () => {
  assert.match(board, /const canReadStatuses = !browseOnly && !publicBrowse && ownerMatches && typeof ownerUserId === "string"/);
  assert.equal((board.match(/if \(canReadStatuses && statusRequest !== null\) \{\s*void withBoardReadTimeout\(services\.statuses\(page\.cards, ownerUserId\)\)/g) ?? []).length, 2,
    "initial and paginated private status reads require the verified route owner");
  assert.match(board, /Your profile is incomplete\.[\s\S]*?href="\/onboarding\?role=creator">Continue setup/);
  assert.match(board, /Deals: browseOnly \? false : dealsReady/);
  assert.match(board, /Community: browseOnly \? false : communityReady, Office: !browseOnly/);
});

test("private deal access keeps its completed-setup gate", () => {
  assert.match(dealsPage, /resume\.kind !== "creator_ready"\) notFound\(\)/);
});

test("browse-only navigation shows private destinations without linking to them", () => {
  assert.match(board, /Office: !browseOnly, Training: !browseOnly/);
  assert.match(navigation, /Office: "\/app\/creator\/office"/);
  assert.match(navigation, /Training: "\/app\/creator\/training"/);
  assert.match(navigation, /available: ready\[label\] !== false/);
  assert.match(navigation, /if \(!destination\.available\) \{\s*return <span [^>]*aria-disabled="true"[^>]*>\{content\}<\/span>;\s*\}\s*if \(destination\.locked\) \{\s*return <Link/);
});
