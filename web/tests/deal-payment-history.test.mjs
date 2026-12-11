import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { test } from "node:test";
import { listDealPaymentEventHistory } from "../src/lib/supabase/deal-payments.ts";
import { isDealReadAccessDenied } from "../src/lib/supabase/deal-access.ts";
import { OwnerSessionMismatchError } from "../src/lib/supabase/owner-access.ts";

const dealId = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa";

test("deal details distinguish revoked access from an unavailable network response", () => {
  for (const cause of [new OwnerSessionMismatchError(), { code: "42501" }, { code: "28000" }, { code: "PGRST116" }]) {
    assert.equal(isDealReadAccessDenied(cause), true);
  }
  for (const cause of [new Error("Offline"), { code: "PGRST202" }, { code: "503" }]) {
    assert.equal(isDealReadAccessDenied(cause), false);
  }
});
const events = [
  {
    event_id: 41, deal_id: dealId, event_type: "funds_cleared",
    occurred_at: "2026-10-17T13:04:05.000Z", recorded_at: "2026-10-17T13:04:06.000Z",
    has_more: true,
  },
  {
    event_id: 40, deal_id: dealId, event_type: "funds_received",
    occurred_at: "2026-10-17T13:03:05.000Z", recorded_at: "2026-10-17T13:03:06.000Z",
    has_more: true,
  },
  {
    event_id: 39, deal_id: dealId, event_type: "funding_refund_recorded",
    occurred_at: "2026-10-17T13:02:05.000Z", recorded_at: "2026-10-17T13:02:06.000Z",
    has_more: true,
  },
];

function client(data, error = null) {
  const calls = [];
  return { calls, rpc: async (...args) => { calls.push(args); return { data, error }; } };
}

test("payment history uses a bounded descending cursor RPC and returns only safe event fields", async () => {
  const rpc = client(events.slice(0, 2));
  const page = await listDealPaymentEventHistory(rpc, {
    dealId: dealId.toUpperCase(), beforeEventId: 42, limit: 2,
  });
  assert.deepEqual(rpc.calls[0], ["list_deal_payment_event_history", {
    p_deal_id: dealId, p_before_event_id: 42, p_limit: 2,
  }]);
  assert.equal(page.events.length, 2);
  assert.equal(page.hasMore, true);
  assert.equal(page.nextBeforeEventId, 40);
  assert.deepEqual(Object.keys(page.events[0]).sort(), [
    "deal_id", "event_id", "event_type", "has_more", "occurred_at", "recorded_at",
  ]);
  assert.equal(page.events[0].event_type, "funds_cleared");
});

test("payment history accepts provider-confirmed refund and final chargeback updates", async () => {
  for (const [eventType, eventId] of [
    ["funding_refund_recorded", 42],
    ["funding_chargeback_recorded", 43],
  ]) {
    const page = await listDealPaymentEventHistory(client([{
      event_id: eventId, deal_id: dealId, event_type: eventType,
      occurred_at: "2026-10-17T13:05:05.000Z", recorded_at: "2026-10-17T13:05:06.000Z",
      has_more: false,
    }]), { dealId });
    assert.equal(page.events[0].event_type, eventType);
  }
});

test("payment history rejects unsafe, malformed, unordered, or unbounded server pages", async () => {
  await assert.rejects(listDealPaymentEventHistory(client([{ ...events[0], actor_user_id: dealId }]), {
    dealId,
  }), /could not be confirmed/);
  await assert.rejects(listDealPaymentEventHistory(client([events[1], events[0]]), {
    dealId,
  }), /could not be confirmed/);
  await assert.rejects(listDealPaymentEventHistory(client([
    events[0], { ...events[1], has_more: false },
  ]), { dealId }), /could not be confirmed/);
  await assert.rejects(listDealPaymentEventHistory(client(Array(3).fill(events[0])), {
    dealId, limit: 2,
  }), /could not be confirmed/);
  await assert.rejects(listDealPaymentEventHistory(client([]), {
    dealId, beforeEventId: Number.MAX_SAFE_INTEGER + 1,
  }), /Invalid payment history request/);
  await assert.rejects(listDealPaymentEventHistory(client([]), { dealId, limit: 51 }),
    /Invalid payment history request/);
  await assert.rejects(listDealPaymentEventHistory(client(null, new Error("offline")), { dealId }),
    /offline/);
});

test("payment history UI is read-only and exposes retry and load-earlier states", async () => {
  const panel = await readFile(new URL(
    "../src/components/deals/deal-payment-status-panel.tsx", import.meta.url,
  ), "utf8");
  assert.match(panel, /runWithOwnerAccess\(client, userId, \(ownerClient\) =>\s*listDealPaymentEventHistory\(ownerClient, \{ dealId, beforeEventId, limit: 25/);
  assert.match(panel, /Payment history/);
  assert.match(panel, /Retry payment history/);
  assert.match(panel, /Load earlier updates/);
  assert.match(panel, /hasMore/);
  assert.match(panel, /Provider confirmed funds cleared/);
  assert.match(panel, /Provider confirmed a Brand refund/);
  assert.match(panel, /Provider confirmed a lost chargeback/);
  assert.doesNotMatch(panel, /provider_event_id|payload_sha256|actor_user_id/);
  const historyStart = panel.indexOf("{historyOpen &&");
  const historyEnd = panel.indexOf('{details?.reason_code === "unsupported_contract_payment_terms"');
  assert.ok(historyStart >= 0 && historyEnd > historyStart);
  const history = panel.slice(historyStart, historyEnd);
  assert.doesNotMatch(history, /stripe|withdraw funds|submit payout/i);
});
