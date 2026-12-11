import assert from "node:assert/strict";
import { test } from "node:test";
import { refreshSupportQueue, supportQueueBoundary } from "../src/lib/staff-support-queue-refresh.ts";

const row = (id, micros) => ({ ticket_id: id, updated_at: `2026-11-27T12:00:00.${String(micros).padStart(6, "0")}Z` });
const cursor = (item) => ({ ticket_id: item.ticket_id, updated_at: item.updated_at });

test("queue refresh follows new cursors through the previously loaded boundary", async () => {
  const old = [row("e", 5), row("d", 4), row("c", 3), row("b", 2)];
  const fresh = [row("f", 6), ...old, row("a", 1)];
  let reads = 0;
  const result = await refreshSupportQueue(supportQueueBoundary(old), async (before) => {
    reads++;
    const start = before ? fresh.findIndex((item) => item.ticket_id === before.ticket_id) + 1 : 0;
    const items = fresh.slice(start, start + 2);
    return { items, nextCursor: start + 2 < fresh.length ? cursor(items.at(-1)) : null };
  }, () => true);
  assert.deepEqual(result.items.map((item) => item.ticket_id), ["f", "e", "d", "c", "b", "a"]);
  assert.equal(reads, 3);
});

test("queue refresh rejects a later page failure and discards a stale owner", async () => {
  let reads = 0;
  const through = cursor(row("a", 1));
  await assert.rejects(refreshSupportQueue(through, async () => {
    if (++reads === 2) throw new Error("offline");
    return { items: [row("c", 3)], nextCursor: cursor(row("c", 3)) };
  }, () => true), /offline/);
  let current = true;
  const result = await refreshSupportQueue(through, async () => {
    current = false;
    return { items: [row("c", 3)], nextCursor: cursor(row("c", 3)) };
  }, () => current);
  assert.equal(result, null);
});
