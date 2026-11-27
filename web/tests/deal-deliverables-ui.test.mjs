import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

const panel = readFileSync(new URL("../src/components/deals/deal-deliverables-panel.tsx", import.meta.url), "utf8");

test("deliverable state is scoped to the signed-in role, user, and deal", () => {
  assert.match(panel, /"cosign:deliverable-submit:" \+ role \+ ":" \+ userId \+ ":" \+ dealId/);
  assert.match(panel, /const scopedItems = scope === storageKey \? items : \[\]/);
  assert.match(panel, /const scopedDrafts = scope === storageKey \? drafts : \{\}/);
  assert.match(panel, /const scopedFeedback = scope === storageKey \? feedback : \{\}/);
  assert.match(panel, /const scopedPending = scope === storageKey \? pending : null/);
  assert.match(panel, /scopedLoadState === "ready" && scope === storageKey/);
});

test("switching deals clears old submissions, form drafts, review feedback, and notices", () => {
  assert.match(panel, /if \(scope !== storageKey\) \{[\s\S]*?setItems\(\[\]\);[\s\S]*?setDrafts\(\{\}\);[\s\S]*?setFeedback\(\{\}\);[\s\S]*?setPending\(null\);[\s\S]*?setNotice\(""\);[\s\S]*?setScope\(storageKey\)/);
  assert.match(panel, /const scopedLoadState = scope === storageKey \? loadState : "loading"/);
});

test("late fetch and mutation results cannot replace the active deal workspace state", () => {
  assert.match(panel, /if \(scopeRef\.current !== requestedScope\) return \[\]/);
  assert.match(panel, /requestGeneration\.current === generation/);
  assert.match(panel, /if \(scopeRef\.current !== storageKey\) return/);
  assert.match(panel, /finally \{\s*activeSubmit\.current = false;\s*if \(scopeRef\.current === storageKey\) setBusyId\(null\);\s*\}/);
});

test("restored idempotent submission attempts are checked against the current deal", () => {
  assert.match(panel, /attempt\.dealId\.toLowerCase\(\) !== dealId\.toLowerCase\(\)/);
  assert.match(panel, /raw\.expectedVersion < 0/);
  assert.match(panel, /normalizeHttpsLink\(raw\.url\) !== raw\.url/);
  assert.match(panel, /Retry the same link/);
});

test("a confirmed send keeps its exact retry until the saved state or the replacement confirms it", () => {
  const submit = panel.match(/async function submit\(item: DealDeliverable, retrySaved: boolean\) \{([\s\S]*?)\n  \}\n\n  async function reviewAction/)?.[1];
  assert.ok(submit, "deliverable submit handler exists");
  assert.match(submit, /await runWithOwnerAccess\(client, userId, \(ownerClient\) => submitDealDeliverableLink\(ownerClient, attempt\)\);\s*\} catch \(cause\)/);
  assert.match(submit, /const latest = await refresh\(\);[\s\S]*?if \(hasDealDeliverableSubmission\(latest, attempt\)\) \{\s*confirmSubmission\(attempt,/);
  assert.match(submit, /const newerLink = hasNewerDeliverableVersion\(latest, attempt\);\s*if \(hasDealDeliverableSubmission\(latest, attempt\) \|\| newerLink\)/);
  assert.match(panel, /const confirmSubmission = useCallback\(\(attempt: PendingSubmit, newerLink = false\) => \{\s*if \(scopeRef\.current !== storageKey \|\| pendingSubmissionId\.current !== attempt\.requestId\) return;\s*storePending\(null, attempt\.requestId\)/);
  assert.match(submit, /server accepted your link, but saved history hasn’t caught up yet\. Retry the same link/);
  assert.match(submit, /server accepted your link, but saved history could not refresh\. Retry the same link/);
  assert.match(submit, /finally \{\s*activeSubmit\.current = false;\s*if \(scopeRef\.current === storageKey\) setBusyId\(null\);/);
});

test("a replaced link is recovered with an owner-scoped exact read", () => {
  assert.match(panel, /else if \(newerLink\) \{[\s\S]*?runWithOwnerAccess\(client, userId, \(ownerClient\) =>\s*hasDealDeliverableSubmissionReceipt\(ownerClient, pending\)\)/);
  assert.match(panel, /if \(active && confirmed && !activeSubmit\.current\) confirmSubmission\(pending, true\)/);
  assert.match(panel, /normalizeHttpsLink\(current\[attempt\.deliverableId\]\) === attempt\.url/);
});

test("deliverable status follows the other participant's notifications with a visible online fallback", () => {
  assert.match(panel, /subscribeToMyNotificationChanges\(\s*client, userId, scheduleRefresh, scheduleRefresh, scheduleRefresh/);
  assert.match(panel, /startVisibleOnlineRefreshPoll\(scheduleRefresh\)/);
  assert.match(panel, /await refresh\(\);[\s\S]*?setBackgroundRefreshFailed\(false\)/);
  assert.match(panel, /Updates couldn’t be checked\. Showing the last confirmed status\./);
  assert.match(panel, /stopFallbackPoll\(\);\s*unsubscribe\(\)/);
  assert.match(panel, /scopeRef\.current !== storageKey/);
});

test("uncertain Brand review actions keep the exact request and payload for retry", () => {
  assert.match(panel, /"cosign:deliverable-review:" \+ role \+ ":" \+ userId \+ ":" \+ dealId/);
  assert.match(panel, /parsePendingReview\(savedReview, dealId\)/);
  assert.match(panel, /const attempt: PendingReview = saved \?\? \{/);
  assert.match(panel, /if \(!saved\) storePendingReview\(attempt\)/);
  assert.match(panel, /reviewAction\(item, reviewAttempt\.action, true\)/);
  assert.match(panel, /Retry same action/);
  assert.match(panel, /We couldn’t confirm this review action\. Retry the same action to confirm it\./);
});

test("Brand deliverable review is entered through the selected active workspace and exact deal", () => {
  const route = readFileSync(new URL("../src/app/brand/inbox/[id]/page.tsx", import.meta.url), "utf8");
  assert.match(route, /listActiveBrandInboxWorkspaces\(client, data\.user\.id\)/);
  assert.match(route, /options\.find\(\(option\) => option\.id === workspace\.toLowerCase\(\)\)/);
  assert.match(route, /loadBrandDealConversationContext\(client, selected\.id, id\)/);
  assert.match(route, /<DealDeliverablesPanel dealId=\{id\.toLowerCase\(\)\} userId=\{data\.user\.id\} role="brand"/);
});
