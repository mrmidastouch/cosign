import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

const screen = readFileSync(new URL("../src/components/brand/brand-applicants.tsx", import.meta.url), "utf8");
const styles = readFileSync(new URL("../src/components/brand/brand-applicants.module.css", import.meta.url), "utf8");

test("late decision failures stay with the application that was submitted", () => {
  assert.equal((screen.match(/else if \(activeApplicantId\.current === applicant\.application_id\)/g) ?? []).length, 3,
    "review, Accept, and Pass non-stale errors are scoped to the open application");
  assert.equal((screen.match(/if \(activeApplicantId\.current === applicant\.application_id && stale\)/g) ?? []).length, 3,
    "review, Accept, and Pass stale responses are scoped to the open application");
  assert.match(screen, /activeApplicantId\.current = applicant\.application_id/,
    "opening an application records its identity for async result handling");
  assert.match(screen, /activeApplicantId\.current = null;\s*setSelected\(null\)/,
    "clearing the selected application invalidates pending UI updates");
});

test("a pending decision only blocks actions for its own application", () => {
  assert.match(screen, /const \[busyApplicants, setBusyApplicants\] = useState<ReadonlySet<string>>/,
    "pending work is tracked by application id");
  assert.match(screen, /const actionBusy = currentOwner && selected !== null && busyApplicants\.has\(selected\.application_id\)/,
    "the open applicant controls reflect only their own request and verified owner");
  assert.match(screen, /decisionInFlight\.current\.has\(applicant\.application_id\)/,
    "duplicate decisions for one applicant remain blocked");
});

test("applicant review uses persistent keyboard-operable selection", () => {
  assert.match(screen, /aria-label="Application queue"/);
  assert.match(screen, /aria-pressed=\{applicant\.application_id === selected\?\.application_id\}/,
    "the selected application is exposed on its queue button");
  assert.match(screen, /onClick=\{\(\) => openApplicant\(applicant\)\}/,
    "queue buttons keep the selected review in the page instead of opening a modal");
  assert.match(screen, /aria-label="Selected application"/);
  assert.doesNotMatch(screen, /<dialog/);
  assert.match(styles, /:is\(a, button, input\):focus-visible[\s\S]*?outline: 3px solid var\(--applicant-focus\)/,
    "keyboard users can see focus on the queue and review controls");
});

test("applicant queue and decision use the immutable applied brief version", () => {
  assert.match(screen, /version: null, filter, search/,
    "the queue includes applicants from earlier published versions");
  assert.match(screen, /Brief v\{applicant\.campaign_version\}/,
    "each applicant's pinned version is visible in the queue");
  assert.match(screen, /withOwner\(\(ownerClient, token\) => loadBrandApplicantBrief\(ownerClient, campaignId, workspaceId,\s*applicant\.application_id, applicant\.campaign_version, userId, canViewBudget, token\)\)\.then/,
    "the selected application's exact brief version uses the same authenticated user and budget scope");
  assert.match(screen, /applicantBriefConfirmedForDecision\(\s*brief, briefStatus, campaignId, selected\.campaign_version/,
    "acceptance is enabled only for the brief pinned to that application");
  assert.match(screen, /Accepting creates a shared deal with brief v\{selected\.campaign_version\}/,
    "the confirmation names the version that will carry into the deal");
});

test("loading the next applicant page announces progress to assistive technology", () => {
  assert.match(screen, /aria-live="polite" aria-busy=\{status === "more"\}/,
    "the pagination control announces its in-progress state");
  assert.match(screen, /status === "more" \? "Loading applicants…"/,
    "the visible label describes the same loading state");
});

test("applicant rows and review controls reflow at tablet and phone widths", () => {
  assert.match(styles, /@media \(max-width: 760px\)\s*\{[\s\S]*?:global\(\.brand-applicants__card\)\s*\{\s*grid-template-columns: minmax\(0, 1fr\)/,
    "the roster collapses to a single column on narrow screens");
  assert.match(styles, /@media \(max-width: 520px\)\s*\{[\s\S]*?:global\(\.brand-applicants__card-foot button\)\s*\{\s*flex: 1 1 100%/,
    "review actions remain full width and easy to tap on phones");
});

test("each roster row exposes its applied brief version, state, Creator and review action", () => {
  const row = screen.match(/<button type="button"\s+key=\{applicant\.application_id\}[\s\S]*?<\/button>/)?.[0] ?? "";
  assert.match(screen, /<article[^>]+aria-labelledby="applicant-campaign-title">[\s\S]*?<h2 id="applicant-campaign-title">\{campaignTitle\}<\/h2>/,
    "the campaign title stays visible above the applicant queue");
  assert.match(row, /applicationAge\(applicant\.submitted_at\)/);
  assert.match(row, /Brief v\{applicant\.campaign_version\}/,
    "each row keeps its own pinned brief version in the scan path");
  assert.match(row, /creator_display_name/);
  assert.match(row, /reviewQueueState[\s\S]*?states\[applicant\.application_state\]/);
  assert.match(row, /aria-pressed=\{applicant\.application_id === selected\?\.application_id\}/);
  assert.match(row, /onClick=\{\(\) => openApplicant\(applicant\)\}/,
    "one queue action opens either an actionable or read-only review based on state");
  assert.doesNotMatch(row, /\{applicant\.pitch\}/,
    "the list stays scannable; creator-written details appear in the selected review");
});

test("accept and pass hand off keyboard focus to the saved outcome", () => {
  assert.match(screen, /function focusDecisionOutcome\(outcome: "accepted" \| "passed"\)[\s\S]*?requestAnimationFrame\(\(\) => \{[\s\S]*?nextStep\?\.focus\(\)/,
    "focus moves after React has rendered and scrolls the saved outcome into view");
  assert.match(screen, /focusDecisionOutcome\("accepted"\)/,
    "acceptance moves focus into its deal handoff");
  assert.match(screen, /focusDecisionOutcome\("passed"\)/,
    "passing moves focus to the updated application status");
  assert.match(screen, /ref=\{applicationStateRef\} tabIndex=\{-1\} id="selected-applicant-state"/,
    "the updated application state can receive focus after Pass");
  assert.match(screen, /ref=\{acceptedOutcomeRef\} tabIndex=\{-1\}[\s\S]*?role="status"/,
    "the accepted deal handoff remains a focusable fallback when gated links are unavailable");
  assert.match(styles, /brand-applicants__state:focus-visible[\s\S]*?brand-applicants__accepted:focus-visible/,
    "programmatic focus has a visible outline when keyboard focus arrives");
});
