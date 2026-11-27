import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const read = (path) => readFileSync(new URL(path, import.meta.url), "utf8");

test("TikTok performance reads, refreshes and connection starts use the routed Creator's token", () => {
  const component = read("../src/components/desks/creator-performance.tsx");
  assert.match(component, /runWithOwnerAccess\(client, userId, loadMyCreatorPerformance\)/);
  for (const name of ["tiktok-connection", "creator-performance"]) {
    assert.match(component, new RegExp(`runWithOwnerAccess\\(client, userId, \\(ownerClient\\) =>\\s*ownerClient\\.functions\\.invoke\\("${name}"`));
  }
  assert.doesNotMatch(component, /client\.functions\.invoke\("(?:tiktok-connection|creator-performance)"/);
});

test("Instagram performance reads and refreshes use the routed Creator's token", () => {
  const component = read("../src/components/desks/creator-platform-performance.tsx");
  assert.match(component, /runWithOwnerAccess\(client, userId, loadMyCreatorInstagramPerformance\)/);
  assert.match(component, /runWithOwnerAccess\(client, userId, \(ownerClient\) =>\s*refreshCreatorPerformance\(ownerClient, "instagram", connectionID\)/);
  assert.doesNotMatch(component, /loadMyCreatorInstagramPerformance\(client\)|refreshCreatorPerformance\(client, "instagram"/);
});
