import type { SupabaseClient } from "@supabase/supabase-js";
import type { Database } from "./database.types";

type Client = SupabaseClient<Database>;
export type PartnerRelationship = "assigned" | "referred";
type ScopeRow = { workspace_id: string; relationship_kind: PartnerRelationship };
type PartnerBrand = ScopeRow & { brand_name: string };
type PartnerCampaign = {
  campaign_id: string; workspace_id: string; brand_name: string; campaign_title: string;
  campaign_kind: "tiktok_shop" | "ugc" | "meta_ads";
  campaign_state: "draft" | "pending_checks" | "published" | "paused" | "filled_or_closed" | "archived" | "removed";
  visibility: "public" | "invite_only"; created_at: string; published_at: string | null;
};
export type PartnerSummary = { brands: PartnerBrand[]; campaigns: PartnerCampaign[] };
export type PartnerIdentity = { user_id: string; email: string };
export type PartnerAccount = PartnerIdentity & { active: boolean; granted_at: string; revoked_at: string | null; assigned_brand_count: number };
export type PartnerBrandOption = { workspace_id: string; display_name: string };
export type PartnerAssignment = ScopeRow & { assignment_id: string; brand_name: string; active: boolean };
export type PartnerChange = { requestId: string; userId: string; active: boolean } & (
  { operation: "access" } | { operation: "assignment"; workspaceId: string; relationship: PartnerRelationship }
);
type Receipt = { user_id: string; active: boolean; workspace_id?: string; relationship_kind?: PartnerRelationship; assignment_id?: string | null };
type RpcDatabase = Omit<Database,"public"> & {
  public: Omit<Database["public"], "Functions"> & { Functions: {
    has_current_partner_account: { Args: Record<string, never>; Returns: boolean };
    get_my_partner_assignment_scope: { Args: Record<string, never>; Returns: ScopeRow[] };
    get_my_partner_summary: { Args: Record<string, never>; Returns: PartnerSummary };
    check_my_partner_management_access: { Args: Record<string, never>; Returns: boolean };
    find_confirmed_account_for_partner_access: { Args: { p_email: string }; Returns: PartnerIdentity[] };
    list_cosign_partner_access: { Args: Record<string, never>; Returns: PartnerAccount[] };
    list_partner_assignable_brand_workspaces: { Args: Record<string, never>; Returns: PartnerBrandOption[] };
    list_cosign_partner_brand_assignments: { Args: { p_partner_user_id: string }; Returns: PartnerAssignment[] };
    set_cosign_partner_access: {
      Args: { p_subject_user_id: string; p_active: boolean; p_request_id: string }; Returns: undefined;
    };
    set_cosign_partner_brand_assignment: {
      Args: { p_partner_user_id: string; p_workspace_id: string; p_relationship_kind: PartnerRelationship; p_active: boolean; p_request_id: string };
      Returns: Array<{ assignment_id: string | null; active: boolean }>;
    };
    get_my_partner_management_receipt: {
      Args: { p_operation: PartnerChange["operation"]; p_request_id: string }; Returns: Receipt | null;
    };
  } };
};

const api = (client: Client) => client as unknown as SupabaseClient<RpcDatabase>;
const id = (value: unknown) => typeof value === "string" && /^[\da-f]{8}(?:-[\da-f]{4}){3}-[\da-f]{12}$/i.test(value);
const text = (value: unknown) => typeof value === "string" && value.trim().length > 0;
const time = (value: string) => typeof value === "string" && Number.isFinite(Date.parse(value));
const relationship = (value: unknown) => value === "assigned" || value === "referred";
const invalid = () => new Error("Partner details were not confirmed.");

export function partnerAccessDenied(cause: unknown) {
  return !!cause && typeof cause === "object" && "code" in cause && ["42501", "28000"].includes(String(cause.code));
}

export async function hasCurrentPartnerAccount(client: Client) {
  const { data, error } = await api(client).rpc("has_current_partner_account");
  if (error?.code === "PGRST202" || error?.code === "42883") return false;
  if (error) throw error;
  if (typeof data !== "boolean") throw invalid();
  return data;
}

function checkScope(rows: ScopeRow[]) {
  if (!Array.isArray(rows) || rows.some((row) => !row || !id(row.workspace_id) || !relationship(row.relationship_kind))
    || new Set(rows.map((row) => row.workspace_id)).size !== rows.length) throw invalid();
}

export function partnerScopeKey(rows: ScopeRow[]) {
  return rows.map((row) => `${row.workspace_id}:${row.relationship_kind}`).sort().join(",");
}

export async function loadPartnerScope(client: Client) {
  const { data, error } = await api(client).rpc("get_my_partner_assignment_scope");
  if (error) throw error;
  checkScope(data);
  return partnerScopeKey(data);
}

export async function loadPartnerSummary(client: Client) {
  const { data, error } = await api(client).rpc("get_my_partner_summary");
  if (error) throw error;
  if (!data) throw invalid();
  checkScope(data.brands);
  const brands = new Map(data.brands.map((brand) => [brand.workspace_id, brand.brand_name]));
  if (data.brands.some((brand) => !text(brand.brand_name)) || !Array.isArray(data.campaigns)
    || data.campaigns.some((row) => !row || !id(row.campaign_id) || brands.get(row.workspace_id) !== row.brand_name
      || !text(row.brand_name) || !text(row.campaign_title) || !time(row.created_at)
      || (row.published_at !== null && !time(row.published_at))
      || !["ugc", "tiktok_shop", "meta_ads"].includes(row.campaign_kind)
      || !["draft", "pending_checks", "published", "paused", "filled_or_closed", "archived", "removed"].includes(row.campaign_state)
      || !["public", "invite_only"].includes(row.visibility))
    || new Set(data.campaigns.map((row) => row.campaign_id)).size !== data.campaigns.length) throw invalid();
  return data;
}

export async function findPartnerIdentity(client: Client, input: string) {
  const email = input.trim().toLowerCase();
  const { data, error } = await api(client).rpc("find_confirmed_account_for_partner_access", { p_email: email });
  if (error) throw error;
  if (!data || data.length > 1 || data.some((row) => !id(row.user_id) || row.email.toLowerCase() !== email)) throw invalid();
  return data[0] ?? null;
}

export async function listPartnerAccounts(client: Client) {
  const { data, error } = await api(client).rpc("list_cosign_partner_access");
  if (error) throw error;
  if (!data || data.some((row) => !id(row.user_id) || !text(row.email) || typeof row.active !== "boolean"
    || !time(row.granted_at) || (row.active ? row.revoked_at !== null : !row.revoked_at || !time(row.revoked_at))
    || !Number.isSafeInteger(row.assigned_brand_count) || row.assigned_brand_count < 0)) throw invalid();
  return data;
}

export async function checkPartnerManagementAccess(client: Client) {
  const { data, error } = await api(client).rpc("check_my_partner_management_access");
  if (error) throw error;
  if (data !== true) throw invalid();
}

export async function listAssignablePartnerBrands(client: Client) {
  const { data, error } = await api(client).rpc("list_partner_assignable_brand_workspaces");
  if (error) throw error;
  if (!data || data.some((row) => !id(row.workspace_id) || !text(row.display_name))) throw invalid();
  return data;
}

export async function listPartnerAssignments(client: Client, userId: string) {
  const { data, error } = await api(client).rpc("list_cosign_partner_brand_assignments", { p_partner_user_id: userId });
  if (error) throw error;
  if (!data || data.some((row) => !id(row.assignment_id) || !id(row.workspace_id)
    || !text(row.brand_name) || !relationship(row.relationship_kind) || typeof row.active !== "boolean")) throw invalid();
  return data;
}

export function readPartnerChange(raw: string | null): PartnerChange | null {
  if (!raw) return null;
  try {
    const change = JSON.parse(raw) as PartnerChange;
    if (!id(change.requestId) || !id(change.userId) || typeof change.active !== "boolean") return null;
    if (change.operation === "access" || (change.operation === "assignment" && id(change.workspaceId)
      && relationship(change.relationship))) return change;
  } catch { /* Malformed pending requests are not replayed. */ }
  return null;
}

export function partnerChangeError(cause: unknown) {
  const message = cause && typeof cause === "object" && "message" in cause ? cause.message : null;
  switch (message) {
    case "partner_access_manager_required": return "Partner management requires Staff access and MFA.";
    case "partner_account_unavailable":
    case "partner_account_role_conflict": return "This account is no longer eligible for that Partner access change.";
    case "partner_assignment_unavailable": return "The Partner or Brand workspace is unavailable for this assignment.";
    case "partner_access_request_reused":
    case "partner_assignment_request_reused": return "This request conflicts with a saved change. Refresh the roster.";
    default: return null;
  }
}

export async function commitPartnerChange(client: Client, change: PartnerChange, retry: boolean) {
  async function confirmed() {
    const { data, error } = await api(client).rpc("get_my_partner_management_receipt", {
      p_operation: change.operation, p_request_id: change.requestId,
    });
    if (error) throw error;
    if (data === null) return false;
    if (data.user_id !== change.userId || data.active !== change.active
      || (change.operation === "assignment" && (data.workspace_id !== change.workspaceId
        || data.relationship_kind !== change.relationship
        || (!id(data.assignment_id) && (change.active || data.assignment_id !== null))))) throw invalid();
    return true;
  }

  if (retry && await confirmed()) return true;
  try {
    const response = change.operation === "access"
      ? await api(client).rpc("set_cosign_partner_access", {
        p_subject_user_id: change.userId, p_active: change.active, p_request_id: change.requestId,
      })
      : await api(client).rpc("set_cosign_partner_brand_assignment", {
        p_partner_user_id: change.userId, p_workspace_id: change.workspaceId,
        p_relationship_kind: change.relationship, p_active: change.active, p_request_id: change.requestId,
      });
    if (response.error) throw response.error;
  } catch (cause) {
    if (partnerChangeError(cause) || partnerAccessDenied(cause)) throw cause;
  }
  return confirmed();
}
