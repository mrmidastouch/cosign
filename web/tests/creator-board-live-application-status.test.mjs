import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { test } from "node:test";
import { CreatorBoardApplicationStatusReads, creatorBoardPendingStatus } from "../src/lib/creator-board-application-status-reads.ts";

const board = await readFile(new URL(
  "../src/components/board/creator-board.tsx", import.meta.url,
), "utf8");

test("unconfirmed owner-scoped application states remain explicit through loading and failure", () => {
  assert.equal(creatorBoardPendingStatus(true, false, false), "Checking application status…");
  assert.equal(creatorBoardPendingStatus(true, false, true), "Application status unavailable");
  assert.equal(creatorBoardPendingStatus(true, true, true), null, "confirmed status remains visible after a failed refresh");
  assert.equal(creatorBoardPendingStatus(false, false, false), null, "anonymous and browse-only pages show public intake");
  assert.match(board, /deadline && !awaitingApplicationStatus && !hasApplication/);
  assert.match(board, /statuses === null && statusRequest !== null/);
});

test("Creator Board refreshes pinned application states from owner notifications", () => {
  assert.match(board, /subscribeToMyNotificationChanges\(/,
    "the Board listens to the same private notification invalidation as the notification feed");
  assert.match(board, /notificationClient\.auth\.onAuthStateChange/,
    "the live channel follows the signed-in Creator identity");
  assert.match(board, /notificationClient\.auth\.getUser\(\)/,
    "the initial private subscription is owner scoped");
  assert.match(board, /refreshApplicationStatuses\.current\(\)/,
    "a notification refreshes status without a full campaign/media reload");
  assert.match(board, /services\.statuses\(snapshot, ownerUserId\)/,
    "the refresh uses the batched status RPC under the authenticated route owner");
  assert.match(board, /statusReads\.current\.invalidate\(\)/,
    "an identity change invalidates in-flight status reads");
  assert.match(board, /current !== generation\.current/,
    "late status responses cannot overwrite a newer Board query");
  assert.match(board, /applicationStatusConfirmed: true/,
    "a successful empty batch confirms that loaded campaigns have no application");
  assert.match(board, /applicationStatusError && <p[\s\S]*?role="alert"[\s\S]*?Retry status update/,
    "a failed status refresh preserves the previous status and offers a retry");
});

test("a late Board status page cannot replace a newer status for the same campaign", () => {
  const reads = new CreatorBoardApplicationStatusReads();
  const first = { campaign_id: "AAAAAAAA-AAAA-4AAA-8AAA-AAAAAAAAAAAA", published_version: 3 };
  const second = { campaign_id: "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb", published_version: 1 };
  const initialPageRead = reads.begin([first, second]);
  const newerNotificationRead = reads.begin([{ ...first, campaign_id: first.campaign_id.toLowerCase() }]);

  assert.equal(reads.isLatest(initialPageRead, first), false,
    "the delayed initial response is stale for the campaign rechecked by a notification");
  assert.equal(reads.isLatest(initialPageRead, second), true,
    "the initial response can still fill a separate campaign the newer read did not include");
  assert.equal(reads.isLatest(newerNotificationRead, first), true,
    "UUID casing does not split a campaign status identity");

  reads.invalidate();
  assert.equal(reads.isLatest(newerNotificationRead, first), false,
    "an account switch invalidates every outstanding owner-scoped status read");
});

test("notification invalidation also has focus, visibility, reconnect, and online recovery", () => {
  assert.match(board, /subscribeToMyNotificationChanges\([\s\S]*?schedule, schedule/,
    "a Realtime reconnect invalidates stale application state");
  assert.match(board, /window\.addEventListener\("focus", schedule\)/);
  assert.match(board, /window\.addEventListener\("pageshow", schedule\)/);
  assert.match(board, /window\.addEventListener\("online", schedule\)/);
  assert.match(board, /document\.addEventListener\("visibilitychange", onVisibilityChange\)/);
  assert.match(board, /unsubscribe\(\);[\s\S]*?removeEventListener\("focus", schedule\)/,
    "the owner channel and browser listeners are removed when the route unmounts");
});

test("initial and paged status reads apply only while they remain latest per campaign", () => {
  assert.match(board, /const statusRequest = canReadStatuses \? statusReads\.current\.begin\(page\.cards\.map/,
    "first-page reads are tracked per campaign version after owner validation");
  assert.match(board, /statusReads\.current\.isLatest\(statusRequest, \{\s*campaign_id: card\.campaign_id, published_version: card\.published_version,\s*\}\)/,
    "first-page results cannot overwrite newer notification refreshes");
  assert.equal((board.match(/const statusRequest = canReadStatuses \? statusReads\.current\.begin\(page\.cards\.map/g) ?? []).length, 2,
    "pagination reads use the same owner and per-campaign freshness fences");
});


test("status reads do not wait for campaign media", () => {
  assert.match(board, /for \(const loaded of page\.cards\)[\s\S]*?withBoardReadTimeout\(Promise\.resolve\(\)\.then\(\(\) => services\.media\(loaded\)\)\)/);
  assert.equal((board.match(/loadCardMedia\(page, \(\) =>/g) ?? []).length, 2);
  assert.equal((board.match(/if \(canReadStatuses && statusRequest !== null\) \{\s*void withBoardReadTimeout\(services\.statuses/g) ?? []).length, 2);
  assert.doesNotMatch(board, /const \[media, statuses\] = await Promise\.all/);
});
