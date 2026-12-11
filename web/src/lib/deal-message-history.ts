import { compareIsoTimestamps } from "./iso-timestamp.ts";
import type { DealMessage } from "./supabase/deal-messages";

/** Merge pages in the server's newest-first timestamp and ID order. */
export function mergeDealMessageHistory(existing: DealMessage[], incoming: DealMessage[]): DealMessage[] {
  const byId = new Map<string, DealMessage>();
  for (const message of existing) byId.set(message.message_id, message);
  for (const message of incoming) byId.set(message.message_id, message);
  return [...byId.values()].sort((left, right) =>
    (compareIsoTimestamps(right.sent_at, left.sent_at)
      ?? (Date.parse(right.sent_at) - Date.parse(left.sent_at)))
      || right.message_id.localeCompare(left.message_id));
}
