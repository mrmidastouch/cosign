import type { SupabaseClient } from "@supabase/supabase-js";
import type { Database } from "./database.types";

export const disputeReasons = {
  scope_mismatch: "Scope mismatch",
  missing_work: "Missing work",
  quality_concern: "Quality concern",
  other: "Other",
};

export const disputeOutcomes = {
  creator_upheld: "Return to completion review",
  brand_upheld: "Request a revision",
};

export type DisputeReason = keyof typeof disputeReasons;
export type DisputeOutcome = keyof typeof disputeOutcomes;
type DisputeStatus = "open" | "creator_responded" | DisputeOutcome;
export type StaffDisputeFilter = "all" | "open" | "creator_responded" | "resolved";

type DisputeDetails = {
  dispute_id: string;
  deal_id: string;
  status: DisputeStatus;
  version: number;
  reason_code: DisputeReason;
  brand_statement: string;
  deliverable_title: string;
  deliverable_version: number;
  creator_response: string | null;
  resolution_summary: string | null;
  outcome: DisputeOutcome | null;
  filed_at: string;
  responded_at: string | null;
  resolved_at: string | null;
};

export type PartyDispute = DisputeDetails & {
  deliverable_id: string;
  creator_response_deadline_at: string;
  creator_can_respond: boolean;
};
export type StaffDispute = DisputeDetails & {
  campaign_id: string;
  brand_workspace_id: string;
  brand_name: string;
  creator_handle: string | null;
  campaign_title: string;
};
export type DisputableDeliverable = { deliverable_id: string; title: string; current_version: number };
export type DisputeReceipt = { dispute_id: string; resulting_status: DisputeStatus; resulting_stage: string };

export type DisputeAction = { dealId: string; requestId: string; narrative: string } & (
  | { operation: "file"; deliverableId: string; version: number; reason: DisputeReason }
  | { operation: "respond"; disputeId: string; version: number }
  | { operation: "resolve"; disputeId: string; version: number; outcome: DisputeOutcome }
);

type RpcDatabase = Omit<Database, "public"> & {
  public: Omit<Database["public"], "Functions"> & {
    Functions: Database["public"]["Functions"] & {
      get_my_deal_completion_dispute: { Args: { p_deal_id: string }; Returns: PartyDispute[] };
      get_my_notified_deal_completion_dispute: {
        Args: { p_deal_id: string; p_notification_id: string }; Returns: PartyDispute[];
      };
      list_my_disputable_deal_deliverables: {
        Args: { p_deal_id: string; p_workspace_id: string }; Returns: DisputableDeliverable[];
      };
      get_my_deal_completion_dispute_receipt: {
        Args: { p_deal_id: string; p_operation: DisputeAction["operation"]; p_request_id: string };
        Returns: DisputeReceipt[];
      };
      list_staff_deal_completion_disputes: {
        Args: { p_status: StaffDisputeFilter; p_before_at: string | null; p_before_id: string | null; p_limit: number };
        Returns: StaffDispute[];
      };
      file_deal_completion_dispute: {
        Args: {
          p_deal_id: string; p_expected_stage: "creator_marked_complete"; p_deliverable_id: string;
          p_expected_deliverable_version: number; p_reason_code: DisputeReason; p_statement: string; p_request_id: string;
        };
        Returns: { dispute_id: string; status: DisputeStatus }[];
      };
      respond_to_deal_completion_dispute: {
        Args: { p_dispute_id: string; p_expected_version: number; p_response: string; p_request_id: string };
        Returns: { dispute_id: string; status: DisputeStatus }[];
      };
      resolve_deal_completion_dispute: {
        Args: {
          p_dispute_id: string; p_expected_version: number; p_outcome: DisputeOutcome;
          p_public_summary: string; p_request_id: string;
        };
        Returns: { dispute_id: string; status: DisputeStatus }[];
      };
    };
  };
};
function rpc(client: SupabaseClient<Database>) {
  return client as unknown as SupabaseClient<RpcDatabase>;
}

export async function getPartyDispute(client: SupabaseClient<Database>, dealId: string, notificationId?: string) {
  const { data, error } = await (notificationId
    ? rpc(client).rpc("get_my_notified_deal_completion_dispute", { p_deal_id: dealId, p_notification_id: notificationId })
    : rpc(client).rpc("get_my_deal_completion_dispute", { p_deal_id: dealId }));
  if (error) throw error;
  return data[0] ?? null;
}

export async function listDisputableDeliverables(client: SupabaseClient<Database>, dealId: string, workspaceId: string) {
  const { data, error } = await rpc(client).rpc("list_my_disputable_deal_deliverables", {
    p_deal_id: dealId, p_workspace_id: workspaceId,
  });
  if (error) throw error;
  return data;
}

export type StaffDisputeCursor = Pick<StaffDispute, "filed_at" | "dispute_id">;
export async function listStaffDisputes(
  client: SupabaseClient<Database>, filter: StaffDisputeFilter, before?: StaffDisputeCursor,
) {
  const limit = 20;
  const { data, error } = await rpc(client).rpc("list_staff_deal_completion_disputes", {
    p_status: filter, p_before_at: before?.filed_at ?? null, p_before_id: before?.dispute_id ?? null,
    p_limit: limit + 1,
  });
  if (error) throw error;
  const rows = data.slice(0, limit);
  const last = rows.at(-1);
  return {
    rows,
    next: data.length > limit && last ? { filed_at: last.filed_at, dispute_id: last.dispute_id } : null,
  };
}

export async function getDisputeReceipt(client: SupabaseClient<Database>, action: DisputeAction) {
  const { data, error } = await rpc(client).rpc("get_my_deal_completion_dispute_receipt", {
    p_deal_id: action.dealId, p_operation: action.operation, p_request_id: action.requestId,
  });
  if (error) throw error;
  return data[0] ?? null;
}

export function sendDisputeAction(client: SupabaseClient<Database>, action: DisputeAction) {
  const api = rpc(client);
  const p_request_id = action.requestId;
  if (action.operation === "file") return api.rpc("file_deal_completion_dispute", {
    p_deal_id: action.dealId, p_expected_stage: "creator_marked_complete",
    p_deliverable_id: action.deliverableId, p_expected_deliverable_version: action.version,
    p_reason_code: action.reason, p_statement: action.narrative, p_request_id,
  });
  const version = { p_dispute_id: action.disputeId, p_expected_version: action.version, p_request_id };
  if (action.operation === "respond") return api.rpc("respond_to_deal_completion_dispute", {
    ...version, p_response: action.narrative,
  });
  return api.rpc("resolve_deal_completion_dispute", {
    ...version, p_outcome: action.outcome, p_public_summary: action.narrative,
  });
}

/** A missing receipt after a transport failure still requires the original request ID. */
export async function commitDisputeAction(
  client: SupabaseClient<Database>, action: DisputeAction, retry: boolean,
): Promise<boolean> {
  if (retry && await getDisputeReceipt(client, action)) return true;
  const result = await sendDisputeAction(client, action);
  if (result.error && disputeRejection(result.error)) throw result.error;
  return Boolean(await getDisputeReceipt(client, action));
}

export function disputeRejection(error: unknown): string | null {
  if (!error || typeof error !== "object" || !("code" in error)) return null;
  const message = "message" in error ? error.message : null;
  if (error.code === "42501" || error.code === "28000") return "Your current account can’t make this change.";
  if (message === "deal_completion_dispute_legal_policy_unavailable") return "Dispute review is unavailable for this agreement.";
  if (message === "deal_completion_dispute_creator_response_window_open") return "Wait for the Creator to respond or for the response window to close.";
  if (message === "deal_completion_dispute_creator_response_window_closed") return "The response window has closed.";
  if (error.code === "40001" || error.code === "23505" || error.code === "55000") return "The case or deliverable changed. Review the latest details before continuing.";
  if (error.code === "22023") return "Check the selected item and the length of your statement.";
  return null;
}
