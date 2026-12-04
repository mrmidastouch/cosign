import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { test } from "node:test";

const feed = await readFile(new URL(
  "../src/components/notification-feed.tsx", import.meta.url,
), "utf8");

test("account changes invalidate pending notification actions before clearing private rows", () => {
  const clear = feed.match(/const clearForSessionChange = \(\) => \{([\s\S]*?)\n    \};/)?.[1] ?? "";
  assert.match(clear, /sessionMatchesOwner = false;[\s\S]*?generation\.current\+\+;/);
  assert.match(clear, /generation\.current\+\+;[\s\S]*?refreshGeneration\.current\+\+;/);
  assert.match(clear, /setRows\(\[\]\);[\s\S]*?setOpeningId\(null\);[\s\S]*?setMarkingReadId\(null\);/);
});

test("an unread notification does not navigate after its owner session changes mid-request", () => {
  const open = feed.match(/async function open\(row: InAppNotification\) \{([\s\S]*?)\n  \}/)?.[1] ?? "";
  assert.match(open, /const request = generation\.current;/);
  assert.match(open, /await runWithOwnerAccess\(client, userId, \(ownerClient\) =>\s*withBoardReadTimeout\(markMyNotificationRead\(ownerClient, row\.notification_id\)\)\);\s*if \(request !== generation\.current\) return;/);
  assert.ok(open.indexOf("if (request !== generation.current) return;")
    < open.indexOf("router.push(notificationDestination(row, role),"), "owner generation must be checked before routing");
});

test("mark-read results and retry indicators are ignored after an owner session change", () => {
  const markRead = feed.match(/async function markRead\(row: InAppNotification\) \{([\s\S]*?)\n  \}/)?.[1] ?? "";
  assert.match(markRead, /const request = generation\.current;/);
  assert.match(markRead, /await runWithOwnerAccess\(client, userId, \(ownerClient\) =>\s*withBoardReadTimeout\(markMyNotificationRead\(ownerClient, row\.notification_id\)\)\);\s*if \(request !== generation\.current\) return;/);
  assert.match(markRead, /if \(request !== generation\.current\) return;[\s\S]*?else setReadErrorId/);
  assert.match(markRead, /if \(request === generation\.current\) setMarkingReadId\(null\)/);
});
