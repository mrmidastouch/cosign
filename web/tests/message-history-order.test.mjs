import assert from "node:assert/strict";
import test from "node:test";
import { mergeDealMessageHistory } from "../src/lib/deal-message-history.ts";
import { mergeSupportMessageHistory } from "../src/lib/support-message-history.ts";

test("deal and campaign message pages retain microsecond order and replace duplicates", () => {
  const earlier = { message_id: "z", sent_at: "2026-11-27T12:00:00.123001Z", body: "earlier" };
  const later = { message_id: "a", sent_at: "2026-11-27T07:00:00.123999-05:00", body: "later" };
  const result = mergeDealMessageHistory([earlier, { ...later, body: "old" }], [later]);
  assert.deepEqual(result.map((message) => message.body), ["later", "earlier"]);
});

test("support history preserves microseconds and uses IDs only for equal instants", () => {
  const earlier = { message_id: "z", created_at: "2026-11-27T12:00:00.123001Z" };
  const laterA = { message_id: "a", created_at: "2026-11-27T12:00:00.123999Z" };
  const laterB = { message_id: "b", created_at: "2026-11-27T07:00:00.123999-05:00" };
  assert.deepEqual(mergeSupportMessageHistory([laterB, earlier], [laterA]).map((row) => row.message_id), ["z", "a", "b"]);
});
