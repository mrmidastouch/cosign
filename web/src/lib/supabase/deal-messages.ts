import type { SupabaseClient } from "@supabase/supabase-js";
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
    Functions: Omit<Database["public"]["Functions"], "send_deal_private_message" | "list_deal_private_messages"> & {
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
    };
  };
};

const uuid = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;
export function validDealId(id: string): boolean { return uuid.test(id); }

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
