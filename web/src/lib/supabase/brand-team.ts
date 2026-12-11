import type { SupabaseClient } from "@supabase/supabase-js";
import type { Database } from "./database.types";

export type BrandTeamRole = "owner" | "member" | "editor";
export type BrandTeamEntryStatus = "active" | "revoked" | "sending" | "pending"
  | "delivery_failed" | "expired";
export type BrandWorkspaceTeamEntry = Readonly<{
  entryType: "member" | "invitation";
  entryId: string;
  userId: string | null;
  email: string | null;
  role: BrandTeamRole;
  status: BrandTeamEntryStatus;
  createdAt: string;
  expiresAt: string | null;
  version: number;
}>;

export type BrandTeamErrorCode = "auth_required" | "owner_required" | "account_role_conflict"
  | "email_mismatch" | "already_a_member" | "delivery_failed" | "version_changed"
  | "last_owner" | "primary_owner" | "request_conflict" | "invalid_request" | "unavailable";

export class BrandTeamError extends Error {
  readonly code: BrandTeamErrorCode;
  readonly invitationId: string | null;

  constructor(code: BrandTeamErrorCode, invitationId: string | null = null) {
    super(code);
    this.name = "BrandTeamError";
    this.code = code;
    this.invitationId = invitationId;
  }
}

type TeamRow = {
  entry_type: unknown;
  entry_id: unknown;
  user_id: unknown;
  email: unknown;
  role: unknown;
  status: unknown;
  created_at: unknown;
  expires_at: unknown;
  version: unknown;
};

export type BrandTeamPermissionKey = "can_view_campaigns" | "can_edit_campaigns"
  | "can_review_applications" | "can_approve_deliverables" | "can_message_creators"
  | "can_view_budget" | "can_manage_spend" | "can_invite_members";
export type BrandTeamPermissions = Readonly<Record<BrandTeamPermissionKey, boolean>>;
export type BrandWorkspaceMemberAccess = Readonly<{
  memberUserId: string;
  email: string | null;
  permissions: BrandTeamPermissions;
  campaignIds: string[];
  accessVersion: number;
  teamVersion: number;
}>;
export type BrandWorkspaceCampaignAccessTarget = Readonly<{
  campaignId: string;
  title: string | null;
  campaignType: string;
  campaignState: string;
}>;

type AccessRow = {
  member_user_id: unknown; email: unknown;
  can_view_campaigns: unknown; can_edit_campaigns: unknown;
  can_review_applications: unknown; can_approve_deliverables: unknown;
  can_message_creators: unknown; can_view_budget: unknown;
  can_manage_spend: unknown; can_invite_members: unknown;
  campaign_ids: unknown; access_version: unknown; team_version: unknown;
};
type CampaignAccessRow = {
  campaign_id: unknown; title: unknown; campaign_type: unknown; campaign_state: unknown;
};
type TeamFunctions = Omit<Database["public"]["Functions"],
  "list_brand_workspace_team" | "list_brand_workspace_member_access"
  | "list_brand_workspace_campaign_access_targets" | "set_brand_workspace_member_access"
  | "get_brand_workspace_team_capabilities"> & {
  list_brand_workspace_team: {
    Args: { p_workspace_id: string };
    Returns: TeamRow[];
  };
  list_brand_workspace_member_access: {
    Args: { p_workspace_id: string };
    Returns: AccessRow[];
  };
  list_brand_workspace_campaign_access_targets: {
    Args: { p_workspace_id: string };
    Returns: CampaignAccessRow[];
  };
  set_brand_workspace_member_access_web: {
    Args: {
      p_workspace_id: string; p_member_user_id: string;
      p_expected_team_version: number; p_expected_access_version: number;
      p_permissions: BrandTeamPermissions; p_campaign_ids: string[]; p_request_id: string;
    };
    Returns: { member_user_id: string; access_version: number }[];
  };
  get_brand_workspace_team_capabilities: {
    Args: { p_workspace_id: string };
    Returns: { can_invite_members: boolean }[];
  };
};
type TeamDatabase = Omit<Database, "public"> & {
  public: Omit<Database["public"], "Functions"> & { Functions: TeamFunctions };
};

const uuid = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;
const roles = new Set<BrandTeamRole>(["owner", "member", "editor"]);
const statuses = new Set<BrandTeamEntryStatus>([
  "active", "revoked", "sending", "pending", "delivery_failed", "expired",
]);
const inviteStatuses = new Set([
  "sent", "already_sent", "sending", "delivery_failed", "expired",
  "cancelled", "superseded", "accepted",
]);

function teamClient(client: SupabaseClient<Database>) {
  return client as unknown as SupabaseClient<TeamDatabase>;
}

function isDate(value: unknown): value is string {
  return typeof value === "string" && Number.isFinite(Date.parse(value));
}

function normalizeErrorCode(value: unknown): BrandTeamErrorCode {
  switch (value) {
    case "auth_required": return "auth_required";
    case "authentication_required": return "auth_required";
    case "owner_required":
    case "brand_workspace_owner_required": return "owner_required";
    case "account_role_conflict": return "account_role_conflict";
    case "email_mismatch":
    case "brand_workspace_invitation_email_mismatch": return "email_mismatch";
    case "already_a_member":
    case "brand_workspace_member_already_active": return "already_a_member";
    case "delivery_failed": return "delivery_failed";
    case "brand_workspace_team_version_changed": return "version_changed";
    case "brand_workspace_access_version_changed": return "version_changed";
    case "brand_workspace_access_member_unavailable": return "version_changed";
    case "brand_workspace_last_owner_required": return "last_owner";
    case "brand_workspace_primary_owner_transfer_required": return "primary_owner";
    case "request_conflict":
    case "brand_workspace_access_request_conflict":
    case "brand_workspace_invitation_request_conflict": return "request_conflict";
    case "invalid_request":
    case "invalid_invitation":
    case "invalid_brand_workspace_invitation":
    case "invalid_brand_workspace_team_request": return "invalid_request";
    case "invalid_brand_workspace_access_request": return "invalid_request";
    case "invalid_brand_workspace_access_permission_combination": return "invalid_request";
    case "brand_workspace_access_campaign_unavailable": return "invalid_request";
    default: return "unavailable";
  }
}

function rpcErrorCode(error: unknown): BrandTeamErrorCode {
  const message = (error as { message?: unknown } | null)?.message;
  return normalizeErrorCode(typeof message === "string" ? message : null);
}

function isTeamRow(row: TeamRow): row is TeamRow & {
  entry_type: "member" | "invitation";
  entry_id: string;
  user_id: string | null;
  email: string | null;
  role: BrandTeamRole;
  status: BrandTeamEntryStatus;
  created_at: string;
  expires_at: string | null;
  version: number;
} {
  return (row.entry_type === "member" || row.entry_type === "invitation")
    && typeof row.entry_id === "string" && uuid.test(row.entry_id)
    && (row.user_id === null || (typeof row.user_id === "string" && uuid.test(row.user_id)))
    && (row.email === null || typeof row.email === "string")
    && typeof row.role === "string" && roles.has(row.role as BrandTeamRole)
    && typeof row.status === "string" && statuses.has(row.status as BrandTeamEntryStatus)
    && isDate(row.created_at)
    && (row.expires_at === null || isDate(row.expires_at))
    && typeof row.version === "number" && Number.isSafeInteger(row.version) && row.version > 0
    && (row.entry_type === "member" ? row.user_id !== null : row.user_id === null);
}

export function parseBrandWorkspaceTeamRows(value: unknown): BrandWorkspaceTeamEntry[] {
  if (!Array.isArray(value) || value.length > 500
      || value.some((row) => !row || typeof row !== "object" || !isTeamRow(row as TeamRow))) {
    throw new BrandTeamError("unavailable");
  }
  return value.map((row: TeamRow) => ({
    entryType: row.entry_type as "member" | "invitation",
    entryId: row.entry_id as string,
    userId: row.user_id as string | null,
    email: row.email as string | null,
    role: row.role as BrandTeamRole,
    status: row.status as BrandTeamEntryStatus,
    createdAt: row.created_at as string,
    expiresAt: row.expires_at as string | null,
    version: row.version as number,
  }));
}

export async function listBrandWorkspaceTeam(
  client: SupabaseClient<Database>, workspaceId: string,
): Promise<BrandWorkspaceTeamEntry[]> {
  if (!uuid.test(workspaceId)) throw new BrandTeamError("invalid_request");
  const { data, error } = await teamClient(client).rpc("list_brand_workspace_team", {
    p_workspace_id: workspaceId.toLowerCase(),
  });
  if (error) throw new BrandTeamError(rpcErrorCode(error));
  return parseBrandWorkspaceTeamRows(data);
}

const permissionKeys: readonly BrandTeamPermissionKey[] = [
  "can_view_campaigns", "can_edit_campaigns", "can_review_applications",
  "can_approve_deliverables", "can_message_creators", "can_view_budget",
  "can_manage_spend", "can_invite_members",
];

function validNonnegativeInteger(value: unknown): value is number {
  return typeof value === "number" && Number.isSafeInteger(value) && value >= 0;
}

export async function listBrandWorkspaceMemberAccess(
  client: SupabaseClient<Database>, workspaceId: string,
): Promise<BrandWorkspaceMemberAccess[]> {
  if (!uuid.test(workspaceId)) throw new BrandTeamError("invalid_request");
  const { data, error } = await teamClient(client).rpc("list_brand_workspace_member_access", {
    p_workspace_id: workspaceId.toLowerCase(),
  });
  if (error) throw new BrandTeamError(rpcErrorCode(error));
  if (!Array.isArray(data) || data.length > 500) throw new BrandTeamError("unavailable");
  const rows = data as AccessRow[];
  if (rows.some((row) => !row || typeof row !== "object"
      || typeof row.member_user_id !== "string" || !uuid.test(row.member_user_id)
      || (row.email !== null && typeof row.email !== "string")
      || permissionKeys.some((key) => typeof row[key] !== "boolean")
      || !Array.isArray(row.campaign_ids) || row.campaign_ids.length > 100
      || row.campaign_ids.some((id) => typeof id !== "string" || !uuid.test(id))
      || new Set(row.campaign_ids).size !== row.campaign_ids.length
      || !validNonnegativeInteger(row.access_version)
      || !validNonnegativeInteger(row.team_version) || row.team_version < 1)) {
    throw new BrandTeamError("unavailable");
  }
  return rows.map((row) => ({
    memberUserId: (row.member_user_id as string).toLowerCase(),
    email: row.email as string | null,
    permissions: Object.fromEntries(permissionKeys.map((key) => [key, row[key]])) as BrandTeamPermissions,
    campaignIds: (row.campaign_ids as string[]).map((id) => id.toLowerCase()),
    accessVersion: row.access_version as number,
    teamVersion: row.team_version as number,
  }));
}

export async function listBrandWorkspaceCampaignAccessTargets(
  client: SupabaseClient<Database>, workspaceId: string,
): Promise<BrandWorkspaceCampaignAccessTarget[]> {
  if (!uuid.test(workspaceId)) throw new BrandTeamError("invalid_request");
  const { data, error } = await teamClient(client).rpc("list_brand_workspace_campaign_access_targets", {
    p_workspace_id: workspaceId.toLowerCase(),
  });
  if (error) throw new BrandTeamError(rpcErrorCode(error));
  if (!Array.isArray(data) || data.length > 500) throw new BrandTeamError("unavailable");
  const rows = data as CampaignAccessRow[];
  if (rows.some((row) => !row || typeof row !== "object"
      || typeof row.campaign_id !== "string" || !uuid.test(row.campaign_id)
      || (row.title !== null && typeof row.title !== "string")
      || typeof row.campaign_type !== "string" || row.campaign_type.length > 80
      || typeof row.campaign_state !== "string" || row.campaign_state.length > 80)
      || new Set(rows.map((row) => row.campaign_id)).size !== rows.length) {
    throw new BrandTeamError("unavailable");
  }
  return rows.map((row) => ({
    campaignId: (row.campaign_id as string).toLowerCase(),
    title: row.title as string | null,
    campaignType: row.campaign_type as string,
    campaignState: row.campaign_state as string,
  }));
}

export async function canInviteBrandWorkspaceMembers(
  client: SupabaseClient<Database>, workspaceId: string,
): Promise<boolean> {
  if (!uuid.test(workspaceId)) throw new BrandTeamError("invalid_request");
  const { data, error } = await teamClient(client).rpc("get_brand_workspace_team_capabilities", {
    p_workspace_id: workspaceId.toLowerCase(),
  });
  if (error) throw new BrandTeamError(rpcErrorCode(error));
  if (!Array.isArray(data) || data.length !== 1
      || !data[0] || typeof data[0].can_invite_members !== "boolean") {
    throw new BrandTeamError("unavailable");
  }
  return data[0].can_invite_members;
}

export async function saveBrandWorkspaceMemberAccess(
  client: SupabaseClient<Database>, input: {
    workspaceId: string; memberUserId: string; expectedTeamVersion: number;
    expectedAccessVersion: number; permissions: BrandTeamPermissions;
    campaignIds: string[]; requestId: string;
  },
): Promise<number> {
  const campaignIds = input.campaignIds.map((id) => id.toLowerCase());
  if (!uuid.test(input.workspaceId) || !uuid.test(input.memberUserId) || !uuid.test(input.requestId)
      || !validNonnegativeInteger(input.expectedTeamVersion) || input.expectedTeamVersion < 1
      || !validNonnegativeInteger(input.expectedAccessVersion) || campaignIds.length > 100
      || campaignIds.some((id) => !uuid.test(id)) || new Set(campaignIds).size !== campaignIds.length
      || permissionKeys.some((key) => typeof input.permissions[key] !== "boolean")) {
    throw new BrandTeamError("invalid_request");
  }
  const { data, error } = await teamClient(client).rpc("set_brand_workspace_member_access_web", {
    p_workspace_id: input.workspaceId.toLowerCase(),
    p_member_user_id: input.memberUserId.toLowerCase(),
    p_expected_team_version: input.expectedTeamVersion,
    p_expected_access_version: input.expectedAccessVersion,
    p_permissions: input.permissions,
    p_campaign_ids: campaignIds,
    p_request_id: input.requestId.toLowerCase(),
  });
  if (error) throw new BrandTeamError(rpcErrorCode(error));
  if (!Array.isArray(data) || data.length !== 1
      || data[0]?.member_user_id !== input.memberUserId.toLowerCase()
      || !validNonnegativeInteger(data[0]?.access_version)
      || data[0].access_version <= input.expectedAccessVersion) {
    throw new BrandTeamError("unavailable");
  }
  return data[0].access_version;
}

async function edgeErrorCode(error: unknown): Promise<{ code: BrandTeamErrorCode; invitationId: string | null }> {
  const context = (error as { context?: unknown } | null)?.context;
  if (context instanceof Response) {
    try {
      const payload = await context.clone().json() as { error?: unknown; invitation_id?: unknown };
      return {
        code: normalizeErrorCode(payload.error),
        invitationId: typeof payload.invitation_id === "string" && uuid.test(payload.invitation_id)
          ? payload.invitation_id : null,
      };
    } catch {
      // Keep transport failures on the same safe fallback path.
    }
  }
  return { code: "unavailable", invitationId: null };
}

export type BrandWorkspaceInvitationResult = Readonly<{
  status: "sent" | "already_sent" | "sending" | "delivery_failed" | "expired"
    | "cancelled" | "superseded" | "accepted";
  invitationId: string;
  expiresAt: string;
  workspaceId?: string;
}>;

export async function sendBrandWorkspaceInvitation(
  client: SupabaseClient<Database>,
  input: { workspaceId: string; email: string; requestId: string },
): Promise<BrandWorkspaceInvitationResult> {
  const email = input.email.trim().toLowerCase();
  if (!uuid.test(input.workspaceId) || !uuid.test(input.requestId)
      || email.length > 320 || !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) {
    throw new BrandTeamError("invalid_request");
  }
  const { data, error } = await client.functions.invoke<unknown>("brand-team-invitations", {
    body: {
      action: "send", workspace_id: input.workspaceId.toLowerCase(),
      email, request_id: input.requestId.toLowerCase(),
    },
  });
  if (error) {
    const parsed = await edgeErrorCode(error);
    throw new BrandTeamError(parsed.code, parsed.invitationId);
  }
  if (!data || typeof data !== "object" || Array.isArray(data)) {
    throw new BrandTeamError("unavailable");
  }
  const result = data as { status?: unknown; invitation_id?: unknown; expires_at?: unknown };
  if (typeof result.status !== "string" || !inviteStatuses.has(result.status)
      || typeof result.invitation_id !== "string" || !uuid.test(result.invitation_id)
      || !isDate(result.expires_at)) {
    throw new BrandTeamError("unavailable");
  }
  return {
    status: result.status as BrandWorkspaceInvitationResult["status"],
    invitationId: result.invitation_id,
    expiresAt: result.expires_at,
  };
}

export async function acceptBrandWorkspaceInvitation(
  client: SupabaseClient<Database>, token: string,
): Promise<{ invitationId: string; workspaceId: string }> {
  if (!/^[A-Za-z0-9_-]{43}$/.test(token)) throw new BrandTeamError("invalid_request");
  const { data, error } = await client.functions.invoke<unknown>("brand-team-invitations", {
    body: { action: "accept", token },
  });
  if (error) {
    const parsed = await edgeErrorCode(error);
    throw new BrandTeamError(parsed.code, parsed.invitationId);
  }
  if (!data || typeof data !== "object" || Array.isArray(data)) throw new BrandTeamError("unavailable");
  const result = data as { status?: unknown; invitation_id?: unknown; workspace_id?: unknown };
  if (result.status !== "accepted" || typeof result.invitation_id !== "string"
      || !uuid.test(result.invitation_id) || typeof result.workspace_id !== "string"
      || !uuid.test(result.workspace_id)) throw new BrandTeamError("unavailable");
  return { invitationId: result.invitation_id, workspaceId: result.workspace_id.toLowerCase() };
}

async function ownerMutation<T>(
  client: SupabaseClient<Database>, name: string, args: Record<string, unknown>, validate: (row: unknown) => row is T,
): Promise<T> {
  const { data, error } = await teamClient(client).rpc(name as never, args as never);
  if (error) throw new BrandTeamError(rpcErrorCode(error));
  const row = Array.isArray(data) ? data[0] : data;
  if (!validate(row)) throw new BrandTeamError("unavailable");
  return row;
}

function hasVersion(row: unknown): row is { version: number } {
  return Boolean(row && typeof row === "object"
    && typeof (row as { version?: unknown }).version === "number"
    && Number.isSafeInteger((row as { version: number }).version)
    && (row as { version: number }).version > 0);
}

export async function cancelBrandWorkspaceInvitation(
  client: SupabaseClient<Database>, input: {
    workspaceId: string; invitationId: string; expectedVersion: number; requestId: string;
  },
): Promise<void> {
  if (!uuid.test(input.workspaceId) || !uuid.test(input.invitationId) || !uuid.test(input.requestId)
      || !Number.isSafeInteger(input.expectedVersion) || input.expectedVersion < 1) {
    throw new BrandTeamError("invalid_request");
  }
  const row = await ownerMutation(client, "cancel_brand_workspace_invitation_web", {
    p_workspace_id: input.workspaceId.toLowerCase(),
    p_invitation_id: input.invitationId.toLowerCase(),
    p_expected_version: input.expectedVersion,
    p_request_id: input.requestId.toLowerCase(),
  }, (value): value is { invitation_id: string; status: string; version: number } =>
    Boolean(value && typeof value === "object"
      && (value as { invitation_id?: unknown }).invitation_id === input.invitationId.toLowerCase()
      && (value as { status?: unknown }).status === "cancelled" && hasVersion(value)));
  if (row.status !== "cancelled") throw new BrandTeamError("unavailable");
}

export async function changeBrandWorkspaceMemberRole(
  client: SupabaseClient<Database>, input: {
    workspaceId: string; memberUserId: string; role: "owner" | "member";
    expectedVersion: number; requestId: string;
  },
): Promise<void> {
  if (!uuid.test(input.workspaceId) || !uuid.test(input.memberUserId) || !uuid.test(input.requestId)
      || !Number.isSafeInteger(input.expectedVersion) || input.expectedVersion < 1) {
    throw new BrandTeamError("invalid_request");
  }
  const row = await ownerMutation(client, "set_brand_workspace_member_role_web", {
    p_workspace_id: input.workspaceId.toLowerCase(),
    p_member_user_id: input.memberUserId.toLowerCase(),
    p_role: input.role,
    p_expected_version: input.expectedVersion,
    p_request_id: input.requestId.toLowerCase(),
  }, (value): value is { member_user_id: string; role: string; version: number } =>
    Boolean(value && typeof value === "object"
      && (value as { member_user_id?: unknown }).member_user_id === input.memberUserId.toLowerCase()
      && (value as { role?: unknown }).role === input.role && hasVersion(value)));
}

export async function removeBrandWorkspaceMember(
  client: SupabaseClient<Database>, input: {
    workspaceId: string; memberUserId: string; expectedVersion: number; requestId: string;
  },
): Promise<void> {
  if (!uuid.test(input.workspaceId) || !uuid.test(input.memberUserId) || !uuid.test(input.requestId)
      || !Number.isSafeInteger(input.expectedVersion) || input.expectedVersion < 1) {
    throw new BrandTeamError("invalid_request");
  }
  await ownerMutation(client, "remove_brand_workspace_member_web", {
    p_workspace_id: input.workspaceId.toLowerCase(),
    p_member_user_id: input.memberUserId.toLowerCase(),
    p_expected_version: input.expectedVersion,
    p_request_id: input.requestId.toLowerCase(),
  }, (value): value is { member_user_id: string; role: string; status: string; version: number } =>
    Boolean(value && typeof value === "object"
      && (value as { member_user_id?: unknown }).member_user_id === input.memberUserId.toLowerCase()
      && (value as { status?: unknown }).status === "revoked" && hasVersion(value)));
}

export function brandTeamErrorMessage(error: unknown): string {
  const code = error instanceof BrandTeamError ? error.code : "unavailable";
  switch (code) {
    case "auth_required": return "Sign in to manage this Brand workspace.";
    case "owner_required": return "Only an active workspace owner can manage team access.";
    case "account_role_conflict": return "This Cosign account is set up as a Creator or staff account and can’t join a Brand workspace.";
    case "email_mismatch": return "Sign in with the verified email address that received this invitation.";
    case "already_a_member": return "This account already has access to this workspace.";
    case "delivery_failed": return "The invitation email could not be delivered. The invite was not sent; try sending it again.";
    case "version_changed": return "Team access changed since you opened this page. Refresh and try again.";
    case "last_owner": return "This workspace needs at least one active owner.";
    case "primary_owner": return "Transfer workspace ownership before changing the primary owner’s role.";
    case "request_conflict": return "This action could not be confirmed. Refresh the team list before trying again.";
    case "invalid_request": return "Check the email address and try again.";
    default: return "Team access is temporarily unavailable. Refresh the page and try again.";
  }
}
