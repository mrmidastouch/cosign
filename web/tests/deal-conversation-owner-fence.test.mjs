import assert from "node:assert/strict";
import test from "node:test";
import { DealConversationOwnerFence } from "../src/lib/deal-conversation-owner-fence.ts";

const owner = "AAAAAAAA-AAAA-4AAA-8AAA-AAAAAAAAAAAA";
const other = "BBBBBBBB-BBBB-4BBB-8BBB-BBBBBBBBBBBB";

test("private conversation reads require the expected authenticated account", () => {
  const fence = new DealConversationOwnerFence();
  assert.equal(fence.begin(owner), null);
  fence.setOwner(owner.toLowerCase());
  const read = fence.begin(owner);
  assert.deepEqual(read, { ownerId: owner.toLowerCase(), generation: 1 });
  assert.equal(fence.isCurrent(read, owner), true);
  assert.equal(fence.begin(other), null);
});

test("sign-out and account switches invalidate in-flight private conversation work", () => {
  const fence = new DealConversationOwnerFence();
  fence.setOwner(owner);
  const beforeSwitch = fence.begin(owner);
  assert.ok(beforeSwitch);
  assert.equal(fence.setOwner(other), true);
  assert.equal(fence.isCurrent(beforeSwitch, owner), false);
  assert.equal(fence.begin(owner), null);
  assert.equal(fence.setOwner(null), true);
  assert.equal(fence.begin(other), null);
});

test("same-owner token refresh keeps current conversation requests valid", () => {
  const fence = new DealConversationOwnerFence();
  fence.setOwner(owner);
  const read = fence.begin(owner);
  assert.equal(fence.setOwner(owner.toLowerCase()), false);
  assert.equal(fence.isCurrent(read, owner), true);
});

test("an explicit conversation denial invalidates reads under the same signed-in owner", () => {
  const fence = new DealConversationOwnerFence();
  fence.setOwner(owner);
  const previous = fence.begin(owner);
  fence.invalidateReads();
  assert.equal(fence.currentOwnerId, owner.toLowerCase());
  assert.equal(fence.isCurrent(previous, owner), false);
});
