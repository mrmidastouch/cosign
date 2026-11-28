import type { SupabaseClient } from "@supabase/supabase-js";
import { isOrderedMessagePage } from "../message-page-order.ts";
import type { Database } from "./database.types";

export type CircleFocus = "shop" | "ugc" | "meta" | "all" | "other";
export type CircleVisibility = "public" | "private";
export type CircleRole = "owner" | "moderator" | "member";
export type CircleChannelKind = "main" | "announcements" | "custom";

export type CreatorCircleAccess = {
  milestones_completed: number;
  milestones_total: number;
  join_unlocked: boolean;
  create_unlocked: boolean;
  private_create_unlocked?: boolean;
  configuration_available: boolean;
};
export type CreatorCircle = {
  circle_id: string;
  name: string;
  focus: CircleFocus;
  other_focus: string | null;
  purpose: string;
  visibility: CircleVisibility;
  invite_policy: "managers_only" | "members";
  member_count: number;
  my_state: "member" | "invited" | "requested" | null;
  my_role: CircleRole | null;
  can_join: boolean;
};
export type CreatorCircleInvite = {
  invitation_id: string;
  circle_id: string;
  circle_name: string;
  focus: CircleFocus;
  purpose: string;
  inviter_handle: string;
  created_at: string;
};
export type JoinedCreatorCircle = CreatorCircle & { state: "active" | "closed"; joined_at: string };
export type JoinedCircleCursor = Pick<JoinedCreatorCircle, "joined_at" | "circle_id">;
export type CreatorCircleRoom = {
  circle_id: string;
  name: string;
  focus: CircleFocus;
  other_focus: string | null;
  purpose: string;
  visibility: CircleVisibility;
  invite_policy: "managers_only" | "members";
  state: "active" | "closed";
  owner_profile_id: string;
  owner_handle: string;
  owner_display_name: string;
  member_count: number;
};
export type CreatorCircleMember = {
  profile_id: string;
  handle: string;
  display_name: string;
  avatar_path: string | null;
  role: CircleRole;
  joined_at: string | null;
};
export type CreatorCircleChannel = {
  channel_id: string;
  name: string;
  kind: CircleChannelKind;
  state: "active" | "archived";
};
export type CreatorCircleMessage = {
  message_id: string;
  profile_id: string;
  handle: string;
  display_name: string;
  avatar_path: string | null;
  body: string;
  sent_at: string;
  version: number;
  is_redacted: boolean;
};
export type CreatorCircleMessageCursor = { sentAt: string; messageId: string };
export type CreatorCircleMessagePage = {
  messages: CreatorCircleMessage[];
  nextCursor: CreatorCircleMessageCursor | null;
};

type CircleFunctions = {
  get_my_creator_circle_access: {
    Args: Record<PropertyKey, never>;
    Returns: Array<CreatorCircleAccess>;
  };
  list_my_creator_circles: {
    Args: { p_limit?: number };
    Returns: Array<CreatorCircle>;
  };
  search_creator_circles: {
    Args: { p_query: string; p_limit: number };
    Returns: Array<CreatorCircle>;
  };
  list_my_joined_creator_circle_page: {
    Args: { p_before_at: string | null; p_before_id: string | null; p_limit: number };
    Returns: Array<JoinedCreatorCircle>;
  };
  list_my_creator_circle_invitations: {
    Args: Record<PropertyKey, never>;
    Returns: Array<CreatorCircleInvite>;
  };
  create_creator_circle: {
    Args: {
      p_name: string; p_focus: string; p_other_focus: string | null; p_purpose: string;
      p_visibility: string; p_invite_policy: string; p_request_id: string;
    };
    Returns: string;
  };
  join_creator_circle: {
    Args: { p_circle_id: string; p_request_id: string };
    Returns: Array<{ circle_id: string; membership_state: string; membership_version: number }>;
  };
  invite_creator_to_circle: {
    Args: { p_circle_id: string; p_target_profile_id: string; p_request_id: string };
    Returns: string;
  };
  respond_to_creator_circle_invitation: {
    Args: { p_invitation_id: string; p_action: string; p_request_id: string };
    Returns: Array<{ circle_id: string; membership_state: string; membership_version: number }>;
  };
  leave_creator_circle: {
    Args: { p_circle_id: string; p_request_id: string };
    Returns: number;
  };
  transfer_creator_circle_ownership: {
    Args: { p_circle_id: string; p_target_profile_id: string; p_request_id: string };
    Returns: number;
  };
  set_creator_circle_moderator: {
    Args: {
      p_circle_id: string; p_target_profile_id: string;
      p_make_moderator: boolean; p_request_id: string;
    };
    Returns: number;
  };
  remove_creator_circle_member: {
    Args: { p_circle_id: string; p_target_profile_id: string; p_request_id: string };
    Returns: number;
  };
  close_creator_circle: {
    Args: { p_circle_id: string; p_request_id: string };
    Returns: number;
  };
  get_creator_circle_room: {
    Args: { p_circle_id: string };
    Returns: Array<CreatorCircleRoom>;
  };
  list_creator_circle_members: {
    Args: { p_circle_id: string; p_limit?: number };
    Returns: Array<CreatorCircleMember>;
  };
  list_creator_circle_channels: {
    Args: { p_circle_id: string };
    Returns: Array<CreatorCircleChannel>;
  };
  create_creator_circle_channel: {
    Args: { p_circle_id: string; p_name: string; p_request_id: string };
    Returns: string;
  };
  archive_creator_circle_channel: {
    Args: { p_circle_id: string; p_channel_id: string; p_request_id: string };
    Returns: boolean;
  };
  list_creator_circle_messages: {
    Args: {
      p_circle_id: string; p_channel_id: string; p_before_at?: string | null;
      p_before_id?: string | null; p_limit?: number;
    };
    Returns: Array<CreatorCircleMessage>;
  };
  send_creator_circle_message: {
    Args: {
      p_circle_id: string; p_channel_id: string; p_body: string; p_request_id: string;
    };
    Returns: Array<{ message_id: string; sent_at: string }>;
  };
  redact_creator_circle_message: {
    Args: {
      p_circle_id: string; p_message_id: string; p_reason: string; p_request_id: string;
    };
    Returns: number;
  };
  report_creator_circle: {
    Args: {
      p_circle_id: string; p_target_profile_id: string | null;
      p_message_id: string | null; p_category: string; p_details: string;
      p_request_id: string;
    };
    Returns: string;
  };
};
type CircleDatabase = Omit<Database, "public"> & {
  public: Omit<Database["public"], "Functions"> & { Functions: CircleFunctions };
};

const uuid = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;
const focuses = new Set<CircleFocus>(["shop", "ugc", "meta", "all", "other"]);
const roles = new Set<CircleRole>(["owner", "moderator", "member"]);
const channelKinds = new Set<CircleChannelKind>(["main", "announcements", "custom"]);
const reportCategories = new Set(["harassment", "spam", "impersonation", "unsafe_content", "other"]);
const definitiveCodes = new Set(["22023", "23505", "23514", "42501", "54000", "P0001", "28000"]);

function rpcClient(client: SupabaseClient<Database>) {
  return client as unknown as SupabaseClient<CircleDatabase>;
}
function validTime(value: unknown): value is string {
  return typeof value === "string" && Number.isFinite(Date.parse(value));
}
function failIfInvalid(condition: boolean, message: string): void {
  if (condition) throw new Error(message);
}

export async function getCreatorCircleAccess(
  client: SupabaseClient<Database>,
): Promise<CreatorCircleAccess> {
  const { data, error } = await rpcClient(client).rpc("get_my_creator_circle_access");
  if (error) throw error;
  const row = data?.[0];
  failIfInvalid(!row || !Number.isInteger(row.milestones_completed)
    || !Number.isInteger(row.milestones_total) || row.milestones_completed < 0
    || row.milestones_total < 0 || row.milestones_completed > row.milestones_total
    || typeof row.join_unlocked !== "boolean" || typeof row.create_unlocked !== "boolean"
    || (row.private_create_unlocked !== undefined && typeof row.private_create_unlocked !== "boolean")
    || (row.private_create_unlocked === true && !row.create_unlocked)
    || typeof row.configuration_available !== "boolean"
    || row.configuration_available !== (row.milestones_total > 0),
  "Circle rank access was not confirmed by the server.");
  return row;
}

export async function listCreatorCircles(
  client: SupabaseClient<Database>,
): Promise<CreatorCircle[]> {
  const { data, error } = await rpcClient(client).rpc("list_my_creator_circles", { p_limit: 100 });
  if (error) throw error;
  return validateCircleDirectory(data, 100);
}

export function validCircleSearch(query: string) {
  const value = query.trim();
  const length = [...value].length;
  return length >= 2 && length <= 48 && !/\p{Cc}/u.test(value);
}

export async function searchPublicCreatorCircles(client: SupabaseClient<Database>, query: string) {
  if (!validCircleSearch(query)) throw new Error("Enter a Circle name between 2 and 48 characters.");
  const { data, error } = await rpcClient(client).rpc("search_creator_circles", { p_query: query.trim(), p_limit: 50 });
  if (error) throw error;
  return validateCircleDirectory(data, 50, true);
}

export async function listJoinedCreatorCircles(client: SupabaseClient<Database>, before?: JoinedCircleCursor) {
  const limit = 20;
  const { data, error } = await rpcClient(client).rpc("list_my_joined_creator_circle_page", {
    p_before_at: before?.joined_at ?? null, p_before_id: before?.circle_id ?? null, p_limit: limit + 1,
  });
  if (error) throw error;
  const results = validateCircleDirectory(data, limit + 1);
  if (results.some((circle) => circle.my_state !== "member" || !circle.my_role || circle.can_join
    || !["active", "closed"].includes(circle.state) || !Number.isFinite(Date.parse(circle.joined_at)))) {
    throw new Error("Joined Circles were not confirmed by the server.");
  }
  const rows = results.slice(0, limit);
  const last = rows.at(-1);
  return {
    rows,
    next: results.length > limit && last ? { joined_at: last.joined_at, circle_id: last.circle_id } : null,
  };
}

function validateCircleDirectory<T extends CreatorCircle>(data: T[] | null, limit: number, publicOnly = false): T[] {
  if (!Array.isArray(data) || data.length > limit || data.some((row) =>
    !uuid.test(row.circle_id) || typeof row.name !== "string" || !focuses.has(row.focus)
    || (row.other_focus !== null && typeof row.other_focus !== "string")
    || typeof row.purpose !== "string" || !["public", "private"].includes(row.visibility)
    || !["managers_only", "members"].includes(row.invite_policy)
    || !Number.isInteger(row.member_count) || row.member_count < 1
    || (row.my_state !== null && !["member", "invited", "requested"].includes(row.my_state))
    || (row.my_role !== null && !roles.has(row.my_role))
    || typeof row.can_join !== "boolean"
    || (row.visibility === "private" && (publicOnly || row.can_join)))) {
    throw new Error("Circle directory was not confirmed by the server.");
  }
  return data;
}

export async function listCreatorCircleInvitations(
  client: SupabaseClient<Database>,
): Promise<CreatorCircleInvite[]> {
  const { data, error } = await rpcClient(client).rpc("list_my_creator_circle_invitations");
  if (error) throw error;
  if (!Array.isArray(data) || data.length > 50 || data.some((row) =>
    !uuid.test(row.invitation_id) || !uuid.test(row.circle_id)
    || typeof row.circle_name !== "string" || !focuses.has(row.focus)
    || typeof row.purpose !== "string" || typeof row.inviter_handle !== "string"
    || !validTime(row.created_at))) {
    throw new Error("Circle invitations were not confirmed by the server.");
  }
  return data;
}

export async function getCreatorCircleRoom(
  client: SupabaseClient<Database>, circleId: string,
): Promise<CreatorCircleRoom> {
  if (!uuid.test(circleId)) throw new Error("Invalid circle.");
  const { data, error } = await rpcClient(client).rpc("get_creator_circle_room", {
    p_circle_id: circleId.toLowerCase(),
  });
  if (error) throw error;
  const row = data?.[0];
  if (!row || !uuid.test(row.circle_id) || row.circle_id !== circleId.toLowerCase()
      || typeof row.name !== "string" || !focuses.has(row.focus)
      || (row.other_focus !== null && typeof row.other_focus !== "string")
      || typeof row.purpose !== "string" || !["public", "private"].includes(row.visibility)
      || !["managers_only", "members"].includes(row.invite_policy)
      || !["active", "closed"].includes(row.state)
      || !uuid.test(row.owner_profile_id) || typeof row.owner_handle !== "string"
      || typeof row.owner_display_name !== "string" || !Number.isInteger(row.member_count)
      || row.member_count < 1) {
    throw new Error("Circle room was not confirmed by the server.");
  }
  return row;
}

export async function listCreatorCircleMembers(
  client: SupabaseClient<Database>, circleId: string,
): Promise<CreatorCircleMember[]> {
  if (!uuid.test(circleId)) throw new Error("Invalid circle.");
  const { data, error } = await rpcClient(client).rpc("list_creator_circle_members", {
    p_circle_id: circleId.toLowerCase(), p_limit: 500,
  });
  if (error) throw error;
  if (!Array.isArray(data) || data.length > 500 || data.some((row) =>
    !uuid.test(row.profile_id) || typeof row.handle !== "string"
    || typeof row.display_name !== "string"
    || (row.avatar_path !== null && typeof row.avatar_path !== "string")
    || !roles.has(row.role) || (row.joined_at !== null && !validTime(row.joined_at)))) {
    throw new Error("Circle members were not confirmed by the server.");
  }
  return data;
}

export async function listCreatorCircleChannels(
  client: SupabaseClient<Database>, circleId: string,
): Promise<CreatorCircleChannel[]> {
  if (!uuid.test(circleId)) throw new Error("Invalid circle.");
  const { data, error } = await rpcClient(client).rpc("list_creator_circle_channels", {
    p_circle_id: circleId.toLowerCase(),
  });
  if (error) throw error;
  if (!Array.isArray(data) || data.length > 20 || data.some((row) =>
    !uuid.test(row.channel_id) || typeof row.name !== "string"
    || !channelKinds.has(row.kind) || !["active", "archived"].includes(row.state))) {
    throw new Error("Circle channels were not confirmed by the server.");
  }
  return data;
}

export async function listCreatorCircleMessages(
  client: SupabaseClient<Database>, circleId: string, channelId: string,
  before?: CreatorCircleMessageCursor,
): Promise<CreatorCircleMessagePage> {
  if (!uuid.test(circleId) || !uuid.test(channelId)
      || (before !== undefined && (!uuid.test(before.messageId) || !validTime(before.sentAt)))) {
    throw new Error("Invalid circle channel history cursor.");
  }
  const { data, error } = await rpcClient(client).rpc("list_creator_circle_messages", {
    p_circle_id: circleId.toLowerCase(), p_channel_id: channelId.toLowerCase(),
    p_before_at: before?.sentAt ?? null, p_before_id: before?.messageId.toLowerCase() ?? null,
    p_limit: 50,
  });
  if (error) throw error;
  if (!Array.isArray(data) || data.length > 50 || data.some((row) =>
    !uuid.test(row.message_id) || !uuid.test(row.profile_id)
    || typeof row.handle !== "string" || typeof row.display_name !== "string"
    || (row.avatar_path !== null && typeof row.avatar_path !== "string")
    || typeof row.body !== "string" || row.body.length > 1200 || !validTime(row.sent_at)
    || !Number.isInteger(row.version) || row.version < 1
    || typeof row.is_redacted !== "boolean"
    || (row.is_redacted && row.body !== "[Message removed]"))) {
    throw new Error("Circle messages were not confirmed by the server.");
  }
  if (!isOrderedMessagePage(data, before ?? null)) {
    throw new Error("Circle messages were not confirmed by the server.");
  }
  const nextCursor = data.length === 50 ? {
    sentAt: data[data.length - 1].sent_at,
    messageId: data[data.length - 1].message_id,
  } : null;
  return { messages: data, nextCursor };
}

export type CreatorCircleCommand =
  | { operation: "create"; name: string; focus: CircleFocus; otherFocus: string | null;
      purpose: string; visibility: CircleVisibility; invitePolicy: "managers_only" | "members" }
  | { operation: "join"; circleId: string }
  | { operation: "invite"; circleId: string; profileId: string }
  | { operation: "respond_invite"; invitationId: string; action: "accept" | "decline" }
  | { operation: "leave" | "close"; circleId: string }
  | { operation: "transfer_owner" | "remove_member"; circleId: string; profileId: string }
  | { operation: "moderator"; circleId: string; profileId: string; makeModerator: boolean }
  | { operation: "create_channel"; circleId: string; name: string }
  | { operation: "archive_channel"; circleId: string; channelId: string }
  | { operation: "send_message"; circleId: string; channelId: string; body: string }
  | { operation: "redact_message"; circleId: string; messageId: string; reason: string }
  | { operation: "report"; circleId: string; profileId: string | null; messageId: string | null;
      category: string; details: string };
type CircleAttempt = CreatorCircleCommand & { requestId: string };
export type CreatorCircleResult = {
  circleId?: string; invitationId?: string; channelId?: string; messageId?: string;
  membershipState?: string; version?: number; reportId?: string;
};

function validateCommand(command: CreatorCircleCommand): void {
  const validCircle = "circleId" in command && uuid.test(command.circleId);
  if (command.operation !== "create" && command.operation !== "respond_invite"
      && !validCircle) throw new Error("Invalid circle.");
  if (command.operation === "create") {
    if (command.name !== command.name.trim() || command.name.length < 3 || command.name.length > 48
        || !focuses.has(command.focus) || command.purpose !== command.purpose.trim()
        || command.purpose.length < 1 || command.purpose.length > 240
        || (command.focus === "other" && (!command.otherFocus
          || command.otherFocus !== command.otherFocus.trim()
          || command.otherFocus.length < 2 || command.otherFocus.length > 60))
        || (command.focus !== "other" && command.otherFocus !== null)) {
      throw new Error("Check the circle name, focus, and purpose.");
    }
    return;
  }
  if (command.operation === "invite" || command.operation === "transfer_owner"
      || command.operation === "remove_member" || command.operation === "moderator") {
    if (!uuid.test(command.profileId)) throw new Error("Choose a valid Creator profile.");
  }
  if (command.operation === "respond_invite" && !uuid.test(command.invitationId)) {
    throw new Error("Invalid Circle invitation.");
  }
  if (command.operation === "create_channel"
      && (command.name !== command.name.trim() || command.name.length < 2 || command.name.length > 32)) {
    throw new Error("Channel names must be between 2 and 32 characters.");
  }
  if (command.operation === "archive_channel" && !uuid.test(command.channelId)) {
    throw new Error("Invalid circle channel.");
  }
  if (command.operation === "send_message"
      && (command.body !== command.body.trim() || command.body.length < 1 || command.body.length > 1200
        || /[\x00-\x1f\x7f]/.test(command.body))) {
    throw new Error("Messages must be between 1 and 1,200 characters.");
  }
  if (command.operation === "redact_message"
      && (!uuid.test(command.messageId) || command.reason.length < 1 || command.reason.length > 120)) {
    throw new Error("Check the message removal reason.");
  }
  if (command.operation === "report"
      && (!reportCategories.has(command.category) || command.details !== command.details.trim()
        || command.details.length < 1 || command.details.length > 1200
        || (command.profileId !== null && !uuid.test(command.profileId))
        || (command.messageId !== null && !uuid.test(command.messageId))
        || (command.profileId !== null && command.messageId !== null))) {
    throw new Error("Check the private report details.");
  }
}

async function performCommand(
  client: SupabaseClient<Database>, attempt: CircleAttempt,
): Promise<CreatorCircleResult> {
  const rpc = rpcClient(client);
  const req = attempt.requestId;
  if (attempt.operation === "create") {
    const { data, error } = await rpc.rpc("create_creator_circle", {
      p_name: attempt.name, p_focus: attempt.focus, p_other_focus: attempt.otherFocus,
      p_purpose: attempt.purpose, p_visibility: attempt.visibility,
      p_invite_policy: attempt.invitePolicy, p_request_id: req,
    });
    if (error) throw error;
    if (typeof data !== "string" || !uuid.test(data)) throw new Error("Circle creation was not confirmed.");
    return { circleId: data };
  }
  if (attempt.operation === "join") {
    const { data, error } = await rpc.rpc("join_creator_circle", {
      p_circle_id: attempt.circleId.toLowerCase(), p_request_id: req,
    });
    if (error) throw error;
    const row = data?.[0];
    if (!row || !uuid.test(row.circle_id) || !["member", "requested"].includes(row.membership_state)
        || !Number.isInteger(row.membership_version) || row.membership_version < 1) {
      throw new Error("Circle access was not confirmed.");
    }
    return { circleId: row.circle_id, membershipState: row.membership_state, version: row.membership_version };
  }
  if (attempt.operation === "invite") {
    const { data, error } = await rpc.rpc("invite_creator_to_circle", {
      p_circle_id: attempt.circleId.toLowerCase(), p_target_profile_id: attempt.profileId.toLowerCase(),
      p_request_id: req,
    });
    if (error) throw error;
    if (typeof data !== "string" || !uuid.test(data)) throw new Error("Circle invitation was not confirmed.");
    return { invitationId: data };
  }
  if (attempt.operation === "respond_invite") {
    const { data, error } = await rpc.rpc("respond_to_creator_circle_invitation", {
      p_invitation_id: attempt.invitationId.toLowerCase(), p_action: attempt.action, p_request_id: req,
    });
    if (error) throw error;
    const row = data?.[0];
    if (!row || !uuid.test(row.circle_id) || !["member", "left"].includes(row.membership_state)
        || !Number.isInteger(row.membership_version) || row.membership_version < 1) {
      throw new Error("Circle invitation response was not confirmed.");
    }
    return { circleId: row.circle_id, membershipState: row.membership_state, version: row.membership_version };
  }
  if (attempt.operation === "leave" || attempt.operation === "close") {
    const { data, error } = attempt.operation === "leave"
      ? await rpc.rpc("leave_creator_circle", { p_circle_id: attempt.circleId.toLowerCase(), p_request_id: req })
      : await rpc.rpc("close_creator_circle", { p_circle_id: attempt.circleId.toLowerCase(), p_request_id: req });
    if (error) throw error;
    if (!Number.isInteger(data) || data < 1) throw new Error("Circle change was not confirmed.");
    return { circleId: attempt.circleId, version: data };
  }
  if (attempt.operation === "transfer_owner" || attempt.operation === "remove_member") {
    const { data, error } = attempt.operation === "transfer_owner"
      ? await rpc.rpc("transfer_creator_circle_ownership", {
        p_circle_id: attempt.circleId.toLowerCase(), p_target_profile_id: attempt.profileId.toLowerCase(),
        p_request_id: req,
      })
      : await rpc.rpc("remove_creator_circle_member", {
        p_circle_id: attempt.circleId.toLowerCase(), p_target_profile_id: attempt.profileId.toLowerCase(),
        p_request_id: req,
      });
    if (error) throw error;
    if (!Number.isInteger(data) || data < 1) throw new Error("Circle membership change was not confirmed.");
    return { circleId: attempt.circleId, version: data };
  }
  if (attempt.operation === "moderator") {
    const { data, error } = await rpc.rpc("set_creator_circle_moderator", {
      p_circle_id: attempt.circleId.toLowerCase(), p_target_profile_id: attempt.profileId.toLowerCase(),
      p_make_moderator: attempt.makeModerator, p_request_id: req,
    });
    if (error) throw error;
    if (!Number.isInteger(data) || data < 1) throw new Error("Moderator change was not confirmed.");
    return { circleId: attempt.circleId, version: data };
  }
  if (attempt.operation === "create_channel") {
    const { data, error } = await rpc.rpc("create_creator_circle_channel", {
      p_circle_id: attempt.circleId.toLowerCase(), p_name: attempt.name, p_request_id: req,
    });
    if (error) throw error;
    if (typeof data !== "string" || !uuid.test(data)) throw new Error("Circle channel was not confirmed.");
    return { channelId: data };
  }
  if (attempt.operation === "archive_channel") {
    const { data, error } = await rpc.rpc("archive_creator_circle_channel", {
      p_circle_id: attempt.circleId.toLowerCase(), p_channel_id: attempt.channelId.toLowerCase(),
      p_request_id: req,
    });
    if (error) throw error;
    if (data !== true) throw new Error("Circle channel archive was not confirmed.");
    return { circleId: attempt.circleId };
  }
  if (attempt.operation === "send_message") {
    const { data, error } = await rpc.rpc("send_creator_circle_message", {
      p_circle_id: attempt.circleId.toLowerCase(), p_channel_id: attempt.channelId.toLowerCase(),
      p_body: attempt.body, p_request_id: req,
    });
    if (error) throw error;
    const row = data?.[0];
    if (!row || !uuid.test(row.message_id) || !validTime(row.sent_at)) {
      throw new Error("Circle message was not confirmed.");
    }
    return { messageId: row.message_id };
  }
  if (attempt.operation === "redact_message") {
    const { data, error } = await rpc.rpc("redact_creator_circle_message", {
      p_circle_id: attempt.circleId.toLowerCase(), p_message_id: attempt.messageId.toLowerCase(),
      p_reason: attempt.reason, p_request_id: req,
    });
    if (error) throw error;
    if (!Number.isInteger(data) || data < 1) throw new Error("Message removal was not confirmed.");
    return { circleId: attempt.circleId, version: data };
  }
  if (attempt.operation === "report") {
    const { data, error } = await rpc.rpc("report_creator_circle", {
      p_circle_id: attempt.circleId.toLowerCase(),
      p_target_profile_id: attempt.profileId?.toLowerCase() ?? null,
      p_message_id: attempt.messageId?.toLowerCase() ?? null,
      p_category: attempt.category, p_details: attempt.details, p_request_id: req,
    });
    if (error) throw error;
    if (typeof data !== "string" || !uuid.test(data)) throw new Error("Private report was not confirmed.");
    return { reportId: data };
  }
  throw new Error("Unsupported Circle action.");
}

export class CreatorCircleActionSession {
  private pending: CircleAttempt | null = null;
  private sending = false;
  private readonly client: SupabaseClient<Database>;
  private readonly makeRequestId: () => string;

  constructor(client: SupabaseClient<Database>, makeRequestId = () => crypto.randomUUID()) {
    this.client = client;
    this.makeRequestId = makeRequestId;
  }

  get hasPendingResult(): boolean { return this.pending !== null; }

  async run(command: CreatorCircleCommand): Promise<CreatorCircleResult> {
    if (this.pending || this.sending) throw new Error("Retry or resolve the previous Circle action first.");
    validateCommand(command);
    const requestId = this.makeRequestId();
    if (!uuid.test(requestId)) throw new Error("A valid request ID is unavailable.");
    this.pending = { ...command, requestId } as CircleAttempt;
    return this.dispatch();
  }

  async retryPending(): Promise<CreatorCircleResult> {
    if (!this.pending) throw new Error("There is no Circle action to retry.");
    if (this.sending) throw new Error("A Circle action is already in progress.");
    return this.dispatch();
  }

  private async dispatch(): Promise<CreatorCircleResult> {
    const attempt = this.pending;
    if (!attempt) throw new Error("There is no Circle action to send.");
    this.sending = true;
    try {
      const result = await performCommand(this.client, attempt);
      this.pending = null;
      return result;
    } catch (error) {
      if (typeof error === "object" && error !== null && "code" in error
          && typeof error.code === "string" && definitiveCodes.has(error.code)) {
        this.pending = null;
      }
      throw error;
    } finally {
      this.sending = false;
    }
  }
}
