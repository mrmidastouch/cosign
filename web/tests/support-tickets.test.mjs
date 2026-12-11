import assert from "node:assert/strict";
import test from "node:test";
import {
  SupportTicketError,
  createSupportTicket,
  getMySupportTicket,
  getSupportTicketOwnerReview,
  listMySupportTickets,
  listSupportTickets,
  listSupportTicketMessages,
  replyToSupportTicket,
  transitionSupportTicket,
  transitionSupportTicketOwnerReview,
} from "../src/lib/supabase/support-tickets.ts";

const ticketId = "71000000-0000-0000-0000-000000000001";
const messageId = "72000000-0000-0000-0000-000000000001";
const requestId = "73000000-0000-0000-0000-000000000001";
const time = "2026-09-25T12:00:00.000Z";
const ticket = (overrides = {}) => ({
  ticket_id: ticketId,
  category: "technical",
  subject: "App settings do not save",
  status: "open",
  version: 1,
  created_at: time,
  updated_at: time,
  ...overrides,
});
const message = (overrides = {}) => ({
  message_id: messageId,
  author_role: "requester",
  body: "The settings page returns an error after I save.",
  created_at: time,
  ...overrides,
});

function fakeClient(response) {
  const calls = [];
  return {
    calls,
    rpc: async (name, args) => {
      calls.push({ name, args });
      return response;
    },
  };
}

test("support review reads an exact case and only omits controls for a missing RPC", async () => {
  const row = { ticket_id: ticketId, owner_review_state: "requested", version: 2, updated_at: time };
  const client = fakeClient({ data: [row], error: null });
  assert.deepEqual(await getSupportTicketOwnerReview(client, ticketId), row);
  assert.deepEqual(client.calls, [{
    name: "list_support_ticket_owner_review_states", args: { p_ticket_ids: [ticketId] },
  }]);
  assert.equal(await getSupportTicketOwnerReview(fakeClient({ error: { code: "PGRST202" } }), ticketId), null);
  await assert.rejects(getSupportTicketOwnerReview(fakeClient({ error: { code: "42501" } }), ticketId),
    { operation: "unavailable" });
  await assert.rejects(getSupportTicketOwnerReview(fakeClient({ data: [{ ...row, ticket_id: messageId }] }), ticketId),
    { operation: "retryable" });
});

test("support review completion uses the exact request and confirms a single version change", async () => {
  const row = { status: "open", owner_review_state: "reviewed", version: 3, updated_at: time };
  const client = fakeClient({ data: [row], error: null });
  const attempt = { ticketId, expectedVersion: 2, requestId, nextState: "reviewed" };
  assert.deepEqual(await transitionSupportTicketOwnerReview(client, attempt), row);
  assert.deepEqual(client.calls, [{
    name: "transition_support_ticket_owner_review", args: {
      p_ticket_id: ticketId, p_expected_version: 2, p_next_state: "reviewed", p_request_id: requestId,
    },
  }]);
  await assert.rejects(transitionSupportTicketOwnerReview(fakeClient({ data: [{ ...row, version: 2 }] }), attempt),
    { operation: "retryable" });
  await assert.rejects(transitionSupportTicketOwnerReview(fakeClient({ error: { code: "40001" } }), attempt),
    { operation: "conflict" });
});

test("support ticket creation trims content, validates the result, and carries an exact retry key", async () => {
  const client = fakeClient({ data: [{
    ticket_id: ticketId, status: "open", version: 1, created_at: time,
  }], error: null });
  const result = await createSupportTicket(client, {
    requestId, category: "technical", subject: " App settings do not save ",
    message: " The settings page returns an error after I save. ",
    clientVersion: " web preview ",
  });
  assert.deepEqual(result, { ticketId, status: "open", version: 1, createdAt: time });
  assert.deepEqual(client.calls, [{
    name: "create_support_ticket",
    args: {
      p_request_id: requestId,
      p_category: "technical",
      p_subject: "App settings do not save",
      p_message: "The settings page returns an error after I save.",
      p_client_version: "web preview",
    },
  }]);
});

test("ticket submission rejects invalid input locally and keeps backend errors private", async () => {
  const client = fakeClient({ data: null, error: { code: "42501", message: "private database details" } });
  await assert.rejects(createSupportTicket(client, {
    requestId: "bad", category: "technical", subject: "A valid title",
    message: "A long enough report", clientVersion: "web preview",
  }), (error) => error instanceof SupportTicketError && error.operation === "invalid");
  await assert.rejects(createSupportTicket(client, {
    requestId, category: "technical", subject: "A valid title",
    message: "A long enough report",
  }), (error) => error instanceof SupportTicketError && error.operation === "invalid");
  assert.equal(client.calls.length, 0);
  await assert.rejects(createSupportTicket(client, {
    requestId, category: "technical", subject: "A valid title", message: "A long enough report",
    clientVersion: "web preview",
  }), (error) => error instanceof SupportTicketError
    && error.operation === "unavailable" && !error.message.includes("private database details"));
});

test("requester ticket history caps pages, strips unknown fields, and validates cursors", async () => {
  const rows = Array.from({ length: 26 }, (_, index) => ticket({
    ticket_id: "71000000-0000-0000-0000-" + String(index + 1).padStart(12, "0"),
    requester_user_id: "must-not-be-returned",
  }));
  const client = fakeClient({ data: rows, error: null });
  const page = await listMySupportTickets(client);
  assert.equal(page.items.length, 25);
  assert.equal(page.hasMore, true);
  assert.deepEqual(page.nextCursor, {
    updated_at: time, ticket_id: "71000000-0000-0000-0000-000000000025",
  });
  assert.equal("requester_user_id" in page.items[0], false);
  assert.deepEqual(client.calls[0], {
    name: "list_my_support_tickets",
    args: { p_before_at: null, p_before_id: null, p_limit: 26 },
  });
  await assert.rejects(listMySupportTickets(client, { ticket_id: "bad", updated_at: time }),
    (error) => error instanceof SupportTicketError && error.operation === "invalid");
});

test("an exact requester case lookup verifies the requested ID and handles unavailable rows", async () => {
  const client = fakeClient({ data: [ticket({ requester_user_id: requestId })], error: null });
  assert.deepEqual(await getMySupportTicket(client, ticketId), ticket());
  assert.deepEqual(client.calls, [{ name: "get_my_support_ticket", args: { p_ticket_id: ticketId } }]);
  assert.equal(await getMySupportTicket(fakeClient({ data: [], error: null }), ticketId), null);
  await assert.rejects(getMySupportTicket(fakeClient({ data: [ticket({ ticket_id: messageId })], error: null }), ticketId),
    (error) => error instanceof SupportTicketError && error.operation === "unavailable");
  await assert.rejects(getMySupportTicket(client, "invalid"),
    (error) => error instanceof SupportTicketError && error.operation === "invalid");
  assert.equal(client.calls.length, 1);
});

test("staff ticket queue validates status, limits rows, and exposes only approved fields", async () => {
  const client = fakeClient({ data: [{
    ...ticket(), requester_handle: "creator_one", client_version: "web preview",
    auth_user_id: "must-not-return",
  }], error: null });
  const page = await listSupportTickets(client, "open");
  assert.equal(page.items[0].requester_handle, "creator_one");
  assert.equal(page.items[0].client_version, "web preview");
  assert.equal("auth_user_id" in page.items[0], false);
  assert.deepEqual(client.calls[0], {
    name: "list_support_tickets",
    args: { p_status: "open", p_before_at: null, p_before_id: null, p_limit: 26 },
  });
  await assert.rejects(listSupportTickets(client, "invalid"),
    (error) => error instanceof SupportTicketError && error.operation === "invalid");
  client.rpc = async () => ({ data: [{ ...ticket(), requester_handle: null }], error: null });
  await assert.rejects(listSupportTickets(client, "open"),
    (error) => error instanceof SupportTicketError && error.operation === "unavailable");
});

test("ticket messages validate exact rows and paginate without duplicate identifiers", async () => {
  const client = fakeClient({ data: Array.from({ length: 26 }, (_, index) => message({
    message_id: "72000000-0000-0000-0000-" + String(index + 1).padStart(12, "0"),
    author_user_id: "must-not-return",
  })).reverse(), error: null });
  const page = await listSupportTicketMessages(client, ticketId);
  assert.equal(page.items.length, 25);
  assert.equal(page.hasMore, true);
  assert.equal(page.items[0].message_id, "72000000-0000-0000-0000-000000000002");
  assert.equal(page.items.at(-1)?.message_id, "72000000-0000-0000-0000-000000000026");
  assert.deepEqual(page.nextCursor, {
    created_at: time, message_id: "72000000-0000-0000-0000-000000000002",
  });
  assert.equal(page.items[0].body, message().body);
  assert.equal("author_user_id" in page.items[0], false);
  assert.deepEqual(client.calls[0], {
    name: "list_support_ticket_messages",
    args: { p_ticket_id: ticketId, p_before_at: null, p_before_id: null, p_limit: 26 },
  });
  client.rpc = async () => ({ data: [message(), message()], error: null });
  await assert.rejects(listSupportTicketMessages(client, ticketId), /unavailable/i);
});

test("requester/staff replies carry version and retry identity, stale conflicts stay typed", async () => {
  const client = fakeClient({ data: [{ status: "awaiting_user", version: 2, updated_at: time }], error: null });
  const result = await replyToSupportTicket(client, {
    ticketId, expectedVersion: 1, message: "We are looking into this report.", requestId,
  });
  assert.deepEqual(result, { status: "awaiting_user", version: 2, updated_at: time });
  assert.deepEqual(client.calls[0], {
    name: "reply_to_support_ticket",
    args: {
      p_ticket_id: ticketId,
      p_expected_version: 1,
      p_message: "We are looking into this report.",
      p_request_id: requestId,
    },
  });
  client.rpc = async () => ({ data: null, error: { code: "40001" } });
  await assert.rejects(replyToSupportTicket(client, {
    ticketId, expectedVersion: 1, message: "Another reply", requestId,
  }), (error) => error instanceof SupportTicketError && error.operation === "conflict");
});

test("staff transitions only allow the audited statuses", async () => {
  const client = fakeClient({ data: [{ status: "resolved", version: 2, updated_at: time }], error: null });
  const result = await transitionSupportTicket(client, {
    ticketId, expectedVersion: 1, nextStatus: "resolved", requestId,
  });
  assert.deepEqual(result, { status: "resolved", version: 2, updated_at: time });
  assert.deepEqual(client.calls[0], {
    name: "transition_support_ticket",
    args: {
      p_ticket_id: ticketId, p_expected_version: 1,
      p_next_status: "resolved", p_request_id: requestId,
    },
  });
  await assert.rejects(transitionSupportTicket(client, {
    ticketId, expectedVersion: 1, nextStatus: "open", requestId,
  }), (error) => error instanceof SupportTicketError && error.operation === "invalid");
});
