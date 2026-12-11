import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

const root = new URL("../", import.meta.url);
const read = (path) => readFileSync(new URL(path, root), "utf8");

test("the authenticated Creator layout owns one shared streak check-in", () => {
  const layout = read("src/app/app/creator/layout.tsx");
  const bootstrap = read("src/components/desks/creator-progression-bootstrap.tsx");

  assert.match(layout, /identities\.role === "creator"\s*\?\s*<CreatorProgressionBootstrap key=\{user\.id\} userId=\{user\.id\}>\{children\}<\/CreatorProgressionBootstrap>/);
  assert.equal((bootstrap.match(/claimMyCreatorStreakCheckIn\(client, expectedOwnerId\)/g) ?? []).length, 1);
  assert.match(bootstrap, /CreatorLoginStreakContext\.Provider value=\{value\}/);
  assert.match(bootstrap, /const expectedOwnerId = userId\.toLowerCase\(\)/);
  assert.match(bootstrap, /client\.auth\.onAuthStateChange/);
  assert.match(bootstrap, /nextOwnerId !== expectedOwnerId[\s\S]*?invalidateOwnerSession\(\)/);
  assert.match(bootstrap, /request !== generation[\s\S]*?invalidateOwnerSession\(\)/);
  assert.match(bootstrap, /router\.refresh\(\)/);
  assert.match(bootstrap, /setState\(\(current\) => current\.status === "ready" \? current : \{ status: "loading" \}\)/);
  assert.match(bootstrap, /setState\(\(current\) => current\.status === "ready" \? current : \{ status: "error" \}\)/);
});

test("streak cards consume the workspace result instead of claiming on every mount", () => {
  const card = read("src/components/desks/creator-streak-card.tsx");

  assert.match(card, /useCreatorLoginStreak\(\)/);
  assert.match(card, /onClick=\{streak\?\.retry\}/);
  assert.doesNotMatch(card, /claimMyCreatorStreakCheckIn|createBrowserSupabaseClient|function checkIn\(/);
});
