import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import { withBoardReadTimeout } from "../src/lib/creator-board-read-timeout.ts";
import {
  DEAL_MESSAGE_MAX_LENGTH, DealMessageSendSession, limitDealMessageInput,
} from "../src/lib/deal-message-send-session.ts";
import {
  listDealMessagePage, loadDealMessageNotice, loadDealMessageReceipt,
  loadDealStage, parseDealMessageNotice, sendDealMessage,
} from "../src/lib/supabase/deal-messages.ts";

const dealId = "11111111-1111-4111-8111-111111111111";
const messageId = "22222222-2222-4222-8222-222222222222";
const olderId = "33333333-3333-4333-8333-333333333333";
const sentAt = "2026-09-25T12:00:00Z";
const message = {
  message_id: messageId, body: "Hello Brand", sent_at: sentAt,
  sender_role: "creator", sent_by_me: true,
};

test("stalled deal sends and receipts release the same attempt for retry", async () => {
  let finishFirst;
  const attempts = [];
  const session = new DealMessageSendSession((attempt) => {
    attempts.push(attempt.messageId);
    return withBoardReadTimeout(attempts.length === 1
      ? new Promise((resolve) => { finishFirst = resolve; })
      : Promise.resolve(attempt.messageId), 10);
  }, () => withBoardReadTimeout(new Promise(() => {}), 10), () => messageId);
  await assert.rejects(session.sendNew(dealId, "Hello Brand"), /timeout/);
  await assert.rejects(session.confirmPendingByRead(), /timeout/);
  assert.equal(await session.retryPending(), messageId);
  assert.deepEqual(attempts, [messageId, messageId]);
  finishFirst(messageId);
  await new Promise((resolve) => setTimeout(resolve, 0));
  assert.equal(session.pendingAttempt, null);
});

test("a message notice requires two exact IDs and resolves through the current route scope", async () => {
  const noticeId = "a4444444-4444-4444-8444-444444444444";
  const campaignId = "55555555-5555-4555-8555-555555555555";
  assert.equal(parseDealMessageNotice({}), null);
  const target = parseDealMessageNotice({ messageNotice: noticeId.toUpperCase(), message: messageId });
  assert.deepEqual(target, { notificationId: noticeId, messageId });
  for (const query of [{ message: messageId }, { messageNotice: noticeId, message: [messageId] },
    { messageNotice: noticeId, message: "invalid" }]) {
    assert.throws(() => parseDealMessageNotice(query), /Invalid/);
  }
  const { message_id, body, sent_at } = message;
  const record = { message_id, body, sent_at };
  const args = [];
  const client = { rpc: async (name, input) => {
    assert.equal(name, "get_my_deal_message_notice");
    args.push(input);
    return { data: [{ ...record, campaign_title: "Scoped sample" }], error: null };
  } };
  const input = { ...target, dealId, campaignId };
  assert.deepEqual(await loadDealMessageNotice(client, { ...input, role: "creator" }), record);
  assert.deepEqual(await loadDealMessageNotice(client, { ...input, role: "brand", workspaceId: olderId }), record);
  assert.deepEqual(args.map((row) => [row.p_role, row.p_workspace_id]), [["creator", null], ["brand", olderId]]);
  for (const row of args) {
    assert.deepEqual([row.p_notification_id, row.p_deal_id, row.p_campaign_id, row.p_message_id],
      [noticeId, dealId, campaignId, messageId]);
  }
});

test("an unavailable notice stays empty and older backends keep ordinary chat available", async () => {
  const input = { notificationId: olderId, messageId, dealId, campaignId: olderId, role: "creator" };
  const backend = (response) => ({ rpc: async () => response });
  assert.equal(await loadDealMessageNotice(backend({ data: [], error: null }), input), null);
  assert.equal(await loadDealMessageNotice(backend({ error: { code: "PGRST202" } }), input), "unsupported");
  await assert.rejects(loadDealMessageNotice(backend({ error: { code: "42501" } }), input), { code: "42501" });
  await assert.rejects(loadDealMessageNotice(backend({ data: [{ ...message, message_id: olderId }] }), input),
    /could not be confirmed/);
});

test("composer enforces the 4,000-character limit without counting emoji twice", () => {
  assert.equal(DEAL_MESSAGE_MAX_LENGTH, 4000);
  const limited = limitDealMessageInput(`${"🙂".repeat(4001)}tail`);
  assert.equal(Array.from(limited).length, 4000);
  assert.equal(limited, "🙂".repeat(4000));
  assert.equal(limitDealMessageInput("Short 🙂 note"), "Short 🙂 note");
});

test("deal conversation keeps the draft visible, sendable, and refreshes after reconnect", () => {
  const source = readFileSync(new URL(
    "../src/components/deals/deal-conversation.tsx", import.meta.url,
  ), "utf8");
  assert.match(source, /<textarea id="deal-chat-body" value=\{body\}/,
    "the composer is controlled by the rendered draft state");
  assert.match(source, /setBody\(value\);[\s\S]*?sessionStorage\.setItem\(draftKey, value\)/,
    "typing updates React state and keeps the draft available across reloads");
  assert.match(source, /<form aria-busy=\{busy\}[\s\S]*?void send\(pending\)/,
    "form submit remains available while the transcript is loading or recovering");
  assert.match(source, /await session\.sendNew\(dealId, body\)/,
    "the current typed draft is submitted to the idempotent send session");
  assert.match(source, /runWithOwnerAccess\(client, userId,[\s\S]*?sendDealMessage\(ownerClient, attempt\)/,
    "send attempts use the account token that opened the conversation");
  assert.ok(source.includes("client, expectedOwnerId, (ownerClient) => Promise.all([\n        listDealMessagePage(ownerClient, dealId),"),
    "conversation history is read with the route owner's token");
  assert.ok(source.includes("runWithOwnerAccess(client, expectedOwnerId,\n        (ownerClient) => listDealMessagePage(ownerClient, dealId, { before: cursor }))"),
    "older message pages cannot switch owners mid-request");
  assert.match(source, /setMessagePreview\([\s\S]*?status: "sending"[\s\S]*?await session\.sendNew/,
    "a local message appears before the send request resolves");
  assert.match(source, /status: "checking"[\s\S]*?session\.confirmPendingByRead\(\)/,
    "an uncertain send shows a checking state and performs read-only reconciliation");
  assert.match(source, /messagePreview\.status === "checking" \? "Checking delivery…"/,
    "the conversation makes delivery confirmation visible while it checks");
  assert.match(source, /await refresh\(true\)/,
    "the conversation refreshes after sending");
  assert.match(source, /subscribeToDealMessageChanges\([\s\S]*?scheduleRefresh, scheduleRefresh, scheduleRefresh/,
    "incoming messages, reconnects, and dropped channels trigger a refresh");
  assert.match(source, /startVisibleOnlineRefreshPoll\(scheduleRefresh\)/,
    "a visible, online fallback refresh remains active if Realtime is unavailable");
});

test("Creator and Brand deal routes both mount the shared live conversation", () => {
  const creatorRoute = readFileSync(new URL(
    "../src/app/deals/[id]/messages/page.tsx", import.meta.url,
  ), "utf8");
  const brandRoute = readFileSync(new URL(
    "../src/app/brand/inbox/[id]/page.tsx", import.meta.url,
  ), "utf8");
  assert.match(creatorRoute, /import \{ DealConversation \} from "@\/components\/deals\/deal-conversation"/);
  assert.match(creatorRoute, /<DealConversation[\s\S]*?dealId=\{id\.toLowerCase\(\)\}/);
  assert.match(brandRoute, /import \{ DealConversation \} from "@\/components\/deals\/deal-conversation"/);
  assert.match(brandRoute, /<DealConversation[\s\S]*?expectedWorkspaceId=\{selected\.id\}/);
});

test("deal reader uses bounded cursor and validates the server response", async () => {
  const calls = [];
  const client = { rpc: async (name, args) => {
    calls.push({ name, args });
    const older = { ...message, message_id: olderId, sent_at: "2026-09-24T12:00:00Z" };
    return { data: args.p_before_id ? [older] : [message, older], error: null };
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
  const duplicate = { rpc: async () => ({ data: [message, message], error: null }) };
  await assert.rejects(listDealMessagePage(duplicate, dealId), /not confirmed/);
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

test("the exact sender receipt checks both IDs and validates the returned body", async () => {
  const raw = { message_id: messageId, body: "Hello Brand" };
  const client = { rpc: async (name, args) => {
    assert.equal(name, "get_my_deal_private_send_receipt");
    assert.deepEqual(args, { p_deal_id: dealId, p_message_id: messageId });
    return { data: [raw], error: null };
  } };
  assert.deepEqual(await loadDealMessageReceipt(client, dealId, messageId),
    { ...raw, sent_by_me: true });
  assert.equal(await loadDealMessageReceipt({
    rpc: async () => ({ data: [], error: null }),
  }, dealId, messageId), null);
  for (const invalid of [[{ ...raw, message_id: olderId }], [raw, raw], [{ ...raw, body: "" }]]) {
    await assert.rejects(loadDealMessageReceipt({
      rpc: async () => ({ data: invalid, error: null }),
    }, dealId, messageId), /could not be confirmed/);
  }
});

test("only a missing receipt RPC falls back to existing conversation history", async () => {
  const calls = [];
  const legacy = { rpc: async (name) => {
    calls.push(name);
    return calls.length === 1 ? { error: { code: "PGRST202" } } : { data: [message] };
  } };
  assert.deepEqual(await loadDealMessageReceipt(legacy, dealId, messageId), message);
  assert.deepEqual(calls, ["get_my_deal_private_send_receipt", "list_deal_private_messages"]);
  const denied = { rpc: async (name) => {
    assert.equal(name, "get_my_deal_private_send_receipt");
    return { error: { code: "42501" } };
  } };
  await assert.rejects(loadDealMessageReceipt(denied, dealId, messageId), { code: "42501" });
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
  }, async () => null, () => messageId);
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
  }, async (requestedDeal, requestedMessage) => {
    assert.deepEqual([requestedDeal, requestedMessage], [dealId, messageId]);
    return message;
  }, () => messageId);
  await assert.rejects(session.sendNew(dealId, "Hello Brand"), /response lost/);
  assert.equal(await session.retryPending(), messageId);
  assert.equal(sends, 1);
  assert.equal(session.pendingAttempt, null);
});

test("receipt denial and conflicting bodies never send a replacement", async () => {
  let sends = 0;
  let denied = true;
  const session = new DealMessageSendSession(async () => {
    sends++;
    throw new Error("response lost");
  }, async () => {
    if (denied) throw { code: "42501" };
    return { ...message, body: "Different contents" };
  }, () => messageId);
  await assert.rejects(session.sendNew(dealId, message.body), /response lost/);
  await assert.rejects(session.retryPending(), { code: "42501" });
  assert.equal(session.pendingAttempt.messageId, messageId);
  denied = false;
  await assert.rejects(session.retryPending(), { code: "23505" });
  assert.equal(session.pendingAttempt, null);
  assert.equal(sends, 1);
});

test("uncertain send can be confirmed by a read without an automatic retry", async () => {
  let sends = 0;
  let reads = 0;
  const pendingChanges = [];
  const session = new DealMessageSendSession(async () => {
    sends++;
    throw new Error("response lost");
  }, async () => {
    reads++;
    return message;
  }, () => messageId, (attempt) => pendingChanges.push(attempt));

  await assert.rejects(session.sendNew(dealId, "Hello Brand"), /response lost/);
  assert.equal(await session.confirmPendingByRead(), messageId);
  assert.equal(sends, 1, "confirmation must never dispatch a retry");
  assert.equal(reads, 1);
  assert.equal(session.pendingAttempt, null);
  assert.deepEqual(pendingChanges.at(-1), null);
});

test("read-only confirmation keeps the exact attempt when the message is absent or history fails", async () => {
  let sends = 0;
  let failRead = false;
  const session = new DealMessageSendSession(async () => {
    sends++;
    throw new Error("response lost");
  }, async () => {
    if (failRead) throw new Error("history unavailable");
    return null;
  }, () => messageId);
  await assert.rejects(session.sendNew(dealId, "Hello Brand"), /response lost/);
  const pinned = session.pendingAttempt;

  assert.equal(await session.confirmPendingByRead(), null);
  assert.deepEqual(session.pendingAttempt, pinned);
  failRead = true;
  await assert.rejects(session.confirmPendingByRead(), /history unavailable/);
  assert.deepEqual(session.pendingAttempt, pinned);
  assert.equal(sends, 1, "read failures must leave retry to an explicit user action");
});

test("retry does not send a saved attempt under a newly signed-in account", async () => {
  let activeOwner = "creator-owner";
  let sends = 0;
  let releaseRead;
  const session = new DealMessageSendSession(async (attempt) => {
    if (activeOwner !== "creator-owner") throw new Error("session_owner_mismatch");
    sends++;
    if (sends === 1) throw new Error("response lost");
    return attempt.messageId;
  }, async () => new Promise((resolve) => { releaseRead = resolve; }), () => messageId);

  await assert.rejects(session.sendNew(dealId, "Pinned message"), /response lost/);
  const pending = session.pendingAttempt;
  const retry = session.retryPending();
  await new Promise((resolve) => setImmediate(resolve));
  activeOwner = "other-owner";
  releaseRead(null);

  await assert.rejects(retry, /session_owner_mismatch/);
  assert.equal(sends, 1, "the recovery read must not dispatch under the new owner");
  assert.deepEqual(session.pendingAttempt, pending,
    "the original message ID and body remain pinned for the original owner");
});

test("definitive denial releases attempt and retry falls back to the idempotent send", async () => {
  const denied = new DealMessageSendSession(async () => {
    throw { code: "55000" };
  }, async () => null, () => messageId);
  await assert.rejects(denied.sendNew(dealId, "Hello"), (error) =>
    error.code === "55000");
  assert.equal(denied.pendingAttempt, null);

  const sentAttempts = [];
  let sendCount = 0;
  const uncertain = new DealMessageSendSession(async (attempt) => {
    sentAttempts.push({ ...attempt });
    sendCount++;
    if (sendCount === 1) throw new Error("response lost");
    return attempt.messageId;
  }, async () => { throw new Error("read unavailable"); }, () => messageId);
  await assert.rejects(uncertain.sendNew(dealId, "Hello"), /response lost/);
  assert.equal(await uncertain.retryPending(), messageId);
  assert.deepEqual(sentAttempts, [
    { dealId, messageId, body: "Hello" },
    { dealId, messageId, body: "Hello" },
  ]);
  assert.equal(uncertain.pendingAttempt, null);
});

test("an uncertain attempt can be restored under the same user and deal", async () => {
  let saved = null;
  const first = new DealMessageSendSession(async () => {
    throw new Error("response lost");
  }, async () => null, () => messageId, (attempt) => { saved = attempt; });
  await assert.rejects(first.sendNew(dealId, "Hello Brand"), /response lost/);
  assert.deepEqual(saved, { dealId, messageId, body: "Hello Brand" });
  const second = new DealMessageSendSession(async (attempt) => attempt.messageId,
    async () => null, () => olderId, (attempt) => { saved = attempt; });
  second.restorePending(saved);
  second.restorePending(saved);
  assert.equal(await second.retryPending(), messageId);
  assert.equal(saved, null);
  assert.equal(second.pendingAttempt, null);
  assert.throws(() => second.restorePending({
    dealId, messageId, body: "  ",
  }), /Invalid saved/);
});
