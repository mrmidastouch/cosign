import type { SupabaseClient } from "@supabase/supabase-js";
import type { Database } from "./database.types";

export type NotificationRole = "creator" | "brand";
export type NotificationEvent =
  | "private_message" | "campaign_announcement"
  | "campaign_room_message" | "application_accepted" | "new_application"
  | "deliverable_submitted" | "revision_requested" | "deliverable_approved"
  | "creator_friend_message" | "circle_invite";
export type InAppNotification = {
  notification_id: string;
  event_type: NotificationEvent;
  source_message_id: string;
  campaign_id: string | null;
  deal_id: string | null;
  target_path: string;
  created_at: string;
  read_at: string | null;
};
export type NotificationCursor = { createdAt: string; notificationId: string };
export type NotificationPage = {
  notifications: InAppNotification[];
  nextCursor: NotificationCursor | null;
};

type PendingDatabase = Omit<Database, "public"> & {
  public: Omit<Database["public"], "Functions"> & {
    Functions: Omit<Database["public"]["Functions"], "list_my_in_app_notifications_for_role" | "count_my_unread_in_app_notifications_for_role" | "mark_my_in_app_notification_read"> & {
      list_my_in_app_notifications_for_role: {
        Args: {
          p_role: NotificationRole;
          p_before_at?: string | null;
          p_before_id?: string | null;
          p_limit?: number;
        };
        Returns: InAppNotification[];
      };
      count_my_unread_in_app_notifications_for_role: {
        Args: { p_role: NotificationRole };
        Returns: number;
      };
      mark_my_in_app_notification_read: {
        Args: { p_notification_id: string };
        Returns: string;
      };
    };
  };
};

const uuid = "[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}";
const uuidPattern = new RegExp(`^${uuid}$`, "i");
const creatorPrivatePath = new RegExp(`^/deals/(${uuid})/messages$`, "i");
const creatorRoomPath = new RegExp(`^/deals/(${uuid})/room$`, "i");
const creatorFriendMessagePath = new RegExp(
  `^/app/creator/community/friends/(${uuid})/messages$`, "i"
);
const creatorCircleInvitePath = new RegExp(
  `^/app/creator/community\\?circleInvite=(${uuid})$`, "i"
);
const brandPrivatePath = new RegExp(
  `^/brand/inbox/(${uuid})\\?workspace=${uuid}$`, "i"
);
const brandRoomPath = new RegExp(
  `^/brand/inbox/room/(${uuid})\\?workspace=${uuid}$`, "i"
);
const brandApplicantPath = new RegExp(
  `^/brand/campaigns/(${uuid})/applicants/(${uuid})\\?workspace=${uuid}$`, "i"
);
const creatorDeliverablePath = new RegExp(
  `^/deals/(${uuid})#deliverable-(${uuid})$`, "i"
);
const brandDeliverablePath = new RegExp(
  `^/brand/inbox/(${uuid})\\?workspace=${uuid}#deliverable-(${uuid})$`, "i"
);
const events = new Set<NotificationEvent>([
  "private_message", "campaign_announcement", "campaign_room_message",
  "application_accepted", "new_application", "deliverable_submitted",
  "revision_requested", "deliverable_approved", "creator_friend_message",
  "circle_invite",
]);

export function safeNotificationPath(path: string, role: NotificationRole): boolean {
  return role === "creator"
    ? creatorPrivatePath.test(path) || creatorRoomPath.test(path)
      || creatorDeliverablePath.test(path) || creatorFriendMessagePath.test(path)
      || creatorCircleInvitePath.test(path)
    : brandPrivatePath.test(path) || brandRoomPath.test(path)
      || brandApplicantPath.test(path) || brandDeliverablePath.test(path);
}

function matchesNotificationTarget(row: InAppNotification, role: NotificationRole): boolean {
  const path = row.target_path;
  if (row.event_type === "creator_friend_message") {
    return role === "creator" && creatorFriendMessagePath.test(path)
      && row.campaign_id === null && row.deal_id === null;
  }
  if (row.event_type === "circle_invite") {
    const match = role === "creator" ? creatorCircleInvitePath.exec(path) : null;
    return match !== null && row.campaign_id === null && row.deal_id === null
      && match[1].toLowerCase() === row.source_message_id.toLowerCase();
  }
  if (row.event_type === "deliverable_submitted"
      || row.event_type === "revision_requested"
      || row.event_type === "deliverable_approved") {
    const allowedRole = row.event_type === "deliverable_submitted" ? "brand" : "creator";
    const match = role === "creator"
      ? creatorDeliverablePath.exec(path) : brandDeliverablePath.exec(path);
    return role === allowedRole && match !== null && row.deal_id !== null
      && match[1].toLowerCase() === row.deal_id.toLowerCase();
  }
  if (row.event_type === "new_application") {
    const match = role === "brand" ? brandApplicantPath.exec(path) : null;
    return match !== null && row.deal_id === null && row.campaign_id !== null
      && match[1].toLowerCase() === row.campaign_id.toLowerCase()
      && match[2].toLowerCase() === row.source_message_id.toLowerCase();
  }
  if (row.event_type === "application_accepted") {
    const match = role === "creator" ? creatorRoomPath.exec(path) : null;
    return match !== null && row.deal_id !== null
      && row.source_message_id.toLowerCase() === row.deal_id.toLowerCase()
      && match[1].toLowerCase() === row.deal_id.toLowerCase();
  }
  if (row.event_type === "private_message") {
    const match = role === "creator"
      ? creatorPrivatePath.exec(path) : brandPrivatePath.exec(path);
    return match !== null && row.deal_id !== null
      && match[1].toLowerCase() === row.deal_id.toLowerCase();
  }
  const match = role === "creator"
    ? creatorRoomPath.exec(path) : brandRoomPath.exec(path);
  return match !== null && (role === "creator"
    ? row.deal_id !== null && match[1].toLowerCase() === row.deal_id.toLowerCase()
    : row.campaign_id !== null
      && match[1].toLowerCase() === row.campaign_id.toLowerCase());
}

// Migrations thirty-one/two are hosted. The RPC hides revoked Brand rows and
// rechecks each Creator's accepted deal before returning an exact target.
export async function listMyNotificationPage(
  client: SupabaseClient<Database>, role: NotificationRole,
  options: { before?: NotificationCursor | null; limit?: number } = {},
): Promise<NotificationPage> {
  const before = options.before ?? null;
  const limit = options.limit ?? 20;
  if (!Number.isInteger(limit) || limit < 1 || limit > 49
      || (before !== null && (!uuidPattern.test(before.notificationId)
        || !Number.isFinite(Date.parse(before.createdAt))))) {
    throw new Error("Invalid notification page request.");
  }
  const pendingClient = client as unknown as SupabaseClient<PendingDatabase>;
  const { data, error } = await pendingClient.rpc("list_my_in_app_notifications_for_role", {
    p_role: role,
    p_before_at: before?.createdAt ?? null,
    p_before_id: before?.notificationId.toLowerCase() ?? null,
    p_limit: limit + 1,
  });
  if (error) throw error;
  if (!Array.isArray(data) || data.length > limit + 1 || data.some((row) =>
    !uuidPattern.test(row.notification_id)
    || !uuidPattern.test(row.source_message_id)
    || (row.campaign_id !== null && !uuidPattern.test(row.campaign_id))
    || (row.campaign_id === null
      && row.event_type !== "creator_friend_message"
      && row.event_type !== "circle_invite")
    || (row.deal_id !== null && !uuidPattern.test(row.deal_id))
    || !events.has(row.event_type)
    || !safeNotificationPath(row.target_path, role)
    || !matchesNotificationTarget(row, role)
    || !Number.isFinite(Date.parse(row.created_at))
    || (row.read_at !== null && !Number.isFinite(Date.parse(row.read_at))))) {
    throw new Error("Notifications were not confirmed by the server.");
  }
  const notifications = data.slice(0, limit);
  const last = notifications.at(-1);
  return {
    notifications,
    nextCursor: data.length > limit && last
      ? { createdAt: last.created_at, notificationId: last.notification_id }
      : null,
  };
}

export async function countMyUnreadNotifications(
  client: SupabaseClient<Database>, role: NotificationRole,
): Promise<number> {
  const pendingClient = client as unknown as SupabaseClient<PendingDatabase>;
  const { data, error } = await pendingClient.rpc(
    "count_my_unread_in_app_notifications_for_role",
    { p_role: role },
  );
  if (error) throw error;
  if (!Number.isSafeInteger(data) || data < 0) {
    throw new Error("Unread count was not confirmed by the server.");
  }
  return data;
}

export async function markMyNotificationRead(
  client: SupabaseClient<Database>, notificationId: string,
): Promise<string> {
  if (!uuidPattern.test(notificationId)) {
    throw new Error("Invalid notification ID.");
  }
  const pendingClient = client as unknown as SupabaseClient<PendingDatabase>;
  const { data, error } = await pendingClient.rpc(
    "mark_my_in_app_notification_read",
    { p_notification_id: notificationId.toLowerCase() },
  );
  if (error) throw error;
  if (typeof data !== "string" || !Number.isFinite(Date.parse(data))) {
    throw new Error("Read state was not confirmed by the server.");
  }
  return data;
}
