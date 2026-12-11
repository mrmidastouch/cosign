import type { SupabaseClient } from "@supabase/supabase-js";
import type { Database } from "./database.types";

export const staffAccessCapabilities = [
  { id: "creator_safety_reports:review", label: "Creator safety reports" },
  { id: "support_tickets:review", label: "Support cases" },
  { id: "product_analytics:read", label: "Aggregate product analytics" },
  { id: "account_deletion:review", label: "Deletion request review" },
  { id: "referral_program:review", label: "Referral program review" },
  { id: "staff_access:manage", label: "Staff access management" },
  { id: "audit_trail:read", label: "Audit trail" },
  { id: "account_lookup:read", label: "Account lookup" },
  { id: "campaign_deals:investigate", label: "Campaign and deal investigation" },
  { id: "notification_delivery:read", label: "Notification delivery health" },
  { id: "integration_health:read", label: "Integration and job health" },
] as const;

export type StaffAccessCapability = typeof staffAccessCapabilities[number]["id"];

export type StaffAccessMember = {
  user_id: string;
  email: string;
  active: boolean;
  capabilities: StaffAccessCapability[];
  granted_at: string;
  revoked_at: string | null;
};

export type StaffAccessIdentity = { user_id: string; email: string };
type StaffAccessUpdate = { user_id: string; active: boolean; capabilities: StaffAccessCapability[] };

type StaffAccessDatabase = Omit<Database, "public"> & {
  public: Omit<Database["public"], "Functions"> & {
    Functions: Omit<Database["public"]["Functions"],
      "list_cosign_staff_access" | "find_cosign_account_for_staff_access" | "set_cosign_staff_access"> & {
      list_cosign_staff_access: { Args: Record<string, never>; Returns: StaffAccessMember[] };
      find_cosign_account_for_staff_access: { Args: { p_email: string }; Returns: StaffAccessIdentity[] };
      set_cosign_staff_access: {
        Args: { p_subject_user_id: string; p_active: boolean; p_capabilities: string[]; p_request_id: string };
        Returns: StaffAccessUpdate[];
      };
    };
  };
};

function staffClient(client: SupabaseClient<Database>): SupabaseClient<StaffAccessDatabase> {
  return client as unknown as SupabaseClient<StaffAccessDatabase>;
}

const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const emailPattern = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;
const capabilityIds = new Set<string>(staffAccessCapabilities.map(({ id }) => id));

export class StaffAccessManagementError extends Error {
  readonly operation: "denied" | "invalid" | "retryable";

  constructor(operation: "denied" | "invalid" | "retryable") {
    super(operation === "invalid"
      ? "Check the account email and selected staff permissions."
      : "Staff access management needs an authorized staff administrator with recent MFA.");
    this.name = "StaffAccessManagementError";
    this.operation = operation;
  }
}

function rpcError(code: string | undefined): StaffAccessManagementError {
  return new StaffAccessManagementError(code === "42501" ? "denied" : code === "22023" ? "invalid" : "retryable");
}

function isTimestamp(value: unknown): value is string {
  return typeof value === "string" && Number.isFinite(Date.parse(value));
}

function isCapability(value: unknown): value is StaffAccessCapability {
  return typeof value === "string" && capabilityIds.has(value);
}

function parseMember(value: unknown): StaffAccessMember | null {
  if (!value || typeof value !== "object" || Array.isArray(value)) return null;
  const row = value as Record<string, unknown>;
  if (!(typeof row.user_id === "string" && uuid.test(row.user_id)
    && typeof row.email === "string" && row.email.length <= 320 && emailPattern.test(row.email)
    && typeof row.active === "boolean" && Array.isArray(row.capabilities)
    && row.capabilities.length <= staffAccessCapabilities.length
    && row.capabilities.every(isCapability)
    && new Set(row.capabilities).size === row.capabilities.length
    && isTimestamp(row.granted_at)
    && (row.revoked_at === null || isTimestamp(row.revoked_at)))) return null;
  return {
    user_id: row.user_id,
    email: row.email,
    active: row.active,
    capabilities: row.capabilities as StaffAccessCapability[],
    granted_at: row.granted_at,
    revoked_at: row.revoked_at,
  };
}

export async function listStaffAccess(client: SupabaseClient<Database>): Promise<StaffAccessMember[]> {
  const { data, error } = await staffClient(client).rpc("list_cosign_staff_access");
  if (error) throw rpcError(error.code);
  if (!Array.isArray(data) || data.length > 250) throw new StaffAccessManagementError("retryable");
  const members = data.map(parseMember);
  if (members.some((member) => member === null)) throw new StaffAccessManagementError("retryable");
  const parsed = members as StaffAccessMember[];
  if (new Set(parsed.map(({ user_id }) => user_id)).size !== parsed.length) {
    throw new StaffAccessManagementError("retryable");
  }
  return parsed;
}

export async function findStaffAccessIdentity(
  client: SupabaseClient<Database>, rawEmail: string,
): Promise<StaffAccessIdentity | null> {
  const email = rawEmail.trim().toLowerCase();
  if (email.length > 320 || !emailPattern.test(email)) throw new StaffAccessManagementError("invalid");
  const { data, error } = await staffClient(client).rpc("find_cosign_account_for_staff_access", {
    p_email: email,
  });
  if (error) throw rpcError(error.code);
  if (!Array.isArray(data) || data.length > 1) throw new StaffAccessManagementError("retryable");
  if (data.length === 0) return null;
  const identity = data[0];
  if (!identity || !uuid.test(identity.user_id) || typeof identity.email !== "string"
      || identity.email.length > 320 || identity.email.toLowerCase() !== email) {
    throw new StaffAccessManagementError("retryable");
  }
  return { user_id: identity.user_id, email: identity.email };
}

export async function setStaffAccess(
  client: SupabaseClient<Database>, input: {
    userId: string;
    active: boolean;
    capabilities: StaffAccessCapability[];
    requestId: string;
  },
): Promise<void> {
  const capabilities = [...new Set(input.capabilities)].sort();
  if (!uuid.test(input.userId) || !uuid.test(input.requestId)
      || input.capabilities.length !== capabilities.length
      || !capabilities.every(isCapability)
      || (input.active && capabilities.length === 0)
      || (!input.active && capabilities.length !== 0)) {
    throw new StaffAccessManagementError("invalid");
  }
  const { data, error } = await staffClient(client).rpc("set_cosign_staff_access", {
    p_subject_user_id: input.userId,
    p_active: input.active,
    p_capabilities: capabilities,
    p_request_id: input.requestId,
  });
  if (error) throw rpcError(error.code);
  if (!Array.isArray(data) || data.length !== 1 || data[0]?.user_id !== input.userId
      || data[0]?.active !== input.active
      || !Array.isArray(data[0]?.capabilities)
      || data[0]?.capabilities.length !== capabilities.length
      || !data[0]?.capabilities.every(isCapability)
      || [...data[0].capabilities].sort().some((value, index) => value !== capabilities[index])) {
    throw new StaffAccessManagementError("retryable");
  }
}
