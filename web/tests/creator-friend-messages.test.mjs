import assert from "node:assert/strict";
import test from "node:test";
import { CreatorFriendMessageSession } from "../src/lib/creator-friend-message-session.ts";
import {
  getCreatorFriendThread, listCreatorFriendMessagePage,
  sendCreatorFriendMessage,
} from "../src/lib/supabase/creator-friend-messages.ts";

const profileId = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa";
const connectionId = "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb";
const threadId = "cccccccc-cccc-4ccc-8ccc-cccccccccccc";
const messageId = "dddddddd-dddd-4ddd-8ddd-dddddddddddd";
const secondMessageId = "eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee";
const sentAt = "2026-09-25T15:00:00Z";

function fakeClient(responses) {
  const calls = [];
  return {
    calls,
    rpc: async (...args) => {
      calls.push(args);
      return responses.shift() ?? { data: null, error: null };
    },
  };
}

test("thread loader validates the server-authorized friend identity", async () => {
  const thread = {
    thread_id: threadId, connection_id: connectionId, connection_version: 2,
    profile_id: profileId, handle: "bea", display_name: "Bea", avatar_path: null,
  };
  const client = fakeClient([{ data: [thread], error: null }]);
  assert.deepEqual(await getCreatorFriendThread(client, profileId), thread);
  assert.deepEqual(client.calls[0], ["get_creator_friend_thread", {
    p_profile_id: profileId,
  }]);
  await assert.rejects(getCreatorFriendThread(fakeClient([]), "bad"), /Invalid/);
  await assert.rejects(getCreatorFriendThread(fakeClient([{
    data: [{ ...thread, connection_version: 0 }], error: null,
  }]), profileId), /not confirmed/);
});

test("friend message history uses a validated keyset cursor and page bound", async () => {
  const rows = [
    { message_id: messageId, body: "Newest", sent_at: sentAt, sent_by_me: true },
    { message_id: secondMessageId, body: "Older", sent_at: "2026-09-25T14:00:00Z", sent_by_me: false },
  ];
  const client = fakeClient([{ data: rows, error: null }]);
  const page = await listCreatorFriendMessagePage(client, threadId, { limit: 1 });
  assert.deepEqual(page.messages, [rows[0]]);
  assert.deepEqual(page.nextCursor, { sentAt, messageId });
  assert.equal(client.calls[0][1].p_limit, 2);
  await assert.rejects(listCreatorFriendMessagePage(fakeClient([]), "bad"), /Invalid/);
  await assert.rejects(listCreatorFriendMessagePage(fakeClient([]), threadId, {
    before: { sentAt: "bad", messageId },
  }), /Invalid/);
  await assert.rejects(listCreatorFriendMessagePage(fakeClient([{
    data: [{ ...rows[0], body: "  " }], error: null,
  }]), threadId), /not confirmed/);
});

test("send validates body locally and confirms the exact message ID", async () => {
  const client = fakeClient([{ data: messageId, error: null }]);
  assert.equal(await sendCreatorFriendMessage(client, {
    threadId, messageId, body: "Hello Bea",
  }), messageId);
  assert.deepEqual(client.calls[0], ["send_creator_friend_message", {
    p_thread_id: threadId, p_message_id: messageId, p_body: "Hello Bea",
  }]);
  await assert.rejects(sendCreatorFriendMessage(fakeClient([]), {
    threadId, messageId, body: "  Hello  ",
  }), /Write a message/);
  await assert.rejects(sendCreatorFriendMessage(fakeClient([{
    data: secondMessageId, error: null,
  }]), { threadId, messageId, body: "Hello Bea" }), /not confirmed/);
});

test("lost friend message response can be confirmed or retried with the same ID", async () => {
  const saved = [];
  const calls = [];
  let reads = [];
  const session = new CreatorFriendMessageSession(
    async (attempt) => {
      calls.push({ ...attempt });
      if (calls.length === 1) throw new Error("connection reset");
      return attempt.messageId;
    },
    async () => reads,
    () => messageId,
    (attempt) => saved.push(attempt),
  );
  await assert.rejects(session.sendNew(profileId, threadId, " Hello friend "), /connection reset/);
  assert.equal(session.pendingAttempt.messageId, messageId);
  assert.equal(saved.at(-1).body, "Hello friend");
  reads = [{ message_id: messageId, body: "Hello friend", sent_at: sentAt, sent_by_me: true }];
  assert.equal(await session.retryPending(), messageId);
  assert.equal(calls.length, 1);
  assert.equal(session.pendingAttempt, null);
  assert.equal(saved.at(-1), null);

  reads = [];
  const retriedIds = [];
  const retry = new CreatorFriendMessageSession(
    async (attempt) => {
      retriedIds.push(attempt.messageId);
      if (retriedIds.length === 1) throw new Error("connection reset");
      return attempt.messageId;
    },
    async () => reads,
    () => secondMessageId,
  );
  await assert.rejects(retry.sendNew(profileId, threadId, "Next message"), /connection reset/);
  assert.equal(await retry.retryPending(), secondMessageId);
  assert.deepEqual(retriedIds, [secondMessageId, secondMessageId]);
});

test("definitive relationship failures clear pending retry while malformed drafts never send", async () => {
  const calls = [];
  const session = new CreatorFriendMessageSession(
    async (attempt) => {
      calls.push(attempt);
      throw { code: "42501", message: "friendship changed" };
    },
    async () => [],
    () => messageId,
  );
  await assert.rejects(session.sendNew(profileId, threadId, "Hello"));
  assert.equal(session.pendingAttempt, null);
  await assert.rejects(session.sendNew(profileId, threadId, "  "), /Write a message/);
  assert.equal(calls.length, 1);
});
