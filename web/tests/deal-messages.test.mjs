import assert from "node:assert/strict";
import test from "node:test";
import { DealMessageSendSession } from "../src/lib/deal-message-send-session.ts";
import {
  listDealMessagePage, loadDealStage, sendDealMessage,
} from "../src/lib/supabase/deal-messages.ts";

const dealId = "11111111-1111-4111-8111-111111111111";
const messageId = "22222222-2222-4222-8222-222222222222";
const olderId = "33333333-3333-4333-8333-333333333333";
const sentAt = "2026-09-25T12:00:00Z";
const message = {
  message_id: messageId, body: "Hello Brand", sent_at: sentAt,
  sender_role: "creator", sent_by_me: true,
};

test("deal reader uses bounded cursor and validates the server response", async () => {
  const calls = [];
  const client = { rpc: async (name, args) => {
    calls.push({ name, args });
    return { data: [message, { ...message, message_id: olderId }], error: null };
  } };
  const page = await listDealMessagePage(client, dealId, { limit: 1 });
  assert.deepEqual(page.messages, [message]);
  assert.deepEqual(page.nextCursor, { sentAt, messageId });
  assert.deepEqual(calls[0], { name: "list_deal_private_messages", args: {
    p_deal_id: dealId, p_before_at: null, p_before_id: null, p_limit: 2,
  } });
  await listDealMessagePage(client, dealId, { before: page.nextCursor });
  assert.deepEqual(calls[1].args, {
    p_deal_id: dealId, p_before_at: sentAt, p_before_id: messageId, p_limit: 21,
  });
  await assert.rejects(listDealMessagePage(client, dealId, { limit: 50 }), /Invalid/);
  await assert.rejects(listDealMessagePage(client, "bad-id"), /Invalid/);
  assert.equal(calls.length, 2);
  const invalid = { rpc: async () => ({
    data: [{ ...message, sender_role: "staff" }], error: null,
  }) };
  await assert.rejects(listDealMessagePage(invalid, dealId), /not confirmed/);
});

test("deal sender pins client message ID and checks returned ID", async () => {
  const calls = [];
  const client = { rpc: async (name, args) => {
    calls.push({ name, args });
    return { data: messageId, error: null };
  } };
  assert.equal(await sendDealMessage(client, {
    dealId, messageId, body: "Hello Brand",
  }), messageId);
  assert.deepEqual(calls, [{
    name: "send_deal_private_message",
    args: { p_deal_id: dealId, p_message_id: messageId, p_body: "Hello Brand" },
  }]);
  await assert.rejects(sendDealMessage(client, {
    dealId, messageId, body: " Hello Brand ",
  }), /Invalid/);
  assert.equal(calls.length, 1);
  await assert.rejects(sendDealMessage({ rpc: async () => ({
    data: olderId, error: null,
  }) }, { dealId, messageId, body: "Hello Brand" }), /not confirmed/);
});

test("stage reader uses the deal RLS view and rejects missing rows", async () => {
  const calls = [];
  const client = { from: (table) => {
    calls.push(table);
    return {
      select: (fields) => {
        calls.push(fields);
        return { eq: (column, value) => {
          calls.push([column, value]);
          return { single: async () => ({
            data: { stage: "read_only_archive", brand_workspace_id: olderId }, error: null,
          }) };
        } };
      },
    };
  } };
  assert.equal(await loadDealStage(client, dealId), "read_only_archive");
  assert.deepEqual(calls, ["deals", "stage,brand_workspace_id", ["id", dealId]]);
  await assert.rejects(loadDealStage(client, dealId, messageId), /not confirmed/);
  await assert.rejects(loadDealStage({ from: () => ({
    select: () => ({ eq: () => ({ single: async () => ({
      data: null, error: null,
    }) }) }),
  }) }, dealId), /not confirmed/);
});

test("unknown send result pins exact ID and body through retry", async () => {
  const sent = [];
  let first = true;
  const session = new DealMessageSendSession(async (attempt) => {
    sent.push({ ...attempt });
    if (first) { first = false; throw new Error("response lost"); }
    return messageId;
  }, async () => [], () => messageId);
  await assert.rejects(session.sendNew(dealId, "  Hello Brand  "), /response lost/);
  assert.deepEqual(session.pendingAttempt, {
    dealId, messageId, body: "Hello Brand",
  });
  await assert.rejects(session.sendNew(dealId, "Another"), /Resolve the previous/);
  assert.equal(await session.retryPending(), messageId);
  assert.equal(session.pendingAttempt, null);
  assert.deepEqual(sent, [
    { dealId, messageId, body: "Hello Brand" },
    { dealId, messageId, body: "Hello Brand" },
  ]);
});

test("retry can confirm a saved message by read, without sending again", async () => {
  let sends = 0;
  const session = new DealMessageSendSession(async () => {
    sends++;
    throw new Error("response lost");
  }, async () => [message], () => messageId);
  await assert.rejects(session.sendNew(dealId, "Hello Brand"), /response lost/);
  assert.equal(await session.retryPending(), messageId);
  assert.equal(sends, 1);
  assert.equal(session.pendingAttempt, null);
});

test("definitive denial releases attempt; failed reconciliation retains it", async () => {
  const denied = new DealMessageSendSession(async () => {
    throw { code: "55000" };
  }, async () => [], () => messageId);
  await assert.rejects(denied.sendNew(dealId, "Hello"), (error) =>
    error.code === "55000");
  assert.equal(denied.pendingAttempt, null);

  const uncertain = new DealMessageSendSession(async () => {
    throw new Error("response lost");
  }, async () => { throw new Error("read unavailable"); }, () => messageId);
  await assert.rejects(uncertain.sendNew(dealId, "Hello"), /response lost/);
  await assert.rejects(uncertain.retryPending(), /read unavailable/);
  assert.equal(uncertain.pendingAttempt.messageId, messageId);
});

test("an uncertain attempt can be restored under the same user and deal", async () => {
  let saved = null;
  const first = new DealMessageSendSession(async () => {
    throw new Error("response lost");
  }, async () => [], () => messageId, (attempt) => { saved = attempt; });
  await assert.rejects(first.sendNew(dealId, "Hello Brand"), /response lost/);
  assert.deepEqual(saved, { dealId, messageId, body: "Hello Brand" });
  const second = new DealMessageSendSession(async (attempt) => attempt.messageId,
    async () => [], () => olderId, (attempt) => { saved = attempt; });
  second.restorePending(saved);
  second.restorePending(saved);
  assert.equal(await second.retryPending(), messageId);
  assert.equal(saved, null);
  assert.equal(second.pendingAttempt, null);
  assert.throws(() => second.restorePending({
    dealId, messageId, body: "  ",
  }), /Invalid saved/);
});
