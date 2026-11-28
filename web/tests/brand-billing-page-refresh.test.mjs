import assert from "node:assert/strict";
import { test } from "node:test";
import { refreshBrandBillingPages } from "../src/lib/brand-billing-page-refresh.ts";

const row = (id) => ({ deal_id: id });
const cursor = (id, n, source = "billing") => ({ source, dealId: id, timestamp: `2026-11-27T12:00:00.${String(n).padStart(6, "0")}Z` });

test("Billing refresh follows the new ordering until previously loaded records are found", async () => {
  const pages = [
    { items: [row("a"), row("b")], nextCursor: cursor("b", 5) },
    { items: [row("c"), row("d")], nextCursor: cursor("d", 3) },
    { items: [row("e"), row("f")], nextCursor: cursor("f", 1) },
  ];
  const read = [];
  const result = await refreshBrandBillingPages(2, ["b", "c", "d", "e"], async (before) => {
    read.push(before);
    return pages[read.length - 1];
  }, () => true);
  assert.deepEqual(result.items.map((item) => item.deal_id), ["a", "b", "c", "d", "e", "f"]);
  assert.equal(read.length, 3);
  assert.deepEqual(result.nextCursor, cursor("f", 1));
});

test("Billing can reconcile an older Inbox-backed list after the billing reader becomes available", async () => {
  const pages = [
    { items: [row("a"), row("c")], nextCursor: cursor("c", 5, "billing") },
    { items: [row("b")], nextCursor: null },
  ];
  let count = 0;
  const result = await refreshBrandBillingPages(1, ["b", "c"], async () => pages[count++], () => true);
  assert.deepEqual(result.items.map((item) => item.deal_id), ["a", "c", "b"]);
  assert.equal(count, 2);
});

test("Billing reads to the end for a removed record and never returns a partial failed refresh", async () => {
  let count = 0;
  const result = await refreshBrandBillingPages(1, ["removed"], async () => ++count === 1
    ? { items: [row("a")], nextCursor: cursor("a", 5) }
    : { items: [row("b")], nextCursor: null }, () => true);
  assert.deepEqual(result.items.map((item) => item.deal_id), ["a", "b"]);
  count = 0;
  await assert.rejects(refreshBrandBillingPages(1, ["b"], async () => {
    if (++count === 2) throw new Error("offline");
    return { items: [row("a")], nextCursor: cursor("a", 5) };
  }, () => true), /offline/);
});

test("Billing rejects a stalled cursor and discards an invalidated response", async () => {
  const stuck = cursor("a", 5);
  await assert.rejects(refreshBrandBillingPages(2, [], async () => ({ items: [row("a")], nextCursor: stuck }), () => true), /did not advance/);
  let current = true;
  const result = await refreshBrandBillingPages(1, [], async () => {
    current = false;
    return { items: [row("a")], nextCursor: null };
  }, () => current);
  assert.equal(result, null);
});
