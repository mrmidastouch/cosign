import assert from "node:assert/strict";
import { test } from "node:test";
import { friendMessageRetryHref } from "../src/lib/friend-message-route.ts";

test("Friend conversation retry preserves only a valid exact-notice pair", () => {
  const profile = "11111111-1111-4111-8111-111111111111";
  const notificationId = "22222222-2222-4222-8222-222222222222";
  const messageId = "33333333-3333-4333-8333-333333333333";
  const path = `/app/creator/community/friends/${profile}/messages`;
  assert.equal(friendMessageRetryHref(profile, {notificationId, messageId}),
    `${path}?messageNotice=${notificationId}&message=${messageId}`);
  assert.equal(friendMessageRetryHref(profile, null), path);
  assert.equal(friendMessageRetryHref(profile, {notificationId, messageId: "invalid&next=/"}), path);
});
