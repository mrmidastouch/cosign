import assert from "node:assert/strict";
import test from "node:test";
import {
  clearPendingSupportTicketAssignment,
  readPendingSupportTicketAssignment,
  savePendingSupportTicketAssignment,
} from "../src/lib/support-ticket-assignment-attempt.ts";

function createStorage(values = new Map()) {
  return {
    values,
    getItem(key) { return values.get(key) ?? null; },
    setItem(key, value) { values.set(key, value); },
    removeItem(key) { values.delete(key); },
  };
}

const manager = "10000000-0000-4000-8000-000000000001";
const otherManager = "10000000-0000-4000-8000-000000000002";
const ticket = "20000000-0000-4000-8000-000000000001";
const assignee = "30000000-0000-4000-8000-000000000001";
const requestId = "40000000-0000-4000-8000-000000000001";

test("support assignment retry survives a reload with the exact target and request ID", () => {
  const storage = createStorage();
  const attempt = { ticketId: ticket, assigneeUserId: assignee, requestId };
  savePendingSupportTicketAssignment(storage, manager, attempt);

  // A new Storage wrapper represents the same tab after a page reload.
  const afterReload = createStorage(storage.values);
  assert.deepEqual(
    readPendingSupportTicketAssignment(afterReload, manager, ticket),
    attempt,
  );
});

test("assignment retries are scoped to the manager and case", () => {
  const storage = createStorage();
  savePendingSupportTicketAssignment(storage, manager, {
    ticketId: ticket, assigneeUserId: assignee, requestId,
  });

  assert.equal(readPendingSupportTicketAssignment(storage, otherManager, ticket), null);
  assert.equal(readPendingSupportTicketAssignment(storage, manager,
    "20000000-0000-4000-8000-000000000002"), null);
});

test("clearing an assignment attempt requires the matching request ID", () => {
  const storage = createStorage();
  savePendingSupportTicketAssignment(storage, manager, {
    ticketId: ticket, assigneeUserId: assignee, requestId,
  });

  clearPendingSupportTicketAssignment(
    storage, manager, ticket, "40000000-0000-4000-8000-000000000002",
  );
  assert.equal(readPendingSupportTicketAssignment(storage, manager, ticket)?.requestId, requestId);

  clearPendingSupportTicketAssignment(storage, manager, ticket, requestId);
  assert.equal(readPendingSupportTicketAssignment(storage, manager, ticket), null);
});

test("saving refuses to send if persistent session storage is unavailable", () => {
  assert.throws(
    () => savePendingSupportTicketAssignment(null, manager, {
      ticketId: ticket, assigneeUserId: null, requestId,
    }),
    /retry key could not be saved/i,
  );
});
