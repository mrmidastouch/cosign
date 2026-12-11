import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { test } from "node:test";

const screen = await readFile(new URL(
  "../src/components/brand/brand-applicants.tsx", import.meta.url,
), "utf8");
const styles = await readFile(new URL(
  "../src/components/brand/brand-applicants.module.css", import.meta.url,
), "utf8");

test("search reset, pending edits, and loaded result scope are clear", () => {
  assert.match(screen, /const searchNotApplied = query\.trim\(\) !== search/);
  assert.match(screen, /aria-describedby=\{searchNotApplied \? "applicant-search-pending" : undefined\}/);
  assert.match(screen, /Search to apply changes\./);
  assert.match(screen, /Clear search and status filters/);
  assert.match(screen, /function clearSearchAndFilters\(\)[\s\S]*?setQuery\(""\)[\s\S]*?setSearch\(""\)[\s\S]*?setFilter\("all"\)[\s\S]*?searchInputRef\.current\?\.focus\(\)/);
  assert.match(screen, /const canShowApplicants = currentOwner && loadedQueryKey === queryKey/,
    "a filtered or previous page is hidden until the requested result scope loads");
});

test("applicant data and decisions stay bound to the server-rendered Brand owner", () => {
  const authScope = screen.match(/useEffect\(\(\) => \{[\s\S]*?client\.auth\.onAuthStateChange\([\s\S]*?\n  \}, \[client, normalizedUserId\]\);/)?.[0] ?? "";
  assert.match(authScope, /client\.auth\.onAuthStateChange/);
  assert.match(authScope, /client\.auth\.getUser\(\)/);
  assert.match(authScope, /actualOwnerId !== normalizedUserId \|\| actualOwnerId !== sessionOwnerId/);
  assert.match(authScope, /const clearOwnerData = \(\) => \{[\s\S]*?ownerGeneration\.current\+\+;[\s\S]*?generation\.current\+\+;[\s\S]*?passSessions\.current\.clear\(\);[\s\S]*?acceptSessions\.current\.clear\(\);[\s\S]*?setApplicants\(\[\]\);[\s\S]*?setSelected\(null\);[\s\S]*?setBrief\(null\);/);
  assert.match(screen, /const currentOwner = ownerSessionState === "ready" && verifiedOwnerId === normalizedUserId/);
  assert.match(screen, /const canShowApplicants = currentOwner && loadedQueryKey === queryKey/);
  assert.match(screen, /if \(!currentOwner\) return;\s*let active = true;\s*const current = \+\+generation\.current;[\s\S]*?listBrandApplicantPage/,
    "private applicant reads wait until the session matches the server-rendered owner");
  assert.match(screen, /if \(!currentOwner \|\| !applicant \|\| acceptUncertain/,
    "review actions are blocked when the session no longer matches the route owner");
  assert.match(screen, /if \(currentOwnerGeneration !== ownerGeneration\.current\) return;[\s\S]*?setAcceptedDealIds/,
    "a decision response cannot restore private application state after an owner switch");
  assert.match(screen, /ownerSessionState === "unavailable" && <div[\s\S]*?Sign in with a Brand account that can review this campaign/);
});

test("applicant pages include every applied brief version and keep the route scope fresh", () => {
  const allVersionReads = screen.match(/version: null, filter, search(?:, before: cursor)?/g) ?? [];
  assert.equal(allVersionReads.length, 2,
    "the first page and every continuation include applications from older brief versions");
  assert.match(screen, /const queryKey = `\$\{campaignId\}:\$\{workspaceId\}:\$\{campaignVersion\}:\$\{filter\}:\$\{search\}`/,
    "changing the published version invalidates the visible applicant page");
  assert.match(screen, /<dt>Applications to this brief<\/dt><dd>\{campaignApplicantCount\}<\/dd>/);
  assert.doesNotMatch(screen, /All applications \(\$\{campaignApplicantCount\}\)/,
    "the current-version count must not label the all-versions filter");
});

test("refresh keeps the loaded page available and pagination failure is announced", () => {
  const refresh = screen.match(/function refreshApplicants\(\) \{([\s\S]*?)\n  \}/)?.[1] ?? "";
  assert.match(refresh, /status === "loading" \|\| status === "more"/);
  assert.match(refresh, /setStatus\("loading"\)/);
  assert.match(refresh, /setRetry\(\(value\) => value \+ 1\)/);
  assert.match(screen, /Could not refresh the list\. Showing the last loaded results\./);
  assert.match(screen, /id="applicant-more-error" className=\{styles\.moreError\} role="alert"/);
  assert.match(screen, /More applications could not load\. Your current results are unchanged\./);
  assert.match(screen, /aria-describedby=\{status === "more_error" \? "applicant-more-error" : undefined\}/,
    "the retry control references the announced pagination error");
  assert.match(styles, /\.listControls[\s\S]*?\.resultCount[\s\S]*?\.moreError/);
});

test("stale decisions force a list refresh before another action", () => {
  assert.match(screen, /const stale = typeof cause === "object"/);
  assert.match(screen, /const stale = code === "P0001"/);
  assert.match(screen, /if \(stale\) setRetry\(\(value\) => value \+ 1\)/);
  assert.match(screen, /if \(stale \|\| code === "55000"\) setRetry\(\(value\) => value \+ 1\)/);
  assert.match(screen, /if \(!currentOwner \|\| !applicant \|\| passUncertain \|\| reviewUncertain \|\| decisionRefreshRequired/);
  assert.match(screen, /if \(!currentOwner \|\| !applicant \|\| acceptUncertain \|\| reviewUncertain \|\| decisionRefreshRequired/);
  assert.match(screen, /Refresh the applicant list to confirm the current status before deciding\./);
  assert.match(screen, /decisionRefreshRequired \? <div className=\{styles\.decisionRefresh\} role="alert"/);
  assert.match(screen, /role="status" aria-live="polite" aria-atomic="true"[\s\S]*?states\[selected\.application_state\]/);
  assert.match(screen, /aria-busy=\{actionBusy\}/);
  assert.match(screen, /role="group" aria-label="Confirm acceptance"/);
  assert.match(screen, /role="group" aria-label="Confirm passing on this application"/);
  assert.match(screen, /await session\.accept\(applicant\.application_id/);
  assert.match(screen, /await session\.pass\(applicant\.application_id/);
});

test("Accept is disabled until the exact application brief has loaded", () => {
  assert.match(screen, /const canAcceptSelected = currentOwner && selected !== null && applicantBriefConfirmedForDecision\(\s*brief, briefStatus, campaignId, selected\.campaign_version/);
  assert.match(screen, /\(!retryPending && \(!canAcceptSelected[\s\S]*?application_state\)\)\)/,
    "a new decision is rejected in code while the brief is loading or mismatched");
  assert.match(screen, /disabled=\{actionBusy \|\| !canAcceptSelected\}[\s\S]*?Confirm acceptance/);
  assert.match(screen, /disabled=\{actionBusy \|\| !canAcceptSelected\}[\s\S]*?Accept application/);
  assert.match(screen, /Load this application’s brief before accepting\./);
  assert.match(screen, /acceptUncertain \? <button[\s\S]*?Retry original Accept decision/,
    "the original idempotent request remains retryable after a lost response");
});

test("Brands can mark a submitted application in review exactly once", () => {
  assert.match(screen, /value: "under_review", label: "In review"/);
  assert.match(screen, /async function sendReviewUpdate\(retryPending: boolean\)[\s\S]*?applicant\.application_state !== "submitted"/);
  assert.match(screen, /session\.markUnderReview\(applicant\.application_id, workspaceId,[\s\S]*?applicant\.campaign_version\)/);
  assert.match(screen,
    /await session\.retryPending\(\)[\s\S]*?const currentState = await withOwner\(\(ownerClient\) => loadBrandApplicationState\(\s*ownerClient,[\s\S]*?application_state: currentState/,
    "the current status is read after the original mutation or retry receipt");
  assert.match(screen,
    /if \(!currentState \|\| currentState === "submitted" \|\| generation\.current !== listGeneration\) \{[\s\S]*?setDecisionRefreshRequired\(true\)/,
    "an unconfirmed current status holds decision controls until the refresh");
  assert.match(screen, /selected\.application_state === "submitted" && <button[\s\S]*?Mark under review/);
  assert.match(screen, /reviewUncertain \? <button[\s\S]*?Retry original review update/);
  assert.match(screen, /!acceptUncertain && !reviewUncertain[\s\S]*?application_state\)/,
    "a pending review update blocks a second concurrent terminal decision");
});
