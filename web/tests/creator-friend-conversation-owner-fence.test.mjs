import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import { AuthenticatedOwnerFence } from "../src/lib/authenticated-owner-fence.ts";

const conversation = readFileSync(new URL(
  "../src/components/community/creator-friend-conversation.tsx", import.meta.url,
), "utf8");

test("friend conversation owner fence rejects stale requests after sign-out or account switch", () => {
  const first = "11111111-1111-4111-8111-111111111111";
  const second = "22222222-2222-4222-8222-222222222222";
  const fence = new AuthenticatedOwnerFence();

  assert.equal(fence.begin(first), null);
  assert.equal(fence.setOwner(first), true);
  const firstRead = fence.begin(first);
  assert.ok(firstRead);
  assert.equal(fence.isCurrent(firstRead, first), true);
  assert.equal(fence.setOwner(first.toUpperCase()), false);
  assert.equal(fence.isCurrent(firstRead, first), true);
  assert.equal(fence.setOwner(second), true);
  assert.equal(fence.isCurrent(firstRead, first), false);
  assert.equal(fence.begin(first), null);
  assert.equal(fence.setOwner(null), true);
  assert.equal(fence.begin(second), null);
});

test("private friend messages and identity details clear when the route owner changes", () => {
  const authEffect = conversation.match(/client\.auth\.onAuthStateChange\(\(_event, session\) => \{([\s\S]*?)\n    \}\);/)?.[1] ?? "";
  assert.match(authEffect, /ownerFence\.current\.setOwner\(nextOwnerId\)/);
  for (const setter of ["setMessages([])", "setBody(\"\")", "setMessagePreview(null)",
    "setPending(false)", "setAnnouncement(\"\")"]) {
    assert.ok(authEffect.includes(setter), `${setter} is cleared after an owner change`);
  }
  assert.match(conversation, /authMatchesOwner \? <header className="friend-chat__header">/);
  assert.match(conversation, /authMatchesOwner && loadState === "ready"/);
  assert.match(conversation, /This conversation belongs to a different signed-in account\./);
  assert.match(conversation, /authMatchesOwner && <div className="friend-chat__bottom">/);
});

test("friend history, retries, sends, and pagination use the verified route owner's token", () => {
  assert.match(conversation, /runWithOwnerAccess\(client, userId,[\s\S]*?sendCreatorFriendMessage\(ownerClient, attempt\)/);
  assert.match(conversation, /runWithOwnerAccess\(client, userId,[\s\S]*?confirmCreatorFriendMessage\(ownerClient, attempt\)/);
  assert.match(conversation, /runWithOwnerAccess\(client, userId,[\s\S]*?listCreatorFriendMessagePage\(ownerClient, threadId/);
  assert.match(conversation, /ownerFence\.current\.begin\(expectedOwnerId\)/);
  assert.match(conversation, /ownerFence\.current\.isCurrent\(ownerRead, expectedOwnerId\)/);
});
