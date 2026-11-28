import type { SupabaseClient } from "@supabase/supabase-js";
import { isOrderedMessagePage } from "../message-page-order.ts";
import type { Database } from "./database.types";
import type { CampaignType } from "./campaigns";
import type { DealMessage } from "./deal-messages";
import type { CreatorDealStage } from "./creator-deals";
import { listBrandCampaignSummaries, type BrandCampaignCursor } from "./brand-campaign-summaries.ts";

export type CampaignRoomChannel = "main" | "announcement";
export type CampaignRoomCursor = { sentAt: string; messageId: string };
export type CampaignRoomPage = {
  messages: DealMessage[];
  nextCursor: CampaignRoomCursor | null;
};
export type CampaignRoomContext = {
  campaignId: string;
  campaignType: CampaignType;
  title: string;
  brief: string | null;
  requirements: string | null;
  deliverablesSummary: string | null;
  rightsSummary: string | null;
  accountRequirements: string | null;
  dueAt: string | null;
  archived: boolean;
};
export type BrandCampaignRoomLink = {
  campaign_id: string;
  campaign_type: CampaignType;
  title: string | null;
  updated_at: string;
};
type BrandCampaignRoomLinkPage = {
  rooms: BrandCampaignRoomLink[];
  nextCursor: BrandCampaignCursor | null;
};

type PendingDatabase = Omit<Database, "public"> & {
  public: Omit<Database["public"], "Functions" | "Tables"> & {
    Tables: Omit<Database["public"]["Tables"], "deals"> & {
      deals: {
        Row: {
          id: string;
          campaign_id: string;
          creator_user_id: string;
          stage: CreatorDealStage;
        };
        Insert: never;
        Update: never;
        Relationships: [];
      };
    };
    Functions: Omit<Database["public"]["Functions"], "list_campaign_room_messages" | "send_campaign_room_message" | "get_campaign_room_context" | "list_brand_campaign_room_links"> & {
      list_brand_campaign_room_links: {
        Args: { p_workspace_id: string; p_before_at: string | null; p_before_id: string | null; p_limit: number };
        Returns: BrandCampaignRoomLink[];
      };
      list_campaign_room_messages: {
        Args: {
          p_campaign_id: string;
          p_channel: CampaignRoomChannel;
          p_before_at?: string | null;
          p_before_id?: string | null;
          p_limit?: number;
        };
        Returns: DealMessage[];
      };
      send_campaign_room_message: {
        Args: {
          p_campaign_id: string;
          p_message_id: string;
          p_channel: CampaignRoomChannel;
          p_body: string;
        };
        Returns: string;
      };
      get_campaign_room_context: {
        Args: { p_campaign_id: string };
        Returns: {
          campaign_id: string;
          campaign_type: CampaignType;
          title: string | null;
          brief: string | null;
          requirements: string | null;
          deliverables_summary: string | null;
          rights_summary: string | null;
          account_requirements: string | null;
          due_at: string | null;
          archived: boolean;
        }[];
      };
    };
  };
};

const uuid = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;
const kinds = new Set<CampaignType>(["tiktok_shop", "ugc", "meta_ads"]);
const validChannel = (channel: string): channel is CampaignRoomChannel =>
  channel === "main" || channel === "announcement";

export async function listBrandCampaignRoomLinks(
  client: SupabaseClient<Database>, workspaceId: string, before: BrandCampaignCursor | null = null,
): Promise<BrandCampaignRoomLinkPage> {
  const pageSize = 20;
  if (!uuid.test(workspaceId) || (before && (!uuid.test(before.campaignId)
      || !Number.isFinite(Date.parse(before.updatedAt))))) {
    throw new Error("Invalid campaign room page request.");
  }
  const pendingClient = client as unknown as SupabaseClient<PendingDatabase>;
  const { data, error } = await pendingClient.rpc("list_brand_campaign_room_links", {
    p_workspace_id: workspaceId.toLowerCase(),
    p_before_at: before?.updatedAt ?? null,
    p_before_id: before?.campaignId.toLowerCase() ?? null,
    p_limit: pageSize + 1,
  });
  if (error?.code === "PGRST202") {
    // Older servers can enumerate candidate campaigns. Only the exact room
    // reader can establish permission to show each link.
    for (let cursor = before; ;) {
      const page = await listBrandCampaignSummaries(client, workspaceId, cursor, pageSize);
      const allowed = await Promise.all(page.campaigns.map(async ({ campaign_id, campaign_type, title, updated_at }) => {
        try {
          await listCampaignRoomPage(client, campaign_id, "main", { limit: 1 });
          return { campaign_id, campaign_type, title, updated_at };
        } catch (cause) {
          if (cause && typeof cause === "object" && "code" in cause && cause.code === "42501") return null;
          throw cause;
        }
      }));
      const rooms = allowed.filter((room) => room !== null);
      if (rooms.length || !page.nextCursor) return { rooms, nextCursor: page.nextCursor };
      if (page.nextCursor.campaignId === cursor?.campaignId
          && page.nextCursor.updatedAt === cursor.updatedAt) {
        throw new Error("The next campaign room page did not advance.");
      }
      cursor = page.nextCursor;
    }
  }
  if (error) throw error;
  if (!Array.isArray(data) || data.length > pageSize + 1 || data.some((row) =>
    !row || !uuid.test(row.campaign_id) || !kinds.has(row.campaign_type)
    || (row.title !== null && typeof row.title !== "string")
    || !Number.isFinite(Date.parse(row.updated_at)))) {
    throw new Error("Campaign room links were not confirmed by the server.");
  }
  const rooms = data.slice(0, pageSize);
  const last = rooms.at(-1);
  return {
    rooms,
    nextCursor: data.length > pageSize && last
      ? { updatedAt: last.updated_at, campaignId: last.campaign_id } : null,
  };
}

export async function loadCreatorRoomDeal(
  client: SupabaseClient<Database>, dealId: string, userId: string,
): Promise<{ campaignId: string; stage: CreatorDealStage }> {
  if (!uuid.test(dealId) || !uuid.test(userId)) throw new Error("Invalid deal.");
  const pendingClient = client as unknown as SupabaseClient<PendingDatabase>;
  const { data, error } = await pendingClient.from("deals")
    .select("campaign_id,creator_user_id,stage")
    .eq("id", dealId.toLowerCase()).single();
  if (error) throw error;
  if (!data || data.creator_user_id !== userId.toLowerCase()
      || !uuid.test(data.campaign_id)
      || !["accepted_or_outreach", "contract_pending", "signed_pre_start",
        "in_progress", "creator_marked_complete", "brand_dispute",
        "approved", "payment_due", "payment_in_progress",
        "completed", "read_only_archive"].includes(data.stage)) {
    throw new Error("Deal room is unavailable.");
  }
  return { campaignId: data.campaign_id, stage: data.stage };
}

// Migration thirty keeps an accepted Creator's pinned brief readable after
// the public listing is archived. The RPC checks current room membership.
export async function loadCampaignRoomContext(
  client: SupabaseClient<Database>, campaignId: string,
): Promise<CampaignRoomContext> {
  if (!uuid.test(campaignId)) throw new Error("Invalid campaign room.");
  const pendingClient = client as unknown as SupabaseClient<PendingDatabase>;
  const { data, error } = await pendingClient.rpc("get_campaign_room_context", {
    p_campaign_id: campaignId.toLowerCase(),
  });
  if (error) throw error;
  if (!Array.isArray(data) || data.length !== 1) {
    throw new Error("Campaign room is unavailable.");
  }
  const row = data[0];
  if (row.campaign_id !== campaignId.toLowerCase()
      || !kinds.has(row.campaign_type)
      || typeof row.archived !== "boolean"
      || (row.due_at !== null && !Number.isFinite(Date.parse(row.due_at)))) {
    throw new Error("Campaign room context was not confirmed by the server.");
  }
  return {
    campaignId: row.campaign_id,
    campaignType: row.campaign_type,
    title: row.title || "Campaign",
    brief: row.brief,
    requirements: row.requirements,
    deliverablesSummary: row.deliverables_summary,
    rightsSummary: row.rights_summary,
    accountRequirements: row.account_requirements,
    dueAt: row.due_at,
    archived: row.archived,
  };
}

export async function loadBrandCampaignRoomContext(
  client: SupabaseClient<Database>, workspaceId: string, campaignId: string,
): Promise<CampaignRoomContext> {
  if (!uuid.test(workspaceId) || !uuid.test(campaignId)) {
    throw new Error("Invalid campaign room.");
  }
  const { data: campaign, error } = await client.from("campaigns")
    .select("id,brand_workspace_id,kind,state,published_version,latest_version")
    .eq("id", campaignId.toLowerCase()).single();
  if (error) throw error;
  if (!campaign || campaign.brand_workspace_id !== workspaceId.toLowerCase()
      || !kinds.has(campaign.kind)) {
    throw new Error("Campaign room is unavailable.");
  }
  const versionNumber = campaign.published_version ?? campaign.latest_version;
  // Public listing access does not give a workspace member access to the room.
  const [{ data: version, error: versionError }] = await Promise.all([
    client.from("campaign_versions")
      .select("title,brief,requirements,deliverables_summary,rights_summary,account_requirements,due_at")
      .eq("campaign_id", campaign.id).eq("version", versionNumber).single(),
    listCampaignRoomPage(client, campaign.id, "main", { limit: 1 }),
  ]);
  if (versionError) throw versionError;
  if (!version) throw new Error("Campaign brief is unavailable.");
  return {
    campaignId: campaign.id,
    campaignType: campaign.kind,
    title: version.title || "Campaign",
    brief: version.brief,
    requirements: version.requirements,
    deliverablesSummary: version.deliverables_summary,
    rightsSummary: version.rights_summary,
    accountRequirements: version.account_requirements,
    dueAt: version.due_at,
    archived: campaign.state === "archived" || campaign.state === "removed",
  };
}

// Both RPCs belong to hosted migration twenty-nine.
export async function listCampaignRoomPage(
  client: SupabaseClient<Database>,
  campaignId: string, channel: CampaignRoomChannel,
  options: { before?: CampaignRoomCursor | null; limit?: number } = {},
): Promise<CampaignRoomPage> {
  const before = options.before ?? null;
  const limit = options.limit ?? 20;
  if (!uuid.test(campaignId) || !validChannel(channel)
      || !Number.isInteger(limit) || limit < 1 || limit > 49
      || (before !== null && (!uuid.test(before.messageId)
        || !Number.isFinite(Date.parse(before.sentAt))))) {
    throw new Error("Invalid campaign room page request.");
  }
  const pendingClient = client as unknown as SupabaseClient<PendingDatabase>;
  const { data, error } = await pendingClient.rpc("list_campaign_room_messages", {
    p_campaign_id: campaignId.toLowerCase(),
    p_channel: channel,
    p_before_at: before?.sentAt ?? null,
    p_before_id: before?.messageId.toLowerCase() ?? null,
    p_limit: limit + 1,
  });
  if (error) throw error;
  if (!Array.isArray(data) || data.length > limit + 1 || data.some((row) =>
    !uuid.test(row.message_id) || typeof row.body !== "string"
    || row.body.length < 1 || Array.from(row.body).length > 4000
    || !Number.isFinite(Date.parse(row.sent_at))
    || !["creator", "brand"].includes(row.sender_role)
    || typeof row.sent_by_me !== "boolean")) {
    throw new Error("Campaign room messages were not confirmed by the server.");
  }
  if (!isOrderedMessagePage(data, before)) throw new Error("Campaign room messages were not confirmed by the server.");
  const messages = data.slice(0, limit);
  const last = messages.at(-1);
  return {
    messages,
    nextCursor: data.length > limit && last
      ? { sentAt: last.sent_at, messageId: last.message_id }
      : null,
  };
}

export async function sendCampaignRoomMessage(
  client: SupabaseClient<Database>,
  attempt: {
    campaignId: string; messageId: string;
    channel: CampaignRoomChannel; body: string;
  },
): Promise<string> {
  if (!uuid.test(attempt.campaignId) || !uuid.test(attempt.messageId)
      || !validChannel(attempt.channel) || !attempt.body
      || attempt.body.trim() !== attempt.body
      || Array.from(attempt.body).length > 4000) {
    throw new Error("Invalid campaign room message.");
  }
  const pendingClient = client as unknown as SupabaseClient<PendingDatabase>;
  const { data, error } = await pendingClient.rpc("send_campaign_room_message", {
    p_campaign_id: attempt.campaignId.toLowerCase(),
    p_message_id: attempt.messageId.toLowerCase(),
    p_channel: attempt.channel,
    p_body: attempt.body,
  });
  if (error) throw error;
  if (typeof data !== "string"
      || data.toLowerCase() !== attempt.messageId.toLowerCase()) {
    throw new Error("The campaign room message was not confirmed by the server.");
  }
  return data.toLowerCase();
}
