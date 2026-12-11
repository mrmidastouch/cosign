import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import test from "node:test";

const [entry, creatorDeals, creatorRoute, brandInbox] = await Promise.all([
  readFile(new URL("../src/components/notification-entry-link.tsx", import.meta.url), "utf8"),
  readFile(new URL("../src/components/deals/creator-deals.tsx", import.meta.url), "utf8"),
  readFile(new URL("../src/app/deals/page.tsx", import.meta.url), "utf8"),
  readFile(new URL("../src/components/brand/brand-private-inbox.tsx", import.meta.url), "utf8"),
]);

test("notification entry unread counts refresh from owner-scoped realtime invalidations", () => {
  assert.match(entry, /subscribeToMyNotificationChanges\(/);
  assert.match(entry, /client, userId, scheduleRefresh, scheduleRefresh, scheduleRefresh/);
  assert.match(entry, /countMyUnreadNotifications\(client, role\)/);
  assert.match(entry, /window\.setTimeout\([\s\S]*?\}, 100\)/);
});

test("notification entry rechecks when the page returns or connectivity recovers", () => {
  assert.match(entry, /window\.addEventListener\("focus", scheduleRefresh\)/);
  assert.match(entry, /window\.addEventListener\("pageshow", scheduleRefresh\)/);
  assert.match(entry, /window\.addEventListener\("online", scheduleRefresh\)/);
  assert.match(entry, /document\.addEventListener\("visibilitychange", onVisibility\)/);
  assert.match(entry, /document\.visibilityState !== "visible"/);
});

test("notification entry drops a stale badge when the authenticated owner changes", () => {
  assert.match(entry, /client\.auth\.onAuthStateChange/);
  assert.match(entry, /let ownerSessionValid = false/);
  assert.doesNotMatch(entry, /if \(_event === "INITIAL_SESSION"\) return/);
  assert.match(entry, /session\?\.user\.id\.toLowerCase\(\) !== userId\.toLowerCase\(\)/);
  assert.match(entry, /setUnread\(null\);\s*router\.replace\("\/"\)/);
  assert.match(entry, /key=\{`\$\{props\.role\}:\$\{props\.userId\}`\}/);
});

test("Creator and Brand notification links pass the server-authenticated owner", () => {
  assert.match(creatorRoute, /<CreatorDeals[\s\S]*?userId=\{data\.user\.id\}/);
  assert.match(creatorDeals, /<NotificationEntryLink role="creator" userId=\{userId\}/);
  assert.match(brandInbox, /<NotificationEntryLink role="brand"\s*userId=\{userId\}/);
});
