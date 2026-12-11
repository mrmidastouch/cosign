import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import {
  canRefreshCreatorApplicationStatusNow, matchingCreatorApplicationState,
  shouldRefreshCreatorApplicationStatus,
} from "../src/lib/creator-application-status-refresh.ts";

const applicationId = "11111111-1111-4111-8111-111111111111";
const otherApplicationId = "22222222-2222-4222-8222-222222222222";
const component = readFileSync(new URL(
  "../src/components/board/campaign-application.tsx", import.meta.url,
), "utf8");

test("only the exact visible application receipt can receive a refreshed decision", () => {
  assert.equal(matchingCreatorApplicationState(applicationId, {
    application_id: applicationId.toUpperCase(), application_state: "accepted",
  }, "submitted"), "accepted");
  assert.equal(matchingCreatorApplicationState(applicationId, {
    application_id: otherApplicationId, application_state: "accepted",
  }, "submitted"), null);
  assert.equal(matchingCreatorApplicationState(applicationId, null, "submitted"), null);
});

test("status reconciliation never rolls a decision back to an earlier state", () => {
  assert.equal(matchingCreatorApplicationState(applicationId, {
    application_id: applicationId, application_state: "submitted",
  }, "under_review"), "under_review");
  assert.equal(matchingCreatorApplicationState(applicationId, {
    application_id: applicationId, application_state: "under_review",
  }, "accepted"), "accepted");
  assert.equal(shouldRefreshCreatorApplicationStatus(null), true);
  assert.equal(shouldRefreshCreatorApplicationStatus("submitted"), true);
  assert.equal(shouldRefreshCreatorApplicationStatus("under_review"), true);
  assert.equal(shouldRefreshCreatorApplicationStatus("accepted"), false);
  assert.equal(shouldRefreshCreatorApplicationStatus("passed"), false);
});

test("live status refresh requires the current owner and pauses during active workflows", () => {
  const ready = {
    ownerSessionValid: true, visible: true, hasReceipt: true, state: "submitted",
    applying: false, withdrawing: false, confirmingWithdrawal: false,
    statusReadInFlight: false,
  };
  assert.equal(canRefreshCreatorApplicationStatusNow(ready), true);
  assert.equal(canRefreshCreatorApplicationStatusNow({ ...ready, ownerSessionValid: false }), false);
  assert.equal(canRefreshCreatorApplicationStatusNow({ ...ready, visible: false }), false);
  assert.equal(canRefreshCreatorApplicationStatusNow({ ...ready, hasReceipt: false }), false);
  assert.equal(canRefreshCreatorApplicationStatusNow({ ...ready, applying: true }), false);
  assert.equal(canRefreshCreatorApplicationStatusNow({ ...ready, withdrawing: true }), false);
  assert.equal(canRefreshCreatorApplicationStatusNow({ ...ready, confirmingWithdrawal: true }), false);
  assert.equal(canRefreshCreatorApplicationStatusNow({ ...ready, statusReadInFlight: true }), false);
  assert.equal(canRefreshCreatorApplicationStatusNow({ ...ready, state: "accepted" }), false);
});

test("open receipts refresh on return and on a bounded visible-page fallback", () => {
  assert.match(component, /subscribeToMyNotificationChanges\(/,
    "an open application receipt listens to the owner's private notification invalidation");
  assert.match(component, /client\.auth\.onAuthStateChange/,
    "the live channel is active only for the Creator who owns this receipt");
  assert.match(component, /notificationSessionValid|ownerSessionValid/,
    "the notification cannot refresh status before the matching owner session is verified");
  assert.match(component, /window\.addEventListener\("focus", scheduleRefresh\)/);
  assert.match(component, /window\.addEventListener\("pageshow", scheduleRefresh\)/);
  assert.match(component, /window\.addEventListener\("online", scheduleRefresh\)/);
  assert.match(component, /document\.addEventListener\("visibilitychange", onVisibilityChange\)/);
  assert.match(component, /window\.setInterval\([\s\S]*?60_000\)/);
  assert.match(component, /document\.visibilityState === "visible"/);
  assert.match(component, /pendingRealtimeStatusRefresh\.current = true/,
    "a live event is retained until an in-flight application or withdrawal finishes");
  assert.match(component, /applying: busy,[\s\S]*withdrawing: withdrawalBusy,[\s\S]*confirmingWithdrawal: confirmWithdrawal/);
  assert.match(component, /statusReadInFlight\.current\) return/,
    "status reads do not overlap; queued invalidations flush after the current read");
});

test("status refresh rechecks the signed-in owner and exposes a manual retry", () => {
  const refresh = component.match(/const refreshApplicationStatus = useCallback\(async \(announce: boolean\) => \{([\s\S]*?)\n  \}, \[/)?.[1] ?? "";
  assert.ok(refresh, "status refresh callback exists");
  assert.match(component, /const readApplicationStatus = useCallback\(\(\) => runWithOwnerAccess\(client, userId, \(ownerClient\) =>\s*getCreatorApplicationStatus\(ownerClient, detail\.campaign_id, detail\.published_version\)/);
  assert.match(refresh, /await readApplicationStatus\(\)/);
  assert.match(refresh, /matchingCreatorApplicationState\(receipt, status, receiptState\)/);
  assert.match(component, /onClick=\{\(\) => void refreshApplicationStatus\(true\)\}/);
  assert.match(component, /Application status updated\./);
});
