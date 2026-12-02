import type { SupabaseClient } from "@supabase/supabase-js";
import type { Database } from "./database.types";
import { decideCircleNotice, type CircleNoticeDecision } from "./creator-circle-notices.ts";

export type CircleInvitePolicy = "managers_only" | "members";
export type CircleManagement = {
  role: "owner" | "moderator"; visibility: "public" | "private";
  invite_policy: CircleInvitePolicy; circle_version: number;
};
export type CircleJoinRequest = CircleNoticeDecision["applicant"] & {
  requested_at: string; rank_name: string; mutual_friend_count: number;
};
export type CircleJoinCursor = Pick<CircleJoinRequest, "profile_id" | "requested_at">;
export type CircleManagementCommand = (
  { operation: "join"; applicant: CircleJoinRequest; action: "approve" | "decline" }
  | { operation: "invites"; version: number; current: CircleInvitePolicy; next: CircleInvitePolicy }
) & { circleId: string; requestId: string };
type Receipt = { operation: "respond_join_request" | "update_invite_policy"; version: number };

type RpcDatabase = Omit<Database, "public"> & {
  public: Omit<Database["public"], "Functions"> & { Functions: Database["public"]["Functions"] & {
    get_creator_circle_management_state: { Args: { p_circle_id: string }; Returns: CircleManagement[] };
    list_creator_circle_join_request_page: {
      Args: { p_circle_id: string; p_before_at: string | null; p_before_profile_id: string | null; p_limit: number };
      Returns: CircleJoinRequest[];
    };
    update_creator_circle_invite_policy_version_web: {
      Args: {
        p_circle_id: string; p_expected_version: number; p_expected_invite_policy: CircleInvitePolicy;
        p_invite_policy: CircleInvitePolicy; p_request_id: string;
      };
      Returns: number;
    };
    get_my_creator_circle_management_receipt: {
      Args: { p_circle_id: string; p_request_id: string }; Returns: Receipt[];
    };
  } };
};

const uuid = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;
const version = (value: unknown) => Number.isSafeInteger(value) && typeof value === "number" && value > 0;
function api(client: SupabaseClient<Database>) {
  return client as unknown as SupabaseClient<RpcDatabase>;
}

export async function getCircleManagement(client: SupabaseClient<Database>, circleId: string) {
  const { data, error } = await api(client).rpc("get_creator_circle_management_state", { p_circle_id: circleId });
  if (error) throw error;
  if (data.length === 0) return null;
  const row = data[0];
  if (data.length !== 1 || !["owner", "moderator"].includes(row.role)
    || !["public", "private"].includes(row.visibility) || !["managers_only", "members"].includes(row.invite_policy)
    || !version(row.circle_version)) throw new Error("Circle management was not confirmed.");
  return row;
}

export async function listCircleJoinRequests(client: SupabaseClient<Database>, circleId: string, before?: CircleJoinCursor) {
  const limit = 20;
  const { data, error } = await api(client).rpc("list_creator_circle_join_request_page", {
    p_circle_id: circleId, p_before_at: before?.requested_at ?? null,
    p_before_profile_id: before?.profile_id ?? null, p_limit: limit + 1,
  });
  if (error) throw error;
  if (!Array.isArray(data) || data.length > limit + 1 || data.some((row) =>
    !uuid.test(row.profile_id) || !version(row.membership_version) || !Number.isFinite(Date.parse(row.requested_at))
      || typeof row.handle !== "string" || typeof row.display_name !== "string"
      || typeof row.rank_name !== "string" || !Number.isSafeInteger(row.mutual_friend_count)
      || row.mutual_friend_count < 0)
    || new Set(data.map((row) => row.profile_id)).size !== data.length) throw new Error("Circle requests were not confirmed.");
  const rows = data.slice(0, limit);
  const last = rows.at(-1);
  return {
    rows,
    next: data.length > limit && last ? { profile_id: last.profile_id, requested_at: last.requested_at } : null,
  };
}

export function circleManagementError(cause: unknown): string | null {
  if (!cause || typeof cause !== "object" || !("code" in cause)) return null;
  if (cause.code === "P0001" && "message" in cause
    && (cause.message === "creator_circle_join_request_changed" || cause.message === "creator_circle_invite_policy_changed")) {
    return "The Circle changed. Review the latest settings or requests before deciding.";
  }
  switch (cause.code) {
    case "40001": return "The Circle changed. Review the latest settings or requests before deciding.";
    case "42501": return "Your Circle access or this request changed. Refresh to check.";
    case "54000": return "The Circle reached its membership limit.";
    case "55000": return "The Circle or Creator is currently ineligible.";
    case "22023":
    case "23505": return "This change couldn’t be saved. Review the current settings and try again.";
    case "PGRST202": return "This change can’t be saved until this environment is updated.";
    default: return null;
  }
}

async function hasReceipt(client: SupabaseClient<Database>, action: CircleManagementCommand) {
  const { data, error } = await api(client).rpc("get_my_creator_circle_management_receipt", {
    p_circle_id: action.circleId, p_request_id: action.requestId,
  });
  if (error) throw error;
  if (!data.length) return false;
  const expectedOp = action.operation === "join" ? "respond_join_request" : "update_invite_policy";
  const expectedVersion = (action.operation === "join" ? action.applicant.membership_version : action.version) + 1;
  if (data.length !== 1 || data[0].operation !== expectedOp || data[0].version !== expectedVersion) {
    throw new Error("Circle decision receipt was not confirmed.");
  }
  return true;
}

export async function commitCircleManagement(client: SupabaseClient<Database>, action: CircleManagementCommand, retry: boolean) {
  if (retry && await hasReceipt(client, action)) return true;
  try {
    if (action.operation === "join") {
      await decideCircleNotice(client, action.circleId, action);
    } else {
      const { error } = await api(client).rpc("update_creator_circle_invite_policy_version_web", {
        p_circle_id: action.circleId, p_expected_version: action.version, p_expected_invite_policy: action.current,
        p_invite_policy: action.next, p_request_id: action.requestId,
      });
      if (error) throw error;
    }
  } catch (cause) {
    if (circleManagementError(cause)) throw cause;
  }
  return hasReceipt(client, action);
}
