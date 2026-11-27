import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import test from "node:test";

const [refresh, views, creatorRoute, brandRoute] = await Promise.all([
  readFile(new URL("../src/components/desks/desk-live-refresh.tsx", import.meta.url), "utf8"),
  readFile(new URL("../src/components/desks/desk-views.tsx", import.meta.url), "utf8"),
  readFile(new URL("../src/app/app/creator/desk/page.tsx", import.meta.url), "utf8"),
  readFile(new URL("../src/app/app/brand/desk/page.tsx", import.meta.url), "utf8"),
]);

test("authenticated Creator and Brand Desks refresh from private notification changes", () => {
  assert.match(refresh, /subscribeToMyNotificationChanges\(/);
  assert.match(refresh, /client, userId, scheduleRefresh, scheduleRefresh, scheduleRefresh/);
  assert.match(refresh, /ownerSessionValid && document\.visibilityState === "visible"/);
  assert.match(refresh, /router\.refresh\(\)/);
  assert.match(refresh, /window\.setTimeout\(refresh, 140\)/);
  assert.match(views, /<DeskLiveRefresh key=\{userId\} userId=\{userId\}>/);
  assert.equal((views.match(/<DeskLiveRefresh key=\{userId\} userId=\{userId\}>/g) ?? []).length, 2);
  assert.match(refresh, /return ownerVerified\s*\?\s*children/);
  assert.match(views, /export function CreatorDeskView\(\{ userId,/);
  assert.match(views, /export function BrandDeskView\(\{ userId,/);
});

test("Desk bootstrap checks the authenticated browser owner before exposing server data or subscribing", () => {
  assert.match(refresh, /client\.auth\.getUser\(\)/);
  assert.match(refresh, /data\.user\?\.id\.toLowerCase\(\) !== userId\.toLowerCase\(\)/);
  assert.match(refresh, /if \(error \|\| data\.user\?\.id\.toLowerCase\(\) !== userId\.toLowerCase\(\)\)\s*\{\s*blockMismatchedSession\(\);\s*return;\s*\}\s*ownerSessionValid = true;\s*setOwnerVerified\(true\);\s*unsubscribe = subscribeToMyNotificationChanges/);
  assert.match(refresh, /sessionBlocked\) return/);
  assert.match(refresh, /router\.replace\("\/"\)/);
  assert.match(refresh, /subscription\.unsubscribe\(\)/);
});

test("Desk server data revalidates when the page resumes or connectivity returns", () => {
  assert.match(refresh, /window\.addEventListener\("focus", scheduleRefresh\)/);
  assert.match(refresh, /window\.addEventListener\("pageshow", scheduleRefresh\)/);
  assert.match(refresh, /window\.addEventListener\("online", scheduleRefresh\)/);
  assert.match(refresh, /document\.addEventListener\("visibilitychange", onVisibilityChange\)/);
  assert.match(refresh, /document\.visibilityState === "visible"/);
  assert.match(refresh, /document\.visibilityState !== "visible"/);
  assert.match(refresh, /window\.removeEventListener\("focus", scheduleRefresh\)/);
  assert.match(refresh, /document\.removeEventListener\("visibilitychange", onVisibilityChange\)/);
});

test("Desk realtime subscription is bound to the authenticated owner and redirects after identity changes", () => {
  assert.match(creatorRoute, /const authenticatedUserId = auth\.user\.id/);
  assert.match(creatorRoute, /<CreatorDeskView\s+userId=\{authenticatedUserId\}/);
  assert.match(brandRoute, /<BrandDeskView\s+userId=\{auth\.user\.id\}/);
  assert.match(refresh, /session\?\.user\.id\.toLowerCase\(\) !== userId\.toLowerCase\(\)/);
  assert.match(refresh, /if \(timer !== null\) window\.clearTimeout\(timer\)/);
  assert.match(refresh, /unsubscribe\(\);[\s\S]*router\.replace\("\/"\)/);
  assert.match(refresh, /subscription\.unsubscribe\(\)/);
});
