import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import { eligibleCreatorDeskCampaigns } from "../src/lib/desks/desk-model.ts";

const views = readFileSync(new URL("../src/components/desks/desk-views.tsx", import.meta.url), "utf8");
const globalStyles = readFileSync(new URL("../src/app/globals.css", import.meta.url), "utf8");
const deskStyles = readFileSync(new URL("../src/components/desks/creator-desk-home.module.css", import.meta.url), "utf8");
const deskTitle = readFileSync(new URL("../src/components/desks/creator-desk-title.tsx", import.meta.url), "utf8");
const deskPage = readFileSync(new URL("../src/app/app/creator/desk/page.tsx", import.meta.url), "utf8");
const deskModel = readFileSync(new URL("../src/lib/desks/desk-model.ts", import.meta.url), "utf8");
const creatorDraftBranch = deskPage.slice(
  deskPage.indexOf('if (resume.kind === "creator_draft")'),
  deskPage.indexOf('if (resume.kind !== "creator_ready")'),
);
const workspaceEntry = readFileSync(new URL("../src/app/app/page.tsx", import.meta.url), "utf8");
const setupView = views.slice(
  views.indexOf("export function CreatorDeskSetupView"),
  views.indexOf("export function CreatorDeskView"),
);
const creatorDesk = views.slice(
  views.indexOf("export function CreatorDeskView"),
  views.indexOf("export function BrandDeskView"),
);

test("Creator Desk uses a compact page title and a route-specific next state", () => {
  assert.match(deskTitle, /export function CreatorDeskTitle\(\)[\s\S]*?<h1>Desk<\/h1>/);
  assert.match(creatorDesk, /<CreatorDeskTitle\/>/);
  assert.doesNotMatch(deskTitle, /Good afternoon|Good morning|Good evening/);
  assert.match(creatorDesk, /nextHref === "\/board"[\s\S]*?"Browse campaigns"[\s\S]*?nextHref === "\/deals"[\s\S]*?"View deals"[\s\S]*?"Open deal"/);
  assert.match(creatorDesk, /className=\{creatorDeskStyles\.nextState\}>\{next\.stateLabel\}/);
  assert.match(creatorDesk, /<h2 id="creator-next-heading">\{nextTitle\}<\/h2>/);
  assert.match(creatorDesk, /<span>\{nextActionLabel\}<\/span>/);
  assert.doesNotMatch(creatorDesk, /Your next small win|Open next step/);
});

test("Creator Desk next-state layout is a compact, responsive status row", () => {
  const nextActionStyles = deskStyles.slice(deskStyles.indexOf(".nextAction {"), deskStyles.indexOf(".nextCopy {"));
  const nextLinkStyles = deskStyles.slice(deskStyles.indexOf(".nextLink {"), deskStyles.indexOf(".nextLink > span:last-child"));

  assert.match(nextActionStyles, /grid-column:\s*1\s*\/\s*-1/);
  assert.match(nextActionStyles, /grid-template-columns:\s*minmax\(0, 1fr\) auto/);
  assert.match(nextActionStyles, /background:\s*var\(--desk-card-surface\)/);
  assert.match(nextLinkStyles, /min-height:\s*44px/);
  assert.match(nextLinkStyles, /display:\s*inline-flex;\s*align-items:\s*center/);
  assert.match(deskStyles, /@media \(max-width: 520px\)[\s\S]*?\.nextAction \{[^}]*grid-template-columns:\s*minmax\(0, 1fr\)/);
  assert.doesNotMatch(globalStyles, /\.creator-desk__next\s*>\s*a\s*\{/);
  assert.doesNotMatch(globalStyles, /\.role-desk--creator\s+\.creator-desk__next\s*\{[^}]*grid-column:\s*1\s*\/\s*-1/s);
});

test("Creator Desk keeps direct section labels and truthful empty and retry states", () => {
  assert.match(creatorDesk, /<h2 id="creator-work-heading">Deals<\/h2>/);
  assert.match(creatorDesk, /<h2 id="creator-campaigns-heading">Open campaigns<\/h2>/);
  assert.match(creatorDesk, /<h3>No active deals<\/h3>/);
  assert.match(creatorDesk, /campaigns\.length === 0[\s\S]*?<h3>No new campaigns to show<\/h3>/);
  assert.match(creatorDesk, /ready\.board && <Link href="\/board">Browse <span aria-hidden="true">→<\/span><\/Link>/);
  assert.doesNotMatch(creatorDesk, /Browse the campaign board/);
  assert.match(creatorDesk, /<h3>Campaign browsing is unavailable<\/h3>/);
  assert.match(creatorDesk, /dealLoadFailed \? <RetryPanel title="Deals could not load\." role="creator"\/>/);
  assert.match(creatorDesk, /campaignLoadFailed \? <RetryPanel title="Campaign postings could not load\." role="creator"\/>/);
});

test("Creator Desk checks application status only for campaigns still taking applications", () => {
  assert.match(deskModel, /export function eligibleCreatorDeskCampaigns\(/);
  assert.match(deskModel, /campaign\.published_version/);
  assert.match(deskModel, /!appliedVersions\.has/);
  assert.match(deskPage, /const openCampaigns = page\.cards\.filter\(\(campaign\) =>\s*applicationsOpen\(campaign\.application_intake, campaign\.applications_close_at\)/);
  assert.match(deskPage, /getCreatorApplicationStatuses\(client, openCampaigns\.map/);
  assert.match(deskPage, /return \{ openCampaigns, applications \};\s*\}\)\.catch\(\(\) => null\)/);
  assert.match(deskPage, /eligibleCreatorDeskCampaigns\(campaignRead\.openCampaigns, campaignRead\.applications, dealResult \?\? \[\]\)/);
  assert.match(deskPage, /campaignLoadFailed=\{boardReady && campaignRead === null\}/);
});

test("Creator Desk also hides the exact campaign version already represented by a deal", () => {
  const campaigns = [
    { campaign_id: "a", published_version: 4 },
    { campaign_id: "b", published_version: 2 },
    { campaign_id: "c", published_version: 6 },
  ];
  const applications = [{ campaign_id: "b", campaign_version: 2 }];
  const deals = [
    { campaign_id: "a", campaign_version: 4, deal_stage: "in_progress" },
    { campaign_id: "c", campaign_version: 6, deal_stage: "in_progress" },
  ];

  assert.deepEqual(eligibleCreatorDeskCampaigns(campaigns, applications, deals), []);
  assert.deepEqual(eligibleCreatorDeskCampaigns(campaigns, applications, [
    deals[0], { campaign_id: "c", campaign_version: 5, deal_stage: "read_only_archive" },
  ]), [{ campaign_id: "c", published_version: 6 }]);
  assert.deepEqual(eligibleCreatorDeskCampaigns(campaigns, [], deals.slice(0, 1)), [
    { campaign_id: "b", published_version: 2 },
    { campaign_id: "c", published_version: 6 },
  ]);
});

test("an authenticated Creator draft reaches only the setup Desk", () => {
  assert.match(deskPage, /const \{ data: auth, error: authError \} = await getRequestAuthResponse\(client\);\s*if \(authError \|\| !auth\.user\) return redirectToSignIn\(\)/);
  assert.match(deskPage, /if \(resume\.kind === "creator_draft"\)[\s\S]*?<CreatorDeskSetupView appearance=\{appearance\} name=\{resume\.displayName\}[\s\S]*?currentScreen=\{resume\.screen\}/);
  assert.match(deskPage, /if \(resume\.kind !== "creator_ready"\) notFound\(\)/);
  assert.match(deskPage, /boardReady\s*\?\s*listPublicCampaignCards/);
  assert.match(setupView, /Continue setup/);
  assert.match(setupView, /href="\/onboarding\?role=creator"/);
  assert.match(deskPage, /const authenticatedUserId = auth\.user\.id/);
  assert.match(creatorDraftBranch, /listCreatorConnections\(client, authenticatedUserId\)/);
  assert.doesNotMatch(deskPage.slice(deskPage.indexOf('if (resume.kind !== "creator_ready")')), /listCreatorConnections\(/);
  assert.match(setupView, /verifiedAccountStatus === "required"[\s\S]*?provider-verified social account is required/);
  assert.match(setupView, /aria-valuenow=\{step\.number\}/);
  assert.match(setupView, /browseCampaignsReady && <Link[\s\S]*?Browse campaigns/);
  assert.doesNotMatch(creatorDraftBranch, /listCreatorDealPage|listPublicCampaignCards/);
});

test("the signed-in Creator entry hands drafts to Desk only when its preview is enabled", () => {
  assert.match(workspaceEntry,
    /resume\.kind === "creator_ready" && creatorDeskPreviewReady\(\)\) redirect\("\/app\/creator\/desk"\);\s*if \(resume\.kind === "creator_draft" && creatorDeskPreviewReady\(\)\) redirect\("\/app\/creator\/desk"\);\s*if \(onboardingReady\) redirect\("\/onboarding"\)/);
  assert.match(setupView, /href="\/onboarding\?role=creator"/);
});
