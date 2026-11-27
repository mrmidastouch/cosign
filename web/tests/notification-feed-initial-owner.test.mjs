import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import test from "node:test";

const feed = await readFile(new URL(
  "../src/components/notification-feed.tsx", import.meta.url,
), "utf8");

test("the first notification read is gated until the browser owner is confirmed", () => {
  assert.match(feed, /let sessionMatchesOwner = false;/);
  const refresh = feed.match(/async function refresh\(initial = false\) \{([\s\S]*?)\n    \}/)?.[1] ?? "";
  assert.match(refresh, /if \(!active \|\| !sessionMatchesOwner \|\|[\s\S]*?document\.visibilityState !== "visible"\) return;/);
  const initialSession = feed.match(/if \(event === "INITIAL_SESSION"\) \{([\s\S]*?)\n        \}/)?.[1] ?? "";
  assert.match(initialSession, /session\?\.user\.id\.toLowerCase\(\) !== userId\.toLowerCase\(\)/);
  assert.match(initialSession, /clearForSessionChange\(\);[\s\S]*?return;/);
  assert.match(initialSession, /sessionMatchesOwner = true;[\s\S]*?startRefreshSources\(\);[\s\S]*?void refresh\(true\);/);
});

test("Realtime and fallback refresh sources start only for the matching routed owner", () => {
  const startSources = feed.match(/const startRefreshSources = \(\) => \{([\s\S]*?)\n    \};/)?.[1] ?? "";
  assert.match(startSources, /if \(refreshSourcesStarted \|\| !sessionMatchesOwner\) return;/);
  assert.match(startSources, /subscribeToMyNotificationChanges\(/);
  assert.match(startSources, /startVisibleOnlineRefreshPoll\(scheduleRefresh\)/);
  assert.ok(feed.indexOf("const startRefreshSources") < feed.indexOf("sessionMatchesOwner = true;"));
});
