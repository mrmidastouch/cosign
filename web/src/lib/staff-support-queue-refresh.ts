import { compareIsoTimestamps } from "./iso-timestamp.ts";
import { refreshLoadedPages } from "./refresh-loaded-pages.ts";
import type { SupportTicket, SupportTicketCursor } from "./supabase/support-tickets";

function compareCursors(left: SupportTicketCursor, right: SupportTicketCursor): number {
  const time = compareIsoTimestamps(left.updated_at, right.updated_at);
  if (time === null) throw new Error("The support case update timestamp is invalid.");
  if (time !== 0) return time;
  const a = left.ticket_id.toLowerCase();
  const b = right.ticket_id.toLowerCase();
  return a < b ? -1 : a > b ? 1 : 0;
}

export function supportQueueBoundary(rows: readonly SupportTicket[]): SupportTicketCursor | null {
  const last = rows.at(-1);
  return last ? { updated_at: last.updated_at, ticket_id: last.ticket_id } : null;
}

export function refreshSupportQueue<T extends SupportTicket>(
  through: SupportTicketCursor | null,
  read: (before: SupportTicketCursor | null) => Promise<{ items: T[]; nextCursor: SupportTicketCursor | null }>,
  isCurrent: () => boolean,
) {
  return refreshLoadedPages(1, read, (item) => item.ticket_id.toLowerCase(), isCurrent,
    through ? { cursor: through, compare: compareCursors } : undefined);
}
