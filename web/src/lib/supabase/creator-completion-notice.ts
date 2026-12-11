import type { SupabaseClient } from "@supabase/supabase-js";
import { withBoardReadTimeout } from "../creator-board-read-timeout.ts";
import type { Database } from "./database.types";

const uuid = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;
export type CompletionNoticeTarget = { notificationId: string; requestId: string };
export type CompletionNoticeRecord = {
  notification_id: string; deal_id: string; completion_request_id: string;
  contract_version: number; approved_at: string;
  payment_blocker: "unsupported_contract_payment_terms" | null;
};
export type CompletionNoticeResult = { kind: "verified"; record: CompletionNoticeRecord }
  | { kind: "unavailable" } | { kind: "retry" };
export function parseCompletionNotice(query: {
  completionNotice?: string | string[]; completionRequest?: string | string[];
}): CompletionNoticeTarget | null {
  if (query.completionNotice === undefined && query.completionRequest === undefined) return null;
  if (typeof query.completionNotice !== "string" || !uuid.test(query.completionNotice)
      || typeof query.completionRequest !== "string" || !uuid.test(query.completionRequest)) {
    throw new Error("Invalid completion notice.");
  }
  return { notificationId: query.completionNotice.toLowerCase(), requestId: query.completionRequest.toLowerCase() };
}

/** Read only the exact notice and approval, never substitute the current agreement. */
export async function loadCreatorCompletionNotice(
  client: SupabaseClient<Database>, dealId: string, target: CompletionNoticeTarget,
): Promise<CompletionNoticeResult> {
  if (![dealId, target.notificationId, target.requestId].every((id) => uuid.test(id))) return { kind: "unavailable" };
  try {
    const api = client as unknown as { rpc: (name: string, args: Record<string, string>) => PromiseLike<{data: unknown; error: unknown}> };
    const { data, error } = await withBoardReadTimeout(Promise.resolve(api.rpc("get_my_creator_completion_approval_notice_record", {
      p_notification_id: target.notificationId.toLowerCase(), p_deal_id: dealId.toLowerCase(),
      p_completion_request_id: target.requestId.toLowerCase(),
    })));
    if (error) return { kind: "retry" };
    if (!Array.isArray(data) || data.length > 1) return { kind: "unavailable" };
    if (data.length === 0) return { kind: "unavailable" };
    const row = data[0] as CompletionNoticeRecord | null;
    if (!row || typeof row.notification_id !== "string" || row.notification_id.toLowerCase() !== target.notificationId.toLowerCase()
        || typeof row.deal_id !== "string" || row.deal_id.toLowerCase() !== dealId.toLowerCase()
        || typeof row.completion_request_id !== "string" || row.completion_request_id.toLowerCase() !== target.requestId.toLowerCase()
        || !Number.isSafeInteger(row.contract_version) || row.contract_version < 1
        || typeof row.approved_at !== "string" || !Number.isFinite(Date.parse(row.approved_at))
        || (row.payment_blocker !== null && row.payment_blocker !== "unsupported_contract_payment_terms")) return { kind: "unavailable" };
    return { kind: "verified", record: row };
  } catch { return { kind: "retry" }; }
}
