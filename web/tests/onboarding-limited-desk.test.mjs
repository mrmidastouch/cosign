import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

const read = (path) => readFileSync(new URL(path, import.meta.url), "utf8");
const onboarding = read("../src/components/onboarding/onboarding-start.tsx");
const onboardingPage = read("../src/app/onboarding/page.tsx");
const workspaceEntry = read("../src/app/app/page.tsx");
const brandDeskPage = read("../src/app/app/brand/desk/page.tsx");
const creatorDeskPage = read("../src/app/app/creator/desk/page.tsx");
const boardPage = read("../src/app/board/page.tsx");
const deskViews = read("../src/components/desks/desk-views.tsx");
const deskStyles = read("../src/components/desks/creator-desk-home.module.css");
const brandDeskSetupStyles = read("../src/components/desks/brand-desk-setup.module.css");

test("saved onboarding opens the gated role Desk and preserves the selected Brand workspace", () => {
  assert.match(onboarding, /const deskHref = deskEntryDestination\(stage\.role, deskReady\)/);
  assert.match(onboarding, /stage\.role === "brand" && stage\.workspaceId[\s\S]*?workspace=\$\{encodeURIComponent\(stage\.workspaceId\)\}/);
  assert.match(onboarding, /Open read-only/);
  assert.match(onboarding, /onSaveProgress=\{\(\) => setStage\(\{ kind: "saved", role: "brand", state: "in_progress", workspaceId: stage\.workspaceId \}\)\}/);
  assert.match(onboardingPage, /workspaceId = query\.workspace/);
  assert.match(onboardingPage, /ConnectedOnboardingStart userId=\{data\.user\.id\} initialRole=\{initialRole\} initialWorkspaceId=\{workspaceId\}/);
  assert.match(onboarding, /services\.loadBrandResume\(initialWorkspaceId\)/);
  assert.match(onboarding, /loadBrandResume: \(workspaceId\) => withOwner\(\(ownerClient\) => loadBrandOnboardingResume\(ownerClient, workspaceId\)\)/);
});

test("the signed-in entry lets incomplete Brand accounts reach the gated Desk", () => {
  assert.match(workspaceEntry, /if \(identities\.role === "brand" && identities\.brands\.length > 0\) \{\s*if \(brandDeskPreviewReady\(\)\) redirect\("\/app\/brand\/desk"\);\s*if \(onboardingReady\) redirect\("\/onboarding"\);\s*if \(identities\.brands\.length > 1\)/);
  assert.match(workspaceEntry, /const resume = await loadBrandOnboardingResume\(client\)\.catch\(\(\) => null\);\s*if \(!resume\) return retryStatus/);
});

test("the signed-in entry can retry failed role lookups without restarting onboarding", () => {
  assert.match(workspaceEntry, /loadAccountSignupIdentities\(client\)\.catch\(\(\) => null\)/);
  assert.match(workspaceEntry, /if \(!identities\) return retryStatus/);
  assert.match(workspaceEntry, /const resume = await loadCreatorOnboardingResume\(client\)\.catch\(\(\) => null\);\s*if \(!resume\) return retryStatus/);
  assert.match(workspaceEntry, /retry && <p><a href="\/app">Try again<\/a><\/p>/);
});

test("Brand draft Desk is owner-scoped, read-only, and resumes its selected workspace", () => {
  assert.match(brandDeskPage, /brandDeskPreviewReady\(\)/);
  assert.match(brandDeskPage, /getRequestAuthResponse\(client\);\s*if \(authError \|\| !auth\.user\) return redirectToSignIn\(\)/);
  assert.match(brandDeskPage, /loadBrandOnboardingResume\(client, workspace\)/);
  assert.match(brandDeskPage, /if \(resume\.kind === "brand_draft"\)[\s\S]*?<BrandDeskSetupView[\s\S]*?workspaceId=\{resume\.workspaceId\}/);
  assert.match(brandDeskPage, /loadBrandWorkEmailVerification\(client, resume\.profileId\)/);
  assert.match(brandDeskPage, /if \(resume\.kind !== "brand_ready"\) notFound\(\)/);
  const draftRoute = brandDeskPage.slice(brandDeskPage.indexOf('if (resume.kind === "brand_draft")'), brandDeskPage.indexOf("const creatorsReady"));
  assert.doesNotMatch(draftRoute, /listBrandCampaignSummaries|loadBrandCreatorPreview|countMyUnreadNotifications/);

  const setup = deskViews.slice(deskViews.indexOf("export function BrandDeskSetupView"), deskViews.indexOf("export function CreatorDeskView"));
  assert.match(setup, /Your Brand profile is in progress/);
  assert.match(setup, /Verify the work email for this workspace to finish setup/);
  assert.match(setup, /workEmailVerified === null/);
  assert.match(setup, /onboarding\?role=brand&workspace=\$\{encodeURIComponent\(workspaceId\)\}/);
  assert.match(setup, /Continue setup/);
  assert.doesNotMatch(setup, /campaigns|Deals|publish|application|mutation/i);
});

test("incomplete Brand setup keeps its heading and next step readable at every width", () => {
  assert.match(deskViews, /brandSetupStyles\.root/);
  assert.match(deskViews, /brandSetupStyles\.main/);
  assert.match(brandDeskSetupStyles, /\.root:global\(\.role-desk--brand\) \.main\s*\{[\s\S]*?width:\s*min\(100%,\s*800px\)/);
  assert.match(brandDeskSetupStyles, /\.root:global\(\.role-desk--brand\) \.main\s*\{[\s\S]*?min-width:\s*0;[\s\S]*?grid-template-columns:\s*minmax\(0,\s*1fr\)/);
  assert.match(brandDeskSetupStyles, /\.root:global\(\.role-desk--brand\) :global\(\.role-desk__header\)\s*\{[\s\S]*?800px/);
  assert.match(brandDeskSetupStyles, /\.intro\s*\{\s*min-width:\s*0;\s*grid-column:\s*1;/);
  assert.match(brandDeskSetupStyles, /\.intro h1\s*\{[\s\S]*?overflow-wrap:\s*normal;[\s\S]*?word-break:\s*normal;/);
  assert.match(brandDeskSetupStyles, /\.card\s*\{[\s\S]*?width:\s*100%;[\s\S]*?min-width:\s*0;[\s\S]*?grid-column:\s*1;/);
  assert.match(brandDeskSetupStyles, /\.footnote\s*\{[^}]*grid-column:\s*1/);
  assert.doesNotMatch(brandDeskSetupStyles, /grid-template-columns:\s*minmax\(0,\s*1fr\) minmax/);
  const tabletAndMobile = brandDeskSetupStyles.slice(brandDeskSetupStyles.indexOf("@media (max-width: 1023px)"));
  assert.match(tabletAndMobile, /grid-template-columns:\s*minmax\(0,\s*1fr\)/);
  assert.match(tabletAndMobile, /padding-inline:\s*max\(clamp\(18px,\s*4vw,\s*32px\),\s*calc\(\(100vw - 800px\) \/ 2 \+ clamp\(18px,\s*4vw,\s*32px\)\)\)/);
  assert.doesNotMatch(brandDeskSetupStyles, /grid-template-columns:\s*minmax\(0,\s*1fr\) minmax\(320px/);
});

test("Creator draft Desk uses the signed-in owner for provider verification and stays read-only", () => {
  assert.match(creatorDeskPage, /getRequestAuthResponse\(client\);\s*if \(authError \|\| !auth\.user\) return redirectToSignIn\(\)/);
  assert.match(creatorDeskPage, /const authenticatedUserId = auth\.user\.id;[\s\S]*?listCreatorConnections\(client, authenticatedUserId\)/);
  assert.match(creatorDeskPage, /connection\.creator_user_id !== authenticatedUserId/);
  assert.match(creatorDeskPage, /if \(resume\.kind !== "creator_ready"\) notFound\(\)/);
});

test("incomplete Creators can reach published briefs without unlocking campaign actions", () => {
  assert.match(creatorDeskPage, /browseCampaignsReady=\{boardPreviewReady\(\)\}/);
  assert.match(boardPage, /resume\.kind !== "creator_ready" && resume\.kind !== "creator_draft"/);
  assert.match(boardPage, /browseOnly=\{resume\.kind === "creator_draft"\}/);

  const setup = deskViews.slice(
    deskViews.indexOf("export function CreatorDeskSetupView"),
    deskViews.indexOf("export function BrandDeskSetupView"),
  );
  assert.match(setup, /browseCampaignsReady && <Link[^>]+href="\/board"/);
  assert.match(setup, /Browse campaigns/);
  assert.match(setup, /You can browse published briefs now/);
  assert.doesNotMatch(setup, /applyToCampaign|submitApplication|sendApplication/);

  assert.match(deskStyles, /\.setupBrowseAction\s*\{[\s\S]*?min-height:\s*44px/);
});
