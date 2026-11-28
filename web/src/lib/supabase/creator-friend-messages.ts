import type { SupabaseClient } from "@supabase/supabase-js";
import type { CreatorFriendMessageAttempt } from "../creator-friend-message-session";
import { compareIsoTimestamps } from "../iso-timestamp.ts";
import type { Database } from "./database.types";

export type CreatorFriendThread = {
  thread_id: string;
  connection_id: string;
  connection_version: number;
  profile_id: string;
  handle: string;
  display_name: string;
  avatar_path: string | null;
};
export type CreatorFriendMessage = {
  message_id: string;
  body: string;
  sent_at: string;
  sent_by_me: boolean;
};
export type CreatorFriendMessageCursor = { sentAt: string; messageId: string };
export type CreatorFriendMessagePage = {
  messages: CreatorFriendMessage[];
  nextCursor: CreatorFriendMessageCursor | null;
};
export type CreatorFriendMessageNotice = {
  message_id: string;
  profile_id: string;
  body: string;
  sent_at: string;
  sender_display_name: string;
};

type FriendChatDatabase = Omit<Database, "public"> & {
  public: Omit<Database["public"], "Functions"> & {
    Functions: Omit<Database["public"]["Functions"],
      "get_creator_friend_thread" | "list_creator_friend_messages"
      | "send_creator_friend_message" | "get_my_creator_friend_message_receipt"
      | "get_my_creator_friend_message_notice"> & {
      get_creator_friend_thread: {
        Args: { p_profile_id: string };
        Returns: CreatorFriendThread[];
      };
      list_creator_friend_messages: {
        Args: {
          p_thread_id: string;
          p_before_at?: string | null;
          p_before_id?: string | null;
          p_limit?: number;
        };
        Returns: CreatorFriendMessage[];
      };
      send_creator_friend_message: {
        Args: { p_thread_id: string; p_message_id: string; p_body: string };
        Returns: string;
      };
      get_my_creator_friend_message_receipt: {
        Args: { p_profile_id: string; p_thread_id: string; p_message_id: string; p_body: string };
        Returns: boolean;
      };
      get_my_creator_friend_message_notice: {
        Args: { p_notification_id: string; p_profile_id: string; p_message_id: string };
        Returns: CreatorFriendMessageNotice[];
      };
    };
  };
};

const uuid = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;
function chatClient(client: SupabaseClient<Database>) {
  return client as unknown as SupabaseClient<FriendChatDatabase>;
}

function validThread(row: CreatorFriendThread): boolean {
  return uuid.test(row.thread_id) && uuid.test(row.connection_id)
    && Number.isInteger(row.connection_version) && row.connection_version > 0
    && uuid.test(row.profile_id) && typeof row.handle === "string"
    && typeof row.display_name === "string"
    && (row.avatar_path === null || typeof row.avatar_path === "string");
}

export async function getCreatorFriendThread(
  client: SupabaseClient<Database>, profileId: string,
): Promise<CreatorFriendThread | null> {
  if (!uuid.test(profileId)) throw new Error("Invalid Creator profile.");
  const { data, error } = await chatClient(client).rpc("get_creator_friend_thread", {
    p_profile_id: profileId.toLowerCase(),
  });
  if (error) throw error;
  if (!Array.isArray(data) || data.length > 1 || data.some((row) => !validThread(row))) {
    throw new Error("Friend conversation was not confirmed by the server.");
  }
  return data[0] ?? null;
}

export async function listCreatorFriendMessagePage(
  client: SupabaseClient<Database>, threadId: string,
  options: { before?: CreatorFriendMessageCursor | null; limit?: number } = {},
): Promise<CreatorFriendMessagePage> {
  const before = options.before ?? null;
  const limit = options.limit ?? 30;
  if (!uuid.test(threadId) || !Number.isInteger(limit) || limit < 1 || limit > 49
      || (before !== null && (!uuid.test(before.messageId)
        || !Number.isFinite(Date.parse(before.sentAt))))) {
    throw new Error("Invalid friend message page request.");
  }
  const { data, error } = await chatClient(client).rpc("list_creator_friend_messages", {
    p_thread_id: threadId.toLowerCase(),
    p_before_at: before?.sentAt ?? null,
    p_before_id: before?.messageId.toLowerCase() ?? null,
    p_limit: limit + 1,
  });
  if (error) throw error;
  if (!Array.isArray(data) || data.length > limit + 1 || data.some((row) =>
    !uuid.test(row.message_id) || typeof row.body !== "string"
    || row.body.length < 1 || row.body.trim() !== row.body
    || Array.from(row.body).length > 4000
    || !Number.isFinite(Date.parse(row.sent_at))
    || typeof row.sent_by_me !== "boolean")) {
    throw new Error("Friend messages were not confirmed by the server.");
  }
  const seen = new Set<string>();
  let previous: CreatorFriendMessageCursor | null = before;
  for (const row of data) {
    const id = row.message_id.toLowerCase();
    if (seen.has(id)) throw new Error("Friend messages were not confirmed by the server.");
    seen.add(id);
    if (previous) {
      const exact = compareIsoTimestamps(row.sent_at, previous.sentAt);
      const milliseconds = Date.parse(row.sent_at) - Date.parse(previous.sentAt);
      // When an otherwise valid timestamp is not RFC 3339, millisecond ties
      // cannot establish the server's finer ordering; only reject clear inversions.
      if (id === previous.messageId.toLowerCase()
          || (exact !== null && (exact > 0 || (exact === 0 && id >= previous.messageId.toLowerCase())))
          || (exact === null && milliseconds > 0)) {
        throw new Error("Friend messages were not confirmed by the server.");
      }
    }
    previous = { sentAt: row.sent_at, messageId: id };
  }
  const messages = data.slice(0, limit);
  const last = messages.at(-1);
  return {
    messages,
    nextCursor: data.length > limit && last
      ? { sentAt: last.sent_at, messageId: last.message_id }
      : null,
  };
}

export async function sendCreatorFriendMessage(
  client: SupabaseClient<Database>, attempt: {
    threadId: string; messageId: string; body: string;
  },
): Promise<string> {
  if (!uuid.test(attempt.threadId) || !uuid.test(attempt.messageId)
      || !attempt.body || attempt.body.trim() !== attempt.body
      || Array.from(attempt.body).length > 4000) {
    throw new Error("Write a message of 1–4000 characters.");
  }
  const { data, error } = await chatClient(client).rpc("send_creator_friend_message", {
    p_thread_id: attempt.threadId.toLowerCase(),
    p_message_id: attempt.messageId.toLowerCase(),
    p_body: attempt.body,
  });
  if (error) throw error;
  if (typeof data !== "string" || !uuid.test(data)
      || data.toLowerCase() !== attempt.messageId.toLowerCase()) {
    throw new Error("The message was not confirmed by the server.");
  }
  return data.toLowerCase();
}

export async function confirmCreatorFriendMessage(
  client: SupabaseClient<Database>, attempt: CreatorFriendMessageAttempt,
): Promise<boolean> {
  if (!uuid.test(attempt.profileId) || !uuid.test(attempt.threadId) || !uuid.test(attempt.messageId)
      || !attempt.body || attempt.body.trim() !== attempt.body || Array.from(attempt.body).length > 4000) {
    throw new Error("Invalid friend message receipt request.");
  }
  const messageId = attempt.messageId.toLowerCase();
  const { data, error } = await chatClient(client).rpc("get_my_creator_friend_message_receipt", {
    p_profile_id: attempt.profileId.toLowerCase(),
    p_thread_id: attempt.threadId.toLowerCase(),
    p_message_id: messageId,
    p_body: attempt.body,
  });
  if (error?.code === "PGRST202" || error?.code === "42883") {
    // Older backends can still confirm an exact message on the first history page.
    const page = await listCreatorFriendMessagePage(client, attempt.threadId);
    const existing = page.messages.find((message) => message.message_id === messageId);
    if (existing && (!existing.sent_by_me || existing.body !== attempt.body)) {
      throw Object.assign(new Error("This message ID has a different saved message."), { code: "23505" });
    }
    return Boolean(existing);
  }
  if (error) throw error;
  if (typeof data !== "boolean") throw new Error("The message receipt was not confirmed by the server.");
  return data;
}

export async function getCreatorFriendMessageNotice(
  client: SupabaseClient<Database>, target: {
    notificationId: string; profileId: string; messageId: string;
  },
): Promise<CreatorFriendMessageNotice | null> {
  if (![target.notificationId, target.profileId, target.messageId].every((value) => uuid.test(value))) {
    throw new Error("Invalid friend message notification.");
  }
  const notificationId = target.notificationId.toLowerCase();
  const profileId = target.profileId.toLowerCase();
  const messageId = target.messageId.toLowerCase();
  const { data, error } = await chatClient(client).rpc("get_my_creator_friend_message_notice", {
    p_notification_id: notificationId,
    p_profile_id: profileId,
    p_message_id: messageId,
  });
  if (error) throw error;
  if (!Array.isArray(data) || data.length > 1) {
    throw new Error("The linked friend message was not confirmed by the server.");
  }
  const notice = data[0];
  if (!notice) return null;
  if (!uuid.test(notice.message_id) || notice.message_id.toLowerCase() !== messageId
      || !uuid.test(notice.profile_id) || notice.profile_id.toLowerCase() !== profileId
      || typeof notice.body !== "string" || notice.body.trim() !== notice.body
      || Array.from(notice.body).length < 1 || Array.from(notice.body).length > 4000
      || !Number.isFinite(Date.parse(notice.sent_at))
      || typeof notice.sender_display_name !== "string"
      || notice.sender_display_name.trim() !== notice.sender_display_name
      || Array.from(notice.sender_display_name).length < 1
      || Array.from(notice.sender_display_name).length > 120) {
    throw new Error("The linked friend message was not confirmed by the server.");
  }
  return notice;
}
