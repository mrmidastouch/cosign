import assert from "node:assert/strict";
import { test } from "node:test";
import { applicantBoundary, refreshApplicantPages } from "../src/lib/brand-applicant-page-refresh.ts";

const row = (id, time) => ({ application_id: id, submitted_at: `2026-11-27T12:00:00.${String(time).padStart(6, "0")}Z` });
const cursor = (item) => ({ applicationId: item.application_id, submittedAt: item.submitted_at });

test("applicant refresh reads beyond new arrivals through the prior oldest row", async () => {
  const prior = [row("e", 5), row("d", 4), row("c", 3), row("b", 2)];
  const all = [row("f", 6), ...prior, row("a", 1)];
  let calls = 0;
  const result = await refreshApplicantPages(applicantBoundary(prior), async (before) => {
    calls++;
    const start = before ? all.findIndex((item) => item.application_id === before.applicationId) + 1 : 0;
    const items = all.slice(start, start + 2);
    return { items, nextCursor: start + 2 < all.length ? cursor(items.at(-1)) : null };
  }, () => true);
  assert.deepEqual(result.items.map((item) => item.application_id), ["f", "e", "d", "c", "b", "a"]);
  assert.equal(calls, 3);
});

test("later page failures reject without returning a partial queue; stale reads are discarded", async () => {
  const through = cursor(row("a", 1));
  let reads = 0;
  await assert.rejects(refreshApplicantPages(through, async () => {
    if (++reads === 2) throw new Error("offline");
    return { items: [row("c", 3)], nextCursor: cursor(row("c", 3)) };
  }, () => true), /offline/);
  let current = true;
  assert.equal(await refreshApplicantPages(through, async () => {
    current = false;
    return { items: [row("c", 3)], nextCursor: cursor(row("c", 3)) };
  }, () => current), null);
});
