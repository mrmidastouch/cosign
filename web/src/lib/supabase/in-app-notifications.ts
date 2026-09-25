import type { SupabaseClient } from "@supabase/supabase-js";
import type { Database } from "./database.types";

export type NotificationRole = "creator" | "brand";
export type NotificationEvent =
  | "private_message" | "campaign_announcement"
  | "campaign_room_message" | "application_accepted";
export type InAppNotification = {
  notification_id: string;
  event_type: NotificationEvent;
  source_message_id: string;
  campaign_id: string;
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
    Functions: Database["public"]["Functions"] & {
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
const creatorPath = new RegExp(`^/deals/${uuid}/(?:messages|room)$`, "i");
const brandPath = new RegExp(
  `^/brand/inbox/(?:room/)?${uuid}\\?workspace=${uuid}$`, "i"
);
const events = new Set<NotificationEvent>([
  "private_message", "campaign_announcement", "campaign_room_message",
  "application_accepted",
]);

export function safeNotificationPath(path: string, role: NotificationRole): boolean {
  return role === "creator" ? creatorPath.test(path) : brandPath.test(path);
}

// Migrations thirty-one/two are local-only. The RPC hides revoked Brand rows and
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
    || !uuidPattern.test(row.campaign_id)
    || (row.deal_id !== null && !uuidPattern.test(row.deal_id))
    || !events.has(row.event_type)
    || !safeNotificationPath(row.target_path, role)
    || (row.event_type === "application_accepted" && (
      role !== "creator" || row.source_message_id !== row.deal_id
      || !creatorPath.test(row.target_path)
      || !row.target_path.endsWith("/room")))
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
