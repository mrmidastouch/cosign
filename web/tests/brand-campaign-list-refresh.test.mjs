import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { test } from "node:test";

const source = await readFile(new URL(
  "../src/components/brand/brand-campaigns.tsx", import.meta.url,
), "utf8");
const styles = await readFile(new URL(
  "../src/components/brand/brand-campaigns.module.css", import.meta.url,
), "utf8");

test("manual refresh keeps the current list and guards stale responses", () => {
  const refresh = source.match(/async function refreshCampaigns\(\) \{([\s\S]*?)\n  \}/)?.[1] ?? "";
  assert.match(refresh, /state === "loading" \|\| state === "more" \|\| state === "refreshing"/);
  assert.match(refresh, /const current = \+\+generation\.current/);
  assert.match(refresh, /refreshBrandCampaignPages\(oldestBrandCampaign\(campaigns\)/);
  assert.match(refresh, /services\.list\(workspaceId, before\)/);
  assert.match(refresh, /if \(!page \|\| current !== generation\.current\) return/);
  assert.match(refresh, /setCampaigns\(page\.items\)/);
  assert.match(refresh, /campaigns\.length > 0 \? "refresh_error" : "error"/);
  assert.match(source, /Couldn’t refresh campaigns\. Showing the last loaded results\./);
  assert.match(source, /onClick=\{\(\) => void refreshCampaigns\(\)\}>Retry refresh/);
});

test("workspace changes clear the prior campaign page and filter state", () => {
  assert.match(source, /if \(workspaceScope\.current !== scope\) \{[\s\S]*?setCampaignUserId\(userId\);[\s\S]*?setCampaigns\(\[\]\);[\s\S]*?setCursor\(null\);[\s\S]*?setCampaignSearch\(""\);[\s\S]*?setStageFilter\(initialStage\);[\s\S]*?setKindFilter\("all"\);[\s\S]*?setState\("loading"\);/);
  assert.match(source, /const currentWorkspace = campaignWorkspaceId === workspaceId && campaignUserId === userId/);
  assert.match(source, /useEffect\(\(\) => \{\s*setStageFilter\(initialStage\);\s*\}, \[initialStage, workspaceId\]\)/,
    "a route-selected stage filter must track the current workspace and initial route state");
  assert.match(source, /\}, \[userId, workspaceId, services, retry, initialStage, initialPage\]\)/,
    "loading a campaign page must refresh when the route-selected stage changes");
  assert.match(source, /const visibleLoadedCampaigns = currentWorkspace\s*\? campaigns\.filter\(\(campaign\) => workspaceOwner \|\| campaign\.view_campaigns_visible === true\)\s*: \[\]/);
  assert.match(source, /aria-busy=\{!currentWorkspace \|\| state === "loading" \|\| state === "more" \|\| state === "refreshing"\}/);
});

test("campaign list revalidates on visible-page recovery and a coalesced fallback", () => {
  const refreshEffect = source.match(/let scheduledRefresh: number \| null = null;([\s\S]*?)\n  \}, \[userId, workspaceId\]\);/)?.[1] ?? "";
  assert.match(refreshEffect, /scheduledRefresh !== null/);
  assert.match(refreshEffect, /window\.setTimeout\([\s\S]*?, 140\)/);
  assert.match(refreshEffect, /document\.visibilityState === "visible" && document\.hasFocus\(\) !== false/);
  assert.match(refreshEffect, /window\.setInterval\(scheduleRefresh, 60_000\)/);
  for (const event of ["focus", "online"]) {
    assert.match(refreshEffect, new RegExp(`addEventListener\\("${event}", scheduleRefresh\\)`));
    assert.match(refreshEffect, new RegExp(`removeEventListener\\("${event}", scheduleRefresh\\)`));
  }
  assert.match(refreshEffect, /const onPageShow = \(event: PageTransitionEvent\) => \{\s*if \(event\.persisted\) scheduleRefresh\(\)/);
  assert.match(refreshEffect, /window\.addEventListener\("pageshow", onPageShow\)/);
  assert.match(refreshEffect, /window\.removeEventListener\("pageshow", onPageShow\)/);
  assert.match(refreshEffect, /document\.addEventListener\("visibilitychange", onVisibilityChange\)/);
  assert.match(refreshEffect, /document\.removeEventListener\("visibilitychange", onVisibilityChange\)/);
  assert.match(refreshEffect, /window\.clearInterval\(fallbackRefresh\)/);
  assert.match(source, /refreshVisibleData\.current = \(\) => \{ void refreshCampaigns\(\); \}/);
});

test("refresh status and retry controls remain accessible and responsive", () => {
  assert.match(source, /aria-label="Refresh campaigns"[\s\S]*?aria-busy=\{state === "refreshing"\}/);
  assert.match(source, /state === "refreshing" && visibleLoadedCampaigns\.length > 0[\s\S]*?role="status"/);
  assert.match(source, /state === "refresh_error" && <div className="brand-campaigns__refresh-error" role="alert">/);
  assert.match(styles, /\.brand-campaigns__refresh\)[\s\S]*?min-height: 44px/);
  assert.match(styles, /\.brand-campaigns__refresh-error[\s\S]*?display: flex/);
});

test("campaign format actions and applicant summaries avoid repeated copy", () => {
  assert.match(source, /Choose a format to start a draft\./);
  assert.match(source, /aria-label=\{creating === key \? `Creating \$\{label\} draft` : `Create \$\{label\} draft`\}/);
  assert.match(source, /brand-campaigns__create-mark/);
  assert.doesNotMatch(source, /kindDetails|brand-campaigns__create-action|Create draft/);
  assert.match(source, /campaign\.pending_review_count > 0 && <span className="has-review">/);
  assert.match(source, /campaign\.pending_review_count > 0 \? "Review applicants" : "View applicants"/);
  assert.doesNotMatch(source, /Review applicants · \$\{campaign\.pending_review_count\}/);
  assert.match(styles, /\.brand-campaigns__create-mark[\s\S]*?border-radius: 50%/);
  assert.match(styles, /\.brand-campaigns__create button:nth-child\(3\) \.brand-campaigns__create-mark[\s\S]*?var\(--campaign-meta-ink\)/);
});

test("ambiguous campaign draft creation survives refresh and retries the exact scoped request", () => {
  assert.match(source, /readPendingBrandCampaignCreate\(campaignCreateStorage\(\), userId, workspaceId\)/);
  assert.match(source, /pendingCreateRequestId\.current = attempt\?\.requestId \?\? null/);
  assert.match(source, /createSession\.hasPendingResult[\s\S]*?createSession\.retryPending\(\)[\s\S]*?: await createSession\.create\(\{ kind: pendingAttempt\.kind, visibility: pendingAttempt\.visibility \}\)/);
  assert.match(source, /clearBrandCampaignCreateAttempt\(campaignCreateStorage\(\), ownerId, targetWorkspaceId, pendingAttempt\.requestId\)/);
  assert.match(source, /disabled=\{!createAttemptReady \|\| !!creating \|\| createUncertain\}/);
  assert.match(source, /Retry \$\{kinds\.find\(\(\{ key \}\) => key === pendingCreate\.kind\)/);
});

test("campaign creation is scoped to the owner/workspace that started it", () => {
  assert.match(source, /\), \[services, userId, workspaceId\]\)/,
    "a new identity must get a fresh retry session");
  assert.match(source, /const current = \+\+creationGeneration\.current[\s\S]*?return \(\) => \{[\s\S]*?creationGeneration\.current \+= 1/,
    "scope cleanup invalidates any pending create response");
  const create = source.match(/async function createDraft\(kind: CampaignType \| null\) \{([\s\S]*?)\n  \}/)?.[1] ?? "";
  assert.match(create, /const currentGeneration = creationGeneration\.current/);
  assert.match(create, /const ownerId = userId/);
  assert.match(create, /const targetWorkspaceId = workspaceId/);
  assert.match(create, /clearBrandCampaignCreateAttempt\(campaignCreateStorage\(\), ownerId, targetWorkspaceId, pendingAttempt\.requestId\);\s*if \(currentGeneration !== creationGeneration\.current\) return;/);
  assert.match(create, /if \(currentGeneration !== creationGeneration\.current\) return;[\s\S]*?window\.location\.assign/);
  assert.match(create, /finally \{\s*if \(currentGeneration === creationGeneration\.current\) setCreating\(null\);/);
});

test("campaign stages reflect published, draft-check, and paused/past states", () => {
  const stage = source.match(/function campaignStage\(summary: BrandCampaignSummary\): CampaignStage \{([\s\S]*?)\n\}/)?.[1] ?? "";
  assert.match(stage, /case "published": return "published"/);
  assert.match(stage, /case "draft":[\s\S]*?case "pending_checks": return "drafts"/);
  assert.match(stage, /case "paused":[\s\S]*?case "filled_or_closed":[\s\S]*?case "archived":[\s\S]*?case "removed": return "past"/);
  assert.match(source, /label: "Published"/);
  assert.match(source, /label: "Drafts & checks"/);
  assert.match(source, /label: "Paused & past"/);
});

test("campaign search only filters loaded results and makes pagination scope clear", () => {
  assert.match(source, /aria-label="Search loaded campaigns"/);
  assert.match(source, /Search applies to loaded campaigns\. Load more for older results\./);
  assert.match(source, /campaignMatchesSearch\(campaign, normalizedCampaignSearch\)/);
  assert.match(source, /visibleLoadedCampaigns\.filter\(/);
  assert.match(source, /No loaded campaigns match\./);
  assert.match(source, /Load more to search older campaigns\./);
  assert.match(source, /Clear search and filters/);
  assert.match(styles, /\.brand-campaigns__search-field input:focus-visible/);
  assert.match(styles, /@media \(max-width: 760px\)[\s\S]*?\.brand-campaigns__search\)/);
});
