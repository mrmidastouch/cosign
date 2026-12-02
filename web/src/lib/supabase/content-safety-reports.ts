import type { SupabaseClient } from "@supabase/supabase-js";
import type { Database } from "./database.types";
import { validDealId } from "./deal-messages.ts";

export const reportCategories = {
  harassment: "Harassment",
  spam: "Spam",
  impersonation: "Impersonation",
  unsafe_content: "Unsafe content",
  other: "Other",
};
export type ReportCategory = keyof typeof reportCategories;
export type ContentReportTarget =
  | { kind: "profile"; id: string }
  | { kind: "campaign"; id: string; version: number }
  | { kind: "deal_message" | "campaign_message" | "friend_message"; id: string; contextId: string };

export async function getContentReportReceipt(client: SupabaseClient<Database>, requestId: string) {
  const { data, error } = await client.rpc("get_my_content_report_receipt", { p_request_id: requestId });
  if (error) throw error;
  if (data !== null && !validDealId(data)) throw new Error("Couldn’t verify the report reference.");
  return data;
}

export async function submitContentSafetyReport(client: SupabaseClient<Database>, target: ContentReportTarget, input: {
  requestId: string; category: ReportCategory; details: string;
}) {
  const { data, error } = await client.rpc("submit_content_safety_report_web", {
    p_kind: target.kind,
    p_content_id: target.id,
    p_context_id: "contextId" in target ? target.contextId : null,
    p_version: "version" in target ? target.version : null,
    p_category: input.category, p_details: input.details, p_request_id: input.requestId,
  });
  if (error) throw error;
  if (!data || !validDealId(data)) throw new Error("Couldn’t verify the report reference.");
  return data;
}
