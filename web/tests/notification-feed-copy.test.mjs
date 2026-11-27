import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import test from "node:test";

const source = await readFile(new URL(
  "../src/components/notification-feed.tsx", import.meta.url,
), "utf8");

test("under-review notifications use campaign-specific copy", () => {
  assert.match(source, /event === "application_under_review"\) return "Application under review"/);
  assert.match(source, /row\.event_type === "application_under_review"\s*\? "View campaign"/);
});

test("passed applications get concise Creator-facing decision copy", () => {
  assert.match(source, /event === "application_passed"\) return "Application decision"/);
  assert.match(source, /row\.event_type === "application_passed"\s*\? "You weren’t selected for this campaign"/);
});

test("completion notifications ask the Brand to review submitted work", () => {
  assert.match(source, /event === "completion_submitted"\) return "Completion ready for review"/);
  assert.match(source, /row\.event_type === "completion_submitted"\s*\? "Review the Creator’s completed work"/);
});

test("support reply notifications use generic private-case copy", () => {
  assert.match(source, /event === "support_ticket_reply"\) return "Support replied"/);
  assert.match(source, /row\.event_type === "support_ticket_reply"\s*\? "Open your support case"/);
});

test("unread notifications can be marked read without opening their destination", () => {
  assert.match(source, /async function markRead\(row: InAppNotification\)/);
  assert.match(source, /markMyNotificationRead\(ownerClient, row\.notification_id\)/);
  assert.match(source, /className="notification-feed__mark-read"/);
  assert.match(source, /readErrorId === row\.notification_id \? "Retry" : "Mark read"/);
});

test("notification feed can mark only loaded unread rows as read", () => {
  assert.match(source, /async function markLoadedRead\(\)/);
  assert.match(source, /const unreadRows = rows\.filter\(\(row\) => !row\.read_at\)/);
  assert.match(source, /markMyVisibleNotificationsRead\(/);
  assert.match(source, /"Mark loaded as read"/);
  assert.match(source, /"Retry remaining"/);
  assert.match(source, /Couldn’t mark \{loadedReadFailedCount\} notification/);
  assert.match(source, /Retry the remaining unread items/);
  assert.match(source, /disabled=\{changingReadState \|\| state === "more"\}\n\s+aria-label=\{`Mark \$\{loadedUnreadCount\} loaded notifications as read`\}/);
});
