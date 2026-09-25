import test from "node:test";
import assert from "node:assert/strict";
import { nextFriendBucket } from "../src/lib/community-tab-navigation.ts";
import { mergeFriendMessageHistory } from "../src/lib/creator-friend-message-history.ts";

test("friend tabs wrap in both arrow-key directions", () => {
  assert.equal(nextFriendBucket("incoming", "ArrowLeft"), "friends");
  assert.equal(nextFriendBucket("friends", "ArrowRight"), "incoming");
  assert.equal(nextFriendBucket("sent", "ArrowRight"), "friends");
});

test("Home and End select the first and last friend tabs", () => {
  assert.equal(nextFriendBucket("sent", "Home"), "incoming");
  assert.equal(nextFriendBucket("sent", "End"), "friends");
});

test("unrelated keys do not change the selected tab", () => {
  assert.equal(nextFriendBucket("sent", "Enter"), null);
  assert.equal(nextFriendBucket("sent", "Tab"), null);
});

test("refreshing recent messages preserves older pages without duplicating overlaps", () => {
  const recent = [
    { message_id: "new", body: "latest", sent_by_me: false },
    { message_id: "shared", body: "updated", sent_by_me: true },
  ];
  const existing = [
    { message_id: "shared", body: "stale", sent_by_me: true },
    { message_id: "old", body: "older page", sent_by_me: false },
  ];
  assert.deepEqual(mergeFriendMessageHistory(recent, existing), [
    recent[0], recent[1], existing[1],
  ]);
});
