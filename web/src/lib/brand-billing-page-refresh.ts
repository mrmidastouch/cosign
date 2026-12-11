import { compareIsoTimestamps } from "./iso-timestamp.ts";
import type { BrandBillingCursor, BrandBillingDeal } from "./supabase/brand-billing";

/** Reconcile every previously visible deal even if the backend changes cursor order. */
export async function refreshBrandBillingPages(
  pageCount: number,
  loadedIds: readonly string[],
  read: (before: BrandBillingCursor | null) => Promise<{ items: BrandBillingDeal[]; nextCursor: BrandBillingCursor | null }>,
  isCurrent: () => boolean,
) {
  const missing = new Set(loadedIds.map((id) => id.toLowerCase()));
  const items = new Map<string, BrandBillingDeal>();
  let nextCursor: BrandBillingCursor | null = null;
  let pages = 0;
  do {
    if (!isCurrent()) return null;
    const before = nextCursor;
    const page = await read(before);
    if (!isCurrent()) return null;
    if (before && page.nextCursor) {
      const next = page.nextCursor;
      const comparison = compareIsoTimestamps(next.timestamp, before.timestamp);
      if (before.source !== next.source || comparison === null || comparison > 0
        || (comparison === 0 && next.dealId.toLowerCase() >= before.dealId.toLowerCase())) {
        throw new Error("The next billing page did not advance the cursor.");
      }
    }
    for (const item of page.items) {
      const id = item.deal_id.toLowerCase();
      if (!items.has(id)) items.set(id, item);
      missing.delete(id);
    }
    nextCursor = page.nextCursor;
    pages += 1;
  } while (nextCursor && (pages < pageCount || missing.size > 0));
  return { items: [...items.values()], nextCursor };
}
