import assert from "node:assert/strict";
import { test } from "node:test";
import { oldestDealCursor, refreshDealPages } from "../src/lib/deal-page-refresh.ts";

function deal(id, timestamp) {
  return { deal_id: `00000000-0000-4000-8000-${String(id).padStart(12, "0")}`, accepted_at: timestamp };
}

const head = deal(1, "2026-11-25T21:15:17.123457+00:00");
const tiedNewer = deal(3, "2026-11-25T21:15:17.123456Z");
const previousOldest = deal(2, "2026-11-25T16:15:17.123456-05:00");
const older = deal(4, "2026-11-25T21:15:17.123455+00:00");

function page(items, more = true) {
  return { items, nextCursor: more ? oldestDealCursor(items) : null };
}

test("deal refresh continues through newer microseconds and UUID ties to the prior oldest row", async () => {
  const pages = [page([head]), page([tiedNewer]), page([previousOldest])];
  const cursors = [];
  const result = await refreshDealPages(oldestDealCursor([previousOldest]), async (before) => {
    cursors.push(before);
    return pages[cursors.length - 1];
  }, () => true);

  assert.deepEqual(cursors, [null, pages[0].nextCursor, pages[1].nextCursor]);
  assert.deepEqual(result, {
    items: [head, tiedNewer, previousOldest],
    nextCursor: pages[2].nextCursor,
  });
});

test("deal refresh can cross an inaccessible old row or reach the end without reusing it", async () => {
  for (const lastPage of [page([older]), page([tiedNewer], false)]) {
    const pages = [page([head]), lastPage];
    const result = await refreshDealPages(oldestDealCursor([previousOldest]), async () => pages.shift(), () => true);
    assert.deepEqual(result, { items: [head, ...lastPage.items], nextCursor: lastPage.nextCursor });
    assert.equal(pages.length, 0);
  }
});

test("deal refresh discards a snapshot after an account change and propagates a later page failure", async () => {
  let current = true;
  const previousBoundary = oldestDealCursor([previousOldest]);
  const afterSwitch = await refreshDealPages(previousBoundary, async (before) => {
    if (before) current = false;
    return before ? page([tiedNewer]) : page([head]);
  }, () => current);
  assert.equal(afterSwitch, null);

  await assert.rejects(refreshDealPages(previousBoundary, async (before) => {
    if (before?.dealId === tiedNewer.deal_id) throw new Error("Third page unavailable");
    return before ? page([tiedNewer]) : page([head]);
  }, () => true), /Third page unavailable/);
});

test("a repeated deal cursor fails instead of producing a stalled refresh", async () => {
  await assert.rejects(refreshDealPages(oldestDealCursor([previousOldest]),
    async () => page([head]), () => true), /did not advance the cursor/);
});
