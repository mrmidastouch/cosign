import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { test } from "node:test";

const feed = await readFile(new URL(
  "../src/components/notification-feed.tsx", import.meta.url,
), "utf8");

test("notification feed recovers missed live events with visible online polling", () => {
  assert.match(feed, /import \{ startVisibleOnlineRefreshPoll \} from "@\/lib\/visible-online-refresh-poll"/);
  assert.match(feed, /stopFallbackPolling = startVisibleOnlineRefreshPoll\(scheduleRefresh\)/);
  assert.match(feed, /stopFallbackPolling\(\);\s*unsubscribe\(\);/);
  assert.match(feed, /const scheduleRefresh = \(\) => \{[\s\S]*?scheduledRefresh !== null[\s\S]*?window\.setTimeout/);
  assert.match(feed, /request === refreshGeneration\.current/);
});

test("notification refresh follows the exact oldest loaded notice while an explicit page request wins overlapping reads", () => {
  assert.match(feed, /compareIsoTimestamps\(left\.createdAt, right\.createdAt\)/);
  assert.match(feed, /refreshLoadedPages<InAppNotification, NotificationCursor>\(\s*1,[\s\S]*?through \? \{ cursor: through, compare: compareNotificationCursors \}/);
  assert.match(feed, /if \(initial && !hasLoaded\.current\) setState\("loading"\)/);
  assert.match(feed, /const \{ items, nextCursor \} = pageResult\.value;[\s\S]*?setCursor\(nextCursor\);/);
  assert.match(feed, /async function refresh\(initial = false\) \{\s*if \(!active \|\| !sessionMatchesOwner \|\| loadingMore\.current/);
  assert.match(feed, /async function loadMore\(\) \{[\s\S]*?refreshGeneration\.current\+\+;\s*loadingMore\.current = true;[\s\S]*?listMyNotificationPage\(ownerClient[\s\S]*?loadedThrough\.current = oldestNotificationCursor\(page\.notifications\)/);
});

test("notification read actions invalidate old counts and queue a fresh owner-scoped read", () => {
  assert.match(feed, /runWithOwnerAccess\(client, userId, \(ownerClient\) => Promise\.allSettled\(\[/);
  assert.match(feed, /function beginReadAction\(\): boolean \{\s*if \(reading\.current \|\| loadingMore\.current\) return false;\s*reading\.current = true;\s*refreshGeneration\.current\+\+;/);
  assert.match(feed, /function finishReadAction\(current: number\) \{\s*if \(current !== generation\.current\) return;\s*reading\.current = false;\s*feedActions\.current\?\.scheduleRefresh\(\)/);
  assert.match(feed, /return \(\) => \{\s*active = false;\s*generation\.current\+\+;/);
});
