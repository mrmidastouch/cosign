import type { SupportMessage } from "./supabase/support-tickets";
import { compareIsoTimestamps } from "./iso-timestamp.ts";

/** Merge a refreshed message page without discarding older pages already loaded. */
export function mergeSupportMessageHistory(
  existing: SupportMessage[],
  incoming: SupportMessage[],
): SupportMessage[] {
  const byId = new Map<string, SupportMessage>();
  for (const message of existing) byId.set(message.message_id, message);
  for (const message of incoming) byId.set(message.message_id, message);
  return [...byId.values()].sort((left, right) =>
    (compareIsoTimestamps(left.created_at, right.created_at)
      ?? (Date.parse(left.created_at) - Date.parse(right.created_at)))
      || left.message_id.localeCompare(right.message_id));
}
