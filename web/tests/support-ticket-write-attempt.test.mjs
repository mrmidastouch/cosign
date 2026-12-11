import assert from "node:assert/strict";
import test from "node:test";
import {
  clearSupportWriteAttempt, readSupportConversationAttempt, readSupportCreateAttempt, saveSupportWriteAttempt,
} from "../src/lib/support-ticket-write-attempt.ts";

test("a saved Support retry stays with its form, case, and exact request", () => {
  const values = new Map();
  const original = Object.getOwnPropertyDescriptor(globalThis, "window");
  Object.defineProperty(globalThis, "window", { configurable: true, value: {
    sessionStorage: {
      getItem: (key) => values.get(key) ?? null,
      setItem: (key, value) => values.set(key, value),
      removeItem: (key) => values.delete(key),
    },
  } });
  const requestId = "10000000-0000-4000-8000-000000000001";
  const ticketId = "20000000-0000-4000-8000-000000000002";
  const otherTicketId = "20000000-0000-4000-8000-000000000003";
  try {
    const creation = {
      requestId, category: "account", subject: "Account access",
      message: "Help with an account setting", clientVersion: "web",
    };
    saveSupportWriteAttempt("contact", creation);
    assert.deepEqual(readSupportCreateAttempt("contact", false), creation);
    assert.equal(readSupportCreateAttempt("contact", true), null);
    assert.equal(readSupportCreateAttempt("bugReport", true), null);

    const transition = { kind: "transition", ticketId, requestId, expectedVersion: 3, nextStatus: "resolved" };
    saveSupportWriteAttempt("conversation", transition);
    assert.deepEqual(readSupportConversationAttempt("conversation", ticketId, true), transition);
    assert.equal(readSupportConversationAttempt("conversation", otherTicketId, true), null);
    assert.equal(readSupportConversationAttempt("conversation", ticketId, false), null);
    clearSupportWriteAttempt("conversation", otherTicketId);
    assert.deepEqual(readSupportConversationAttempt("conversation", ticketId, true), transition);

    const reply = { kind: "reply", ticketId, requestId, expectedVersion: 4, message: "An unsent reply" };
    saveSupportWriteAttempt("conversation", reply);
    assert.deepEqual(readSupportConversationAttempt("conversation", ticketId, false), reply);
    clearSupportWriteAttempt("conversation", requestId);
    assert.equal(readSupportConversationAttempt("conversation", ticketId, true), null);

    values.set("conversation", '{"kind":"reply","expectedVersion":-1}');
    assert.equal(readSupportConversationAttempt("conversation", ticketId, true), null);
  } finally {
    if (original) Object.defineProperty(globalThis, "window", original);
    else delete globalThis.window;
  }
});
