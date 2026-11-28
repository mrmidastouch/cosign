import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import { CreatorCommunityOwnerFence } from "../src/lib/creator-community-owner-fence.ts";

const component = readFileSync(new URL("../src/components/community/creator-community.tsx", import.meta.url), "utf8");

test("Creator Friends reads stay current through refresh and invalidate on account change or sign-out", () => {
  const first = "11111111-1111-4111-8111-111111111111";
  const second = "22222222-2222-4222-8222-222222222222";
  const fence = new CreatorCommunityOwnerFence();
  assert.equal(fence.begin(), null);
  assert.equal(fence.setOwner(first), true);
  const firstRead = fence.begin();
  assert.ok(firstRead);
  assert.equal(fence.isCurrent(firstRead), true);
  assert.equal(fence.setOwner(first.toUpperCase()), false);
  assert.equal(fence.isCurrent(firstRead), true);
  assert.equal(fence.setOwner(second), true);
  assert.equal(fence.isCurrent(firstRead), false);
  const secondRead = fence.begin();
  assert.ok(secondRead);
  assert.equal(fence.setOwner(null), true);
  assert.equal(fence.begin(), null);
  assert.equal(fence.isCurrent(secondRead), false);
});

test("Creator Friends clears account-scoped state and replaces retry state on auth changes", () => {
  assert.match(component, /client\.auth\.onAuthStateChange/);
  assert.match(component, /ownerFence\.current\.setOwner\(session\?\.user\.id \?\? null\)/);
  assert.match(component, /setRows\(\[\]\); setCursor\(null\); setPortraits\(\{\}\); setState\("loading"\)/);
  assert.match(component, /setBlocked\(\[\]\); setBlockedState\("loading"\)/);
  assert.match(component, /setFound\(null\); setFoundPortrait\(null\)/);
  assert.match(component, /setBusy\(false\); setRetryPending\(false\); setPendingCommand\(null\)/);
  assert.match(component, /new CreatorFriendActionSession\(client, undefined, \(request\) => \{[\s\S]*?runWithOwnerAccess\(client, authOwnerId, request\)/);
  assert.match(component, /\}, \[authOwnerId, client\]\)/);
});

test("private list, portrait, search, and action completions are fenced to their Creator", () => {
  assert.match(component, /ownerFence\.current\.isCurrent\(ownerRead\)/);
  assert.match(component, /loadedOwnerId !== authOwnerId/);
  assert.match(component, /Sign in to view your Creator connections\./);
  assert.match(component, /href="\/auth\?mode=signin"/);
  assert.match(component, /if \(ownerFence\.current\.isCurrent\(ownerRead\)\) setBusy\(false\)/);
  assert.match(component, /runWithOwnerAccess\(client, authOwnerId,\s*\(owner\) => services\.list\(owner/);
  assert.match(component, /runWithOwnerAccess\(client, authOwnerId, \(owner\) => services\.blocked\(owner\)/);
  assert.match(component, /runWithOwnerAccess\(client, authOwnerId, \(owner\) => services\.search\(owner/);
});
