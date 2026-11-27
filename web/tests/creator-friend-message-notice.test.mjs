import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import { getCreatorFriendMessageNotice } from "../src/lib/supabase/creator-friend-messages.ts";

const id = (suffix) => `0a000000-0000-4000-8000-${String(suffix).padStart(12, "0")}`;
const notice = {
  message_id: id(3),
  profile_id: id(2),
  body: "The exact message from the notification",
  sent_at: "2026-11-27T16:12:00Z",
  sender_display_name: "Local Creator Two",
};
const target = { notificationId: id(1), profileId: id(2), messageId: id(3) };
const clientFor = (result, calls = []) => ({
  rpc: async (name, args) => {
    calls.push({ name, args });
    return result;
  },
});

test("Friend notification lookup uses the exact owner-scoped notice, profile, and message IDs", async () => {
  const calls = [];
  const value = await getCreatorFriendMessageNotice(clientFor({ data: [notice], error: null }, calls), {
    notificationId: target.notificationId.toUpperCase(),
    profileId: target.profileId.toUpperCase(),
    messageId: target.messageId.toUpperCase(),
  });

  assert.deepEqual(value, notice);
  assert.deepEqual(calls, [{
    name: "get_my_creator_friend_message_notice",
    args: {
      p_notification_id: target.notificationId,
      p_profile_id: target.profileId,
      p_message_id: target.messageId,
    },
  }]);
});

test("a missing or revoked Friend notice exposes no linked message", async () => {
  assert.equal(await getCreatorFriendMessageNotice(clientFor({ data: [], error: null }), target), null);
});

test("invalid targets and substituted server rows fail closed", async () => {
  const calls = [];
  await assert.rejects(
    getCreatorFriendMessageNotice(clientFor({ data: [notice], error: null }, calls), {
      ...target, messageId: "not-a-uuid",
    }),
    /Invalid friend message notification/,
  );
  assert.deepEqual(calls, [], "invalid IDs never reach the backend");
  await assert.rejects(
    getCreatorFriendMessageNotice(clientFor({ data: [{ ...notice, message_id: id(4) }], error: null }), target),
    /not confirmed by the server/,
  );
  await assert.rejects(
    getCreatorFriendMessageNotice(clientFor({ data: [{ ...notice, profile_id: id(5) }], error: null }), target),
    /not confirmed by the server/,
  );
  await assert.rejects(
    getCreatorFriendMessageNotice(clientFor({ data: [{ ...notice, body: "  changed  " }], error: null }), target),
    /not confirmed by the server/,
  );
});

test("the website resolves notices with the signed-in owner and focuses the exact message", () => {
  const page = readFileSync(new URL(
    "../src/app/app/creator/community/friends/[profileId]/messages/page.tsx", import.meta.url,
  ), "utf8");
  const conversation = readFileSync(new URL(
    "../src/components/community/creator-friend-conversation.tsx", import.meta.url,
  ), "utf8");

  assert.match(page, /searchParams: Promise<\{ messageNotice\?: string \| string\[\]; message\?: string \| string\[\] \}>/);
  assert.match(page, /messageNotice=\{messageNotice\}/);
  assert.match(conversation, /runWithOwnerAccess\(client, userId, \(ownerClient\) => getCreatorFriendMessageNotice/);
  assert.match(conversation, /profileId: friend\.profileId,[\s\S]*?messageId: messageNotice\.messageId/);
  assert.match(conversation, /This message is no longer available for this conversation\./);
  assert.match(conversation, /friend-chat__message--notification-target/);
  assert.match(conversation, /target\.scrollIntoView\([\s\S]*?target\.focus\(\{ preventScroll: true \}\)/);
  assert.match(conversation, /const currentNotice = initializedNoticeKeyRef\.current === noticeKey;/);
  assert.match(conversation, /const visibleLinkedNoticeMessage = currentNotice \? linkedNoticeMessage : null;/);
  assert.match(conversation, /visibleLinkedNoticeMessage && !linkedNoticeIsInHistory/);
});
