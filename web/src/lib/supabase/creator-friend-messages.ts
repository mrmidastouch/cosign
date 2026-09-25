import type { SupabaseClient } from "@supabase/supabase-js";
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

type FriendChatDatabase = Omit<Database, "public"> & {
  public: Omit<Database["public"], "Functions"> & {
    Functions: Omit<Database["public"]["Functions"],
      "get_creator_friend_thread" | "list_creator_friend_messages"
      | "send_creator_friend_message"> & {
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
