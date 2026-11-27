import type { SupportMessage } from "./supabase/support-tickets";

/** Merge a refreshed message page without discarding older pages already loaded. */
export function mergeSupportMessageHistory(
  existing: SupportMessage[],
  incoming: SupportMessage[],
): SupportMessage[] {
  const byId = new Map<string, SupportMessage>();
  for (const message of existing) byId.set(message.message_id, message);
  for (const message of incoming) byId.set(message.message_id, message);
  return [...byId.values()].sort((left, right) =>
    Date.parse(left.created_at) - Date.parse(right.created_at)
      || left.message_id.localeCompare(right.message_id));
}
