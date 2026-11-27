import { compareIsoTimestamps } from "./iso-timestamp.ts";
import { refreshLoadedPages } from "./refresh-loaded-pages.ts";

type DealCursor = { acceptedAt: string; dealId: string };
type DealPageRow = { accepted_at: string; deal_id: string };

function compareDealCursors(left: DealCursor, right: DealCursor): number {
  const byTime = compareIsoTimestamps(left.acceptedAt, right.acceptedAt);
  if (byTime === null) throw new Error("The deal acceptance timestamp is invalid.");
  if (byTime !== 0) return byTime;
  const leftId = left.dealId.toLowerCase();
  const rightId = right.dealId.toLowerCase();
  return leftId < rightId ? -1 : leftId > rightId ? 1 : 0;
}

export function oldestDealCursor(rows: readonly DealPageRow[]): DealCursor | null {
  const oldest = rows.at(-1);
  return oldest ? { acceptedAt: oldest.accepted_at, dealId: oldest.deal_id } : null;
}

export function refreshDealPages<Item extends DealPageRow>(
  through: DealCursor | null,
  read: (before: DealCursor | null) => Promise<{ items: Item[]; nextCursor: DealCursor | null }>,
  isCurrent: () => boolean,
) {
  return refreshLoadedPages(1, read, (row) => row.deal_id.toLowerCase(), isCurrent,
    through ? { cursor: through, compare: compareDealCursors } : undefined);
}
