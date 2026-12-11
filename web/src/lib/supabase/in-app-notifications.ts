import type { SupabaseClient } from "@supabase/supabase-js";
import type { Database } from "./database.types";
import { withBoardReadTimeout } from "../creator-board-read-timeout.ts";

export type NotificationRole = "creator" | "brand";
export type NotificationEvent =
  | "private_message" | "campaign_announcement"
  | "campaign_room_message" | "application_accepted" | "new_application"
  | "brand_outreach" | "campaign_outreach_response"
  | "contract_withdrawn_prestart"
  | "application_under_review"
  | "application_passed"
  | "application_withdrawn"
  | "completion_submitted"
  | "completion_approved"
  | "completion_disputed" | "dispute_response_received" | "dispute_resolved"
  | "friend_request" | "friend_accepted"
  | "support_ticket_reply"
  | "deliverable_submitted" | "revision_requested" | "deliverable_approved"
  | "creator_friend_message" | "circle_invite" | "contract_for_review"
  | "circle_mention" | "circle_join_request" | "circle_join_approved" | "circle_join_declined"
  | "campaign_post_linked" | "creator_payout_paid" | "creator_payout_failed" | "payment_available"
  | "creator_contract_signed" | "campaign_due_soon" | "campaign_deadline";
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

/**
 * Apply freshly authorized rows while keeping confirmed read timestamps.
 * Notification read state is monotonic: an older in-flight fetch must not
 * make an item unread again after the user has marked it read locally.
 */
export function mergeNotificationPageRows(
  previous: InAppNotification[], refreshed: InAppNotification[],
): InAppNotification[] {
  const previousByID = new Map(previous.map((row) => [row.notification_id, row]));
  return refreshed.map((row) => {
    const prior = previousByID.get(row.notification_id);
    return prior?.read_at && !row.read_at
      ? { ...row, read_at: prior.read_at }
      : row;
  });
}

const uuidPattern = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;

type NotificationListener = {
  onChange: () => void;
  onReconnect?: () => void;
  onSubscribed?: () => void;
  onFriendAccessChange?: () => void;
  hasSubscribed: boolean;
};
type NotificationChannel = ReturnType<SupabaseClient<Database>["channel"]>;
type SharedNotificationChannel = {
  channel: NotificationChannel | null;
  listeners: Set<NotificationListener>;
  connected: boolean;
  generation: number;
  closing: Promise<void> | null;
  retiring: NotificationChannel | null;
  retryTimer: ReturnType<typeof setTimeout> | null;
  removalQueued: boolean;
};
type NotificationChannels = WeakMap<object, Map<string, SharedNotificationChannel>>;
// The browser client is shared across Next chunks, so its channel registry must
// also be shared even if this module is included in more than one chunk.
const notificationRegistryKey = Symbol.for("cosign.notification-channels");
const notificationRegistryHost = globalThis as typeof globalThis & { [key: symbol]: unknown };
const notificationChannels = (notificationRegistryHost[notificationRegistryKey] ??=
  new WeakMap()) as NotificationChannels;

/**
 * Subscribe to owner-scoped notification invalidations. The event carries no
 * notification content; clients must refetch through the owner-authorized RPCs
 * below. RLS on realtime.messages binds this private topic to auth.uid().
 */
export function subscribeToMyNotificationChanges(
  client: SupabaseClient<Database>,
  userId: string,
  onChange: () => void,
  onReconnect?: () => void,
  onSubscribed?: () => void,
  onFriendAccessChange?: () => void,
): () => void {
  if (!uuidPattern.test(userId)) throw new Error("Invalid notification owner.");
  const owner = userId.toLowerCase();
  let owners = notificationChannels.get(client);
  if (!owners) {
    owners = new Map();
    notificationChannels.set(client, owners);
  }
  let entry = owners.get(owner);
  if (!entry) {
    entry = { channel: null, listeners: new Set(), connected: false,
      generation: 0, closing: null, retiring: null, retryTimer: null, removalQueued: false };
    owners.set(owner, entry);
  }
  const shared = entry;
  const listener: NotificationListener = { onChange, onReconnect, onSubscribed, onFriendAccessChange, hasSubscribed: false };
  shared.listeners.add(listener);

  const start = () => {
    if (shared.channel || shared.closing || shared.listeners.size === 0) return;
    if (shared.retiring) {
      removeRetired();
      return;
    }
    const generation = ++shared.generation;
    const channel = client.channel(`user:${owner}:notifications`, { config: { private: true } });
    shared.channel = channel;
    channel.on("broadcast", { event: "creator_friend_access_changed" }, () => {
      if (shared.generation !== generation) return;
      for (const current of shared.listeners) current.onFriendAccessChange?.();
    });
    channel.on("broadcast", { event: "notifications_changed" }, () => {
      if (shared.generation !== generation) return;
      for (const current of shared.listeners) current.onChange();
    });
    channel.subscribe((status) => {
      if (shared.generation !== generation) return;
      if (status !== "SUBSCRIBED") {
        shared.connected = false;
        return;
      }
      shared.connected = true;
      for (const current of shared.listeners) {
        if (current.hasSubscribed) current.onReconnect?.();
        else {
          current.hasSubscribed = true;
          current.onSubscribed?.();
        }
      }
    });
  };
  const removeRetired = () => {
    const channel = shared.retiring;
    if (!channel || shared.closing || shared.retryTimer) return;
    const isGone = () => {
      try { return !client.getChannels().includes(channel); }
      catch { return false; }
    };
    shared.closing = Promise.resolve().then(() => client.removeChannel(channel))
      .then((status) => status === "ok" || isGone(), () => isGone())
      .then((removed) => {
        shared.closing = null;
        if (removed) {
          shared.retiring = null;
          if (shared.listeners.size) start();
          else owners.delete(owner);
        } else if (shared.listeners.size) {
          // A failed leave can leave this topic in the client's registry. Do
          // not subscribe to that retired channel; retry its removal first.
          shared.retryTimer = setTimeout(() => {
            shared.retryTimer = null;
            removeRetired();
          }, 2000);
        }
      });
  };
  if (shared.connected) {
    queueMicrotask(() => {
      if (shared.connected && shared.listeners.has(listener) && !listener.hasSubscribed) {
        listener.hasSubscribed = true;
        listener.onSubscribed?.();
      }
    });
  } else start();

  let active = true;
  return () => {
    if (!active) return;
    active = false;
    shared.listeners.delete(listener);
    if (shared.listeners.size || shared.removalQueued) return;
    if (shared.retryTimer) {
      clearTimeout(shared.retryTimer);
      shared.retryTimer = null;
    }
    shared.removalQueued = true;
    queueMicrotask(() => {
      shared.removalQueued = false;
      if (shared.listeners.size || shared.closing) return;
      const channel = shared.channel;
      shared.channel = null;
      shared.connected = false;
      ++shared.generation;
      if (!channel) {
        if (!shared.retiring) owners.delete(owner);
        return;
      }
      shared.retiring = channel;
      removeRetired();
    });
  };
}

type PendingDatabase = Omit<Database, "public"> & {
  public: Omit<Database["public"], "Functions"> & {
    Functions: Omit<Database["public"]["Functions"], "list_my_in_app_notifications_for_role" | "count_my_unread_in_app_notifications_for_role" | "mark_my_in_app_notification_read" | "mark_my_in_app_notifications_read"> & {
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
      mark_my_in_app_notifications_read: {
        Args: { p_role: NotificationRole; p_notification_ids: string[] };
        Returns: Array<{ notification_id: string; read_at: string }>;
      };
    };
  };
};

const uuid = "[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}";
const creatorPrivatePath = new RegExp(`^/deals/(${uuid})/messages$`, "i");
const creatorDealPath = new RegExp(`^/deals/(${uuid})$`, "i");
const creatorContractPath = new RegExp(`^/deals/(${uuid})#deal-agreement$`, "i");
const brandContractPath = new RegExp(
  `^/brand/contracts\\?workspace=(${uuid})&deal=(${uuid})$`, "i"
);
const creatorRoomPath = new RegExp(`^/deals/(${uuid})/room$`, "i");
const creatorDealsListPath = /^\/deals$/;
const creatorFriendMessagePath = new RegExp(
  `^/app/creator/community/friends/(${uuid})/messages$`, "i"
);
const creatorCircleInvitePath = new RegExp(
  `^/app/creator/community\\?circleInvite=(${uuid})$`, "i"
);
const creatorCommunityPath = "/app/creator/community";
const creatorWalletPath = "/app/creator/office/wallet";
const creatorCirclePath = new RegExp(`^${creatorCommunityPath}\\?circle=(${uuid})$`, "i");
const creatorCircleMentionPath = new RegExp(
  `^${creatorCommunityPath}\\?circle=(${uuid})&channel=(${uuid})&message=(${uuid})$`, "i"
);
const creatorFriendActionPath = new RegExp(
  `^/app/creator/community\\?friendBucket=(incoming|friends)&connection=(${uuid})&event=(${uuid})$`, "i"
);
const creatorApplicationReviewPath = new RegExp(
  `^/board/campaigns/(${uuid})\\?version=([1-9]\\d*)$`, "i"
);
const supportTicketPath = new RegExp(`^/app/support\\?ticket=(${uuid})$`, "i");
const brandPrivatePath = new RegExp(
  `^/brand/inbox/(${uuid})\\?workspace=${uuid}$`, "i"
);
const brandRoomPath = new RegExp(
  `^/brand/inbox/room/(${uuid})\\?workspace=${uuid}$`, "i"
);
const brandApplicantPath = new RegExp(
  `^/brand/campaigns/(${uuid})/applicants/(${uuid})\\?workspace=${uuid}$`, "i"
);
const brandCampaignDeadlinePath = new RegExp(
  `^/brand/campaigns/(${uuid})/applicants\\?workspace=(${uuid})$`, "i"
);
const creatorDeliverablePath = new RegExp(
  `^/deals/(${uuid})#deliverable-(${uuid})$`, "i"
);
const brandDeliverablePath = new RegExp(
  `^/brand/inbox/(${uuid})\\?workspace=${uuid}#deliverable-(${uuid})$`, "i"
);
const events = new Set<NotificationEvent>([
  "private_message", "campaign_announcement", "campaign_room_message",
  "application_accepted", "new_application", "brand_outreach", "campaign_outreach_response", "deliverable_submitted",
  "application_under_review",
  "application_passed",
  "application_withdrawn",
  "completion_submitted", "completion_approved", "support_ticket_reply",
  "completion_disputed", "dispute_response_received", "dispute_resolved",
  "revision_requested", "deliverable_approved", "creator_friend_message",
  "circle_invite", "friend_request", "friend_accepted", "circle_mention",
  "circle_join_request", "circle_join_approved", "circle_join_declined",
  "campaign_post_linked", "creator_payout_paid", "creator_payout_failed", "payment_available",
  "contract_for_review", "creator_contract_signed", "contract_withdrawn_prestart",
  "campaign_due_soon", "campaign_deadline",
]);

export function safeNotificationPath(path: string, role: NotificationRole): boolean {
  return role === "creator"
    ? creatorPrivatePath.test(path) || creatorRoomPath.test(path)
      || creatorDealsListPath.test(path)
      || creatorDealPath.test(path)
      || creatorContractPath.test(path)
      || creatorDeliverablePath.test(path) || creatorFriendMessagePath.test(path)
      || creatorCircleInvitePath.test(path) || creatorFriendActionPath.test(path)
      || creatorCirclePath.test(path) || creatorCircleMentionPath.test(path)
      || path === creatorCommunityPath || path === creatorWalletPath
      || creatorApplicationReviewPath.test(path)
      || supportTicketPath.test(path)
    : brandPrivatePath.test(path) || brandRoomPath.test(path)
      || brandCampaignDeadlinePath.test(path)
      || brandApplicantPath.test(path) || brandDeliverablePath.test(path)
      || brandContractPath.test(path)
      || supportTicketPath.test(path);
}

export function isCompletionDisputeNotification(event: NotificationEvent): boolean {
  return event === "completion_disputed" || event === "dispute_response_received" || event === "dispute_resolved";
}

export function notificationDestination(row: InAppNotification, role: NotificationRole): string {
  if (!matchesNotificationTarget(row, role)) return row.target_path;
  if (row.event_type === "private_message" && uuidPattern.test(row.notification_id)
      && uuidPattern.test(row.source_message_id)) {
    return `${row.target_path}${role === "creator" ? "?" : "&"}messageNotice=${row.notification_id}&message=${row.source_message_id}`;
  }
  if (row.event_type === "creator_friend_message" && role === "creator"
      && uuidPattern.test(row.notification_id) && uuidPattern.test(row.source_message_id)) {
    return `${row.target_path}?messageNotice=${row.notification_id}&message=${row.source_message_id}`;
  }
  if (row.event_type === "completion_approved" && role === "creator"
      && uuidPattern.test(row.notification_id) && uuidPattern.test(row.source_message_id)) {
    return `${row.target_path}?completionNotice=${row.notification_id}&completionRequest=${row.source_message_id}`;
  }
  if (row.event_type === "campaign_post_linked") {
    return `${row.target_path}&postNotice=${row.notification_id}#brand-post-links-${row.deal_id}`;
  }
  if (row.event_type === "payment_available" || row.event_type === "creator_payout_paid"
      || row.event_type === "creator_payout_failed") return `${row.target_path}?notice=${row.notification_id}`;
  if (row.event_type === "circle_join_declined") return `${row.target_path}?section=circles`;
  if (row.event_type === "circle_join_request" || row.event_type === "circle_mention") {
    return `${row.target_path}&notice=${row.notification_id}`;
  }
  if (!isCompletionDisputeNotification(row.event_type)) return row.target_path;
  const path = role === "creator" ? `/deals/${row.deal_id}` : row.target_path;
  return `${path}${role === "creator" ? "?" : "&"}dispute=${row.notification_id}#deal-completion-dispute`;
}

function matchesNotificationTarget(row: InAppNotification, role: NotificationRole): boolean {
  const path = row.target_path;
  if (row.event_type === "brand_outreach") {
    return role === "creator" && creatorDealsListPath.test(path)
      && row.deal_id !== null && row.campaign_id !== null
      && row.source_message_id.toLowerCase() !== row.deal_id.toLowerCase();
  }
  if (row.event_type === "campaign_outreach_response") {
    const match = role === "brand" ? brandPrivatePath.exec(path) : null;
    return match !== null && row.deal_id !== null && row.campaign_id !== null
      && match[1].toLowerCase() === row.deal_id.toLowerCase();
  }
  if (row.event_type === "campaign_post_linked") {
    const match = role === "brand" ? brandPrivatePath.exec(path) : null;
    return match !== null && row.deal_id !== null && row.campaign_id !== null
      && match[1].toLowerCase() === row.deal_id.toLowerCase();
  }
  if (row.event_type === "contract_withdrawn_prestart") {
    return role === "creator" && row.deal_id !== null && row.campaign_id !== null
      && row.source_message_id.toLowerCase() === row.deal_id.toLowerCase()
      && path.toLowerCase() === `/deals/${row.deal_id.toLowerCase()}/messages`;
  }
  if (isCompletionDisputeNotification(row.event_type)) {
    if ((row.event_type === "completion_disputed" && role !== "creator")
      || (row.event_type === "dispute_response_received" && role !== "brand")) return false;
    const match = role === "creator" ? creatorPrivatePath.exec(path) : brandPrivatePath.exec(path);
    return match !== null && row.deal_id !== null && row.campaign_id !== null
      && match[1].toLowerCase() === row.deal_id.toLowerCase();
  }
  if (row.event_type === "campaign_due_soon") {
    const match = role === "creator" ? creatorDealPath.exec(path) : null;
    return match !== null && row.campaign_id !== null && row.deal_id !== null
      && match[1].toLowerCase() === row.deal_id.toLowerCase()
      && row.source_message_id.toLowerCase() === row.deal_id.toLowerCase();
  }
  if (row.event_type === "campaign_deadline") {
    const match = role === "brand" ? brandCampaignDeadlinePath.exec(path) : null;
    return match !== null && row.campaign_id !== null && row.deal_id === null
      && match[1].toLowerCase() === row.campaign_id.toLowerCase()
      && row.source_message_id.toLowerCase() === row.campaign_id.toLowerCase();
  }
  if (row.event_type === "creator_contract_signed") {
    const match = role === "brand" ? brandContractPath.exec(path) : null;
    return match !== null && row.deal_id !== null && row.campaign_id !== null
      && match[2].toLowerCase() === row.deal_id.toLowerCase()
      && match[1].toLowerCase() !== "00000000-0000-0000-0000-000000000000"
      && row.source_message_id.toLowerCase() !== "00000000-0000-0000-0000-000000000000";
  }
  if (row.event_type === "contract_for_review") {
    const match = role === "creator" ? creatorContractPath.exec(path) : null;
    return match !== null && row.deal_id !== null && row.campaign_id !== null
      && match[1].toLowerCase() === row.deal_id.toLowerCase();
  }
  if (row.event_type === "creator_friend_message") {
    return role === "creator" && creatorFriendMessagePath.test(path)
      && row.campaign_id === null && row.deal_id === null;
  }
  if (row.event_type === "circle_invite") {
    const match = role === "creator" ? creatorCircleInvitePath.exec(path) : null;
    return match !== null && row.campaign_id === null && row.deal_id === null
      && match[1].toLowerCase() === row.source_message_id.toLowerCase();
  }
  if (row.event_type === "circle_mention") {
    const match = role === "creator" ? creatorCircleMentionPath.exec(path) : null;
    return match !== null && row.campaign_id === null && row.deal_id === null
      && match[3].toLowerCase() === row.source_message_id.toLowerCase();
  }
  if (row.event_type === "circle_join_request" || row.event_type === "circle_join_approved") {
    return role === "creator" && row.campaign_id === null && row.deal_id === null && creatorCirclePath.test(path);
  }
  if (row.event_type === "circle_join_declined") {
    return role === "creator" && row.campaign_id === null && row.deal_id === null && path === creatorCommunityPath;
  }
  if (row.event_type === "creator_payout_paid" || row.event_type === "creator_payout_failed"
      || row.event_type === "payment_available") {
    return role === "creator" && row.campaign_id === null && row.deal_id === null && path === creatorWalletPath;
  }
  if (row.event_type === "friend_request" || row.event_type === "friend_accepted") {
    const match = role === "creator" ? creatorFriendActionPath.exec(path) : null;
    const expectedBucket = row.event_type === "friend_request" ? "incoming" : "friends";
    return match !== null && match[1].toLowerCase() === expectedBucket
      && row.campaign_id === null && row.deal_id === null
      && match[3].toLowerCase() === row.source_message_id.toLowerCase();
  }
  if (row.event_type === "support_ticket_reply") {
    const match = supportTicketPath.exec(path);
    return match !== null && row.campaign_id === null && row.deal_id === null;
  }
  if (row.event_type === "deliverable_submitted"
      || row.event_type === "revision_requested"
      || row.event_type === "deliverable_approved") {
    const allowedRole = row.event_type === "deliverable_submitted" ? "brand" : "creator";
    const match = role === "creator"
      ? creatorDeliverablePath.exec(path) : brandDeliverablePath.exec(path);
    return role === allowedRole && match !== null && row.deal_id !== null && row.campaign_id !== null
      && match[1].toLowerCase() === row.deal_id.toLowerCase();
  }
  if (row.event_type === "new_application") {
    const match = role === "brand" ? brandApplicantPath.exec(path) : null;
    return match !== null && row.deal_id === null && row.campaign_id !== null
      && match[1].toLowerCase() === row.campaign_id.toLowerCase()
      && match[2].toLowerCase() === row.source_message_id.toLowerCase();
  }
  if (row.event_type === "application_withdrawn") {
    const match = role === "brand" ? brandApplicantPath.exec(path) : null;
    return match !== null && row.deal_id === null && row.campaign_id !== null
      && match[1].toLowerCase() === row.campaign_id.toLowerCase()
      && match[2].toLowerCase() === row.source_message_id.toLowerCase();
  }
  if (row.event_type === "application_accepted") {
    const match = role === "creator" ? creatorRoomPath.exec(path) : null;
    return match !== null && row.deal_id !== null && row.campaign_id !== null
      && row.source_message_id.toLowerCase() === row.deal_id.toLowerCase()
      && match[1].toLowerCase() === row.deal_id.toLowerCase();
  }
  if (row.event_type === "application_under_review"
      || row.event_type === "application_passed") {
    const match = role === "creator" ? creatorApplicationReviewPath.exec(path) : null;
    return match !== null && row.deal_id === null && row.campaign_id !== null
      && match[1].toLowerCase() === row.campaign_id.toLowerCase();
  }
  if (row.event_type === "completion_submitted") {
    const match = role === "brand" ? brandPrivatePath.exec(path) : null;
    return match !== null && row.deal_id !== null && row.campaign_id !== null
      && match[1].toLowerCase() === row.deal_id.toLowerCase();
  }
  if (row.event_type === "completion_approved") {
    const match = role === "creator" ? creatorPrivatePath.exec(path) : null;
    return match !== null && row.deal_id !== null && row.campaign_id !== null
      && match[1].toLowerCase() === row.deal_id.toLowerCase();
  }
  if (row.event_type === "private_message") {
    const match = role === "creator"
      ? creatorPrivatePath.exec(path) : brandPrivatePath.exec(path);
    return match !== null && row.deal_id !== null && row.campaign_id !== null
      && match[1].toLowerCase() === row.deal_id.toLowerCase();
  }
  if (row.event_type !== "campaign_room_message" && row.event_type !== "campaign_announcement") return false;
  const match = role === "creator"
    ? creatorRoomPath.exec(path) : brandRoomPath.exec(path);
  return match !== null && row.campaign_id !== null && (role === "creator"
    ? row.deal_id !== null && match[1].toLowerCase() === row.deal_id.toLowerCase()
    : row.deal_id === null && match[1].toLowerCase() === row.campaign_id.toLowerCase());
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

export type NotificationReadBatchResult = {
  read: Array<{ notificationId: string; readAt: string }>;
  failed: string[];
};

/**
 * Mark only the loaded snapshot. The server returns receipts for authorized
 * IDs; omitted or unconfirmed IDs remain retryable. Older deployments use the
 * single-row endpoint only when PostgREST reports that the batch RPC is absent.
 */
export async function markMyVisibleNotificationsRead(
  client: SupabaseClient<Database>, role: NotificationRole, notificationIds: string[],
  isCurrent: () => boolean = () => true,
): Promise<NotificationReadBatchResult> {
  if (role !== "creator" && role !== "brand") throw new Error("Invalid notification role.");
  if (notificationIds.some((id) => !uuidPattern.test(id))) {
    throw new Error("Invalid notification ID.");
  }
  const uniqueIDs = [...new Set(notificationIds.map((id) => id.toLowerCase()))];
  if (uniqueIDs.length === 0) return { read: [], failed: [] };
  const pendingClient = client as unknown as SupabaseClient<PendingDatabase>;
  const receipts = new Map<string, string>();
  let useLegacy = false;
  for (let start = 0; start < uniqueIDs.length; start += 100) {
    const chunk = uniqueIDs.slice(start, start + 100);
    if (useLegacy || !isCurrent()) break;
    try {
      const { data, error } = await withBoardReadTimeout(Promise.resolve(pendingClient.rpc("mark_my_in_app_notifications_read", {
        p_role: role, p_notification_ids: chunk,
      })));
      if (error?.code === "PGRST202") { useLegacy = true; break; }
      if (error || !Array.isArray(data)) continue;
      const allowed = new Set(chunk);
      const batch = new Map<string, string>();
      let valid = true;
      for (const row of data) {
        const id = typeof row?.notification_id === "string" ? row.notification_id.toLowerCase() : "";
        if (!allowed.has(id) || batch.has(id) || typeof row.read_at !== "string"
            || !Number.isFinite(Date.parse(row.read_at))) { valid = false; break; }
        batch.set(id, row.read_at);
      }
      if (valid) for (const [id, readAt] of batch) receipts.set(id, readAt);
    } catch { /* An unconfirmed batch is retried by the user. */ }
  }
  if (!useLegacy) return {
    read: uniqueIDs.flatMap((notificationId) => {
      const readAt = receipts.get(notificationId);
      return readAt ? [{ notificationId, readAt }] : [];
    }),
    failed: uniqueIDs.filter((id) => !receipts.has(id)),
  };
  // Existing receipts remain valid if an environment changes mid-operation.
  const remainingIDs = uniqueIDs.filter((id) => !receipts.has(id));
  const outcomes: Array<{ notificationId: string; readAt: string } | null> =
    Array(remainingIDs.length).fill(null);
  let nextIndex = 0;
  const workerCount = Math.min(4, remainingIDs.length);
  await Promise.all(Array.from({ length: workerCount }, async () => {
    while (true) {
      if (!isCurrent()) return;
      const index = nextIndex++;
      const notificationId = remainingIDs[index];
      if (!notificationId) return;
      try {
        outcomes[index] = {
          notificationId,
          readAt: await withBoardReadTimeout(markMyNotificationRead(client, notificationId)),
        };
      } catch { /* Leave unconfirmed items retryable. */ }
    }
  }));
  for (const outcome of outcomes) if (outcome) receipts.set(outcome.notificationId, outcome.readAt);
  return {
    read: uniqueIDs.flatMap((notificationId) => {
      const readAt = receipts.get(notificationId);
      return readAt ? [{ notificationId, readAt }] : [];
    }),
    failed: uniqueIDs.filter((id) => !receipts.has(id)),
  };
}
