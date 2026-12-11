import { compareIsoTimestamps } from "./iso-timestamp.ts";

type MessagePosition = { message_id: string; sent_at: string };
type MessageCursor = { messageId: string; sentAt: string };

/** Check the server's descending, exclusive timestamp/ID page order. */
export function isOrderedMessagePage(rows: MessagePosition[], before: MessageCursor | null): boolean {
  const seen = new Set<string>();
  let previous = before;
  for (const row of rows) {
    const id = row.message_id.toLowerCase();
    if (seen.has(id)) return false;
    seen.add(id);
    if (previous) {
      const previousId = previous.messageId.toLowerCase();
      const exact = compareIsoTimestamps(row.sent_at, previous.sentAt);
      const milliseconds = Date.parse(row.sent_at) - Date.parse(previous.sentAt);
      // Millisecond ties in other valid timestamp formats do not establish
      // the server's finer ordering, but equal IDs and clear inversions do.
      if (id === previousId || (exact !== null && (exact > 0 || (exact === 0 && id >= previousId)))
          || (exact === null && milliseconds > 0)) return false;
    }
    previous = { sentAt: row.sent_at, messageId: id };
  }
  return true;
}
