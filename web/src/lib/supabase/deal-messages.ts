import type { SupabaseClient } from "@supabase/supabase-js";
import { isOrderedMessagePage } from "../message-page-order.ts";
import type { Database } from "./database.types";
import type { CreatorDealStage } from "./creator-deals";

export type DealMessage = {
  message_id: string;
  body: string;
  sent_at: string;
  sender_role: "creator" | "brand";
  sent_by_me: boolean;
};
export type DealMessageCursor = { sentAt: string; messageId: string };
export type DealMessagePage = {
  messages: DealMessage[];
  nextCursor: DealMessageCursor | null;
};
export type DealMessageReceipt = Pick<DealMessage, "message_id" | "body" | "sent_by_me">;
export type DealMessageNoticeTarget = { notificationId: string; messageId: string };
export type DealMessageNoticeQuery = {
  messageNotice?: string | string[];
  message?: string | string[];
};
export type DealMessageNoticeRecord = Pick<DealMessage, "message_id" | "body" | "sent_at">;

type DealMessageNoticeInput = DealMessageNoticeTarget & {
  dealId: string;
  campaignId: string;
} & ({ role: "creator"; workspaceId?: never } | { role: "brand"; workspaceId: string });

type ExactMessageOperation = "get_my_deal_private_send_receipt" | "get_my_deal_message_notice";

type PendingDatabase = Omit<Database, "public"> & {
  public: Omit<Database["public"], "Functions" | "Tables"> & {
    Tables: Omit<Database["public"]["Tables"], "deals"> & {
      deals: {
        Row: { id: string; stage: CreatorDealStage; brand_workspace_id: string };
        Insert: never;
        Update: never;
        Relationships: [];
      };
    };
    Functions: Omit<Database["public"]["Functions"],
      "send_deal_private_message" | "list_deal_private_messages" | ExactMessageOperation> & {
      send_deal_private_message: {
        Args: { p_deal_id: string; p_message_id: string; p_body: string };
        Returns: string;
      };
      list_deal_private_messages: {
        Args: {
          p_deal_id: string;
          p_before_at?: string | null;
          p_before_id?: string | null;
          p_limit?: number;
        };
        Returns: DealMessage[];
      };
      get_my_deal_private_send_receipt: {
        Args: { p_deal_id: string; p_message_id: string };
        Returns: Omit<DealMessageReceipt, "sent_by_me">[];
      };
      get_my_deal_message_notice: {
        Args: {
          p_notification_id: string; p_deal_id: string; p_campaign_id: string;
          p_message_id: string; p_role: "creator" | "brand"; p_workspace_id: string | null;
        };
        Returns: (DealMessageNoticeRecord & { campaign_title: string | null })[];
      };
    };
  };
};

const uuid = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;
export function validDealId(id: string): boolean { return uuid.test(id); }

export function parseDealMessageNotice({ messageNotice, message }: DealMessageNoticeQuery): DealMessageNoticeTarget | null {
  if (messageNotice === undefined && message === undefined) return null;
  if (typeof messageNotice !== "string" || !validDealId(messageNotice)
      || typeof message !== "string" || !validDealId(message)) {
    throw new Error("Invalid deal message notification.");
  }
  return { notificationId: messageNotice.toLowerCase(), messageId: message.toLowerCase() };
}

export async function loadDealStage(
  client: SupabaseClient<Database>, dealId: string,
  expectedWorkspaceId?: string,
): Promise<CreatorDealStage> {
  if (!validDealId(dealId)
      || (expectedWorkspaceId && !validDealId(expectedWorkspaceId))) {
    throw new Error("Invalid deal ID.");
  }
  const pendingClient = client as unknown as SupabaseClient<PendingDatabase>;
  const { data, error } = await pendingClient.from("deals")
    .select("stage,brand_workspace_id").eq("id", dealId.toLowerCase()).single();
  if (error) throw error;
  if (!data || (expectedWorkspaceId
      && data.brand_workspace_id !== expectedWorkspaceId.toLowerCase())
      || typeof data.stage !== "string"
      || ![
        "accepted_or_outreach", "contract_pending", "signed_pre_start",
        "in_progress", "creator_marked_complete", "brand_dispute",
        "approved", "payment_due", "payment_in_progress", "completed",
        "read_only_archive",
      ].includes(data.stage)) {
    throw new Error("Deal stage was not confirmed by the server.");
  }
  return data.stage as CreatorDealStage;
}

// Both RPCs are in hosted migration twenty-seven.
export async function listDealMessagePage(
  client: SupabaseClient<Database>, dealId: string,
  options: { before?: DealMessageCursor | null; limit?: number } = {},
): Promise<DealMessagePage> {
  const before = options.before ?? null;
  const limit = options.limit ?? 20;
  if (!validDealId(dealId) || !Number.isInteger(limit) || limit < 1 || limit > 49
      || (before !== null && (!validDealId(before.messageId)
        || !Number.isFinite(Date.parse(before.sentAt))))) {
    throw new Error("Invalid deal message page request.");
  }
  const pendingClient = client as unknown as SupabaseClient<PendingDatabase>;
  const { data, error } = await pendingClient.rpc("list_deal_private_messages", {
    p_deal_id: dealId.toLowerCase(),
    p_before_at: before?.sentAt ?? null,
    p_before_id: before?.messageId.toLowerCase() ?? null,
    p_limit: limit + 1,
  });
  if (error) throw error;
  if (!Array.isArray(data) || data.length > limit + 1 || data.some((row) =>
    !validDealId(row.message_id) || typeof row.body !== "string"
    || row.body.length < 1 || Array.from(row.body).length > 4000
    || !Number.isFinite(Date.parse(row.sent_at))
    || !["creator", "brand"].includes(row.sender_role)
    || typeof row.sent_by_me !== "boolean")) {
    throw new Error("Deal messages were not confirmed by the server.");
  }
  if (!isOrderedMessagePage(data, before)) throw new Error("Deal messages were not confirmed by the server.");
  const messages = data.slice(0, limit);
  const last = messages.at(-1);
  return {
    messages,
    nextCursor: data.length > limit && last
      ? { sentAt: last.sent_at, messageId: last.message_id }
      : null,
  };
}

export async function sendDealMessage(
  client: SupabaseClient<Database>,
  attempt: { dealId: string; messageId: string; body: string },
): Promise<string> {
  if (!validDealId(attempt.dealId) || !validDealId(attempt.messageId)
      || attempt.body.trim() !== attempt.body
      || !attempt.body || Array.from(attempt.body).length > 4000) {
    throw new Error("Invalid deal message.");
  }
  const pendingClient = client as unknown as SupabaseClient<PendingDatabase>;
  const { data, error } = await pendingClient.rpc("send_deal_private_message", {
    p_deal_id: attempt.dealId.toLowerCase(),
    p_message_id: attempt.messageId.toLowerCase(),
    p_body: attempt.body,
  });
  if (error) throw error;
  if (typeof data !== "string" || data.toLowerCase() !== attempt.messageId.toLowerCase()) {
    throw new Error("The message was not confirmed by the server.");
  }
  return data.toLowerCase();
}

export async function loadDealMessageReceipt(
  client: SupabaseClient<Database>, dealId: string, messageId: string,
): Promise<DealMessageReceipt | null> {
  if (!validDealId(dealId) || !validDealId(messageId)) throw new Error("Invalid deal message receipt.");
  const id = messageId.toLowerCase();
  const pendingClient = client as unknown as SupabaseClient<PendingDatabase>;
  const { data, error } = await pendingClient.rpc("get_my_deal_private_send_receipt", {
    p_deal_id: dealId.toLowerCase(), p_message_id: id,
  });
  if (error?.code === "PGRST202") {
    // During the staggered rollout, older servers can still confirm a recent
    // message. An explicit exact retry can recover older messages there.
    const page = await listDealMessagePage(client, dealId);
    return page.messages.find((message) => message.message_id === id) ?? null;
  }
  if (error) throw error;
  if (!Array.isArray(data) || data.length > 1) {
    throw new Error("The deal message receipt could not be confirmed.");
  }
  const receipt = data[0];
  if (data.length === 0) return null;
  if (receipt?.message_id !== id || typeof receipt.body !== "string"
      || !receipt.body || Array.from(receipt.body).length > 4000) {
    throw new Error("The deal message receipt could not be confirmed.");
  }
  return { ...receipt, sent_by_me: true };
}

export async function loadDealMessageNotice(
  client: SupabaseClient<Database>, input: DealMessageNoticeInput,
): Promise<DealMessageNoticeRecord | null | "unsupported"> {
  const { notificationId, dealId, campaignId, messageId, role, workspaceId } = input;
  if (![notificationId, dealId, campaignId, messageId].every(validDealId)
      || (role === "brand" && !validDealId(workspaceId))) {
    throw new Error("Invalid deal message notification.");
  }
  const pendingClient = client as unknown as SupabaseClient<PendingDatabase>;
  const { data, error } = await pendingClient.rpc("get_my_deal_message_notice", {
    p_notification_id: notificationId.toLowerCase(),
    p_deal_id: dealId.toLowerCase(),
    p_campaign_id: campaignId.toLowerCase(),
    p_message_id: messageId.toLowerCase(),
    p_role: role,
    p_workspace_id: workspaceId?.toLowerCase() ?? null,
  });
  if (error?.code === "PGRST202") return "unsupported";
  if (error) throw error;
  if (!Array.isArray(data) || data.length > 1) throw new Error("The notified message could not be confirmed.");
  if (data.length === 0) return null;
  const record = data[0];
  if (record?.message_id !== messageId.toLowerCase() || typeof record.body !== "string"
      || !record.body || Array.from(record.body).length > 4000 || !Number.isFinite(Date.parse(record.sent_at))) {
    throw new Error("The notified message could not be confirmed.");
  }
  return { message_id: record.message_id, body: record.body, sent_at: record.sent_at };
}
