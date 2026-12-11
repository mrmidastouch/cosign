import assert from "node:assert/strict";
import { test } from "node:test";
import { oldestInboxPosition, oldestRoomPosition } from "../src/lib/brand-inbox-refresh.ts";
import { refreshLoadedPages } from "../src/lib/refresh-loaded-pages.ts";

for (const kind of ["inbox", "room"]) {
  test(`${kind} refresh reaches the previously loaded boundary when newer items arrive`, async () => {
    const time = (n) => `2026-11-27T12:00:00.${String(n).padStart(6, "0")}Z`;
    const row = (id, n) => kind === "inbox"
      ? { deal_id: id, activity_at: time(n) }
      : { campaign_id: id, updated_at: time(n) };
    const idOf = (item) => kind === "inbox" ? item.deal_id : item.campaign_id;
    const cursor = (item) => kind === "inbox"
      ? { dealId: item.deal_id, activityAt: item.activity_at }
      : { campaignId: item.campaign_id, updatedAt: item.updated_at };
    const old = [row("b", 4), row("c", 3), row("d", 2), row("e", 1)];
    const fresh = [row("a", 5), ...old, row("f", 0)];
    const boundary = kind === "inbox" ? oldestInboxPosition(old) : oldestRoomPosition(old);
    const seenCursors = [];
    const result = await refreshLoadedPages(2, async (before) => {
      seenCursors.push(before);
      const id = before && (kind === "inbox" ? before.dealId : before.campaignId);
      const start = id ? fresh.findIndex((item) => idOf(item) === id) + 1 : 0;
      const items = fresh.slice(start, start + 2);
      return { items, nextCursor: items.length === 2 ? cursor(items.at(-1)) : null };
    }, idOf, () => true, boundary);
    assert.deepEqual(result.items.map(idOf), ["a", "b", "c", "d", "e", "f"]);
    assert.equal(seenCursors.length, 3);
    assert.deepEqual(result.nextCursor, cursor(fresh.at(-1)));
  });
}

test("a failed later page cannot produce a partial replacement", async () => {
  let reads = 0;
  const boundary = oldestInboxPosition([{ deal_id: "c", activity_at: "2026-11-27T12:00:00.000001Z" }]);
  await assert.rejects(refreshLoadedPages(1, async () => {
    if (++reads === 2) throw new Error("offline");
    return { items: [{ deal_id: "a" }], nextCursor: { dealId: "a", activityAt: "2026-11-27T12:00:00.000003Z" } };
  }, (item) => item.deal_id, () => true, boundary), /offline/);
});
