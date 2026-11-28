import assert from "node:assert/strict";
import { test } from "node:test";
import { calendarRefreshBoundary } from "../src/lib/creator-campaign-calendar.ts";
import { refreshLoadedPages } from "../src/lib/refresh-loaded-pages.ts";

const row = (id, microseconds) => ({
  deal_id: id, due_at: `2026-11-27T12:00:00.${String(microseconds).padStart(6, "0")}Z`,
});
const cursor = (item) => ({ deal_id: item.deal_id, due_at: item.due_at });

test("calendar refresh follows ascending cursors through previously loaded deadlines", async () => {
  const old = [row("b", 2), row("c", 3), row("d", 4), row("e", 5)];
  const fresh = [row("a", 1), ...old, row("f", 6)];
  let reads = 0;
  const result = await refreshLoadedPages(2, async (before) => {
    reads++;
    const start = before ? fresh.findIndex((item) => item.deal_id === before.deal_id) + 1 : 0;
    const items = fresh.slice(start, start + 2);
    return { items, nextCursor: items.length === 2 ? cursor(items.at(-1)) : null };
  }, (item) => item.deal_id, () => true, calendarRefreshBoundary(old));
  assert.deepEqual(result.items.map((item) => item.deal_id), ["a", "b", "c", "d", "e", "f"]);
  assert.equal(reads, 3);
  assert.deepEqual(result.nextCursor, cursor(fresh.at(-1)));
});

test("calendar refresh preserves the previous view on a later-page failure", async () => {
  let reads = 0;
  const boundary = calendarRefreshBoundary([row("e", 5)]);
  await assert.rejects(refreshLoadedPages(1, async () => {
    if (++reads === 2) throw new Error("offline");
    return { items: [row("a", 1)], nextCursor: cursor(row("a", 1)) };
  }, (item) => item.deal_id, () => true, boundary), /offline/);
});
