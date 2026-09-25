import type { SupabaseClient } from "@supabase/supabase-js";
import type { Database } from "./database.types";
import type { CampaignType } from "./campaigns";
import type { DealMessage } from "./deal-messages";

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

type PendingDatabase = Omit<Database, "public"> & {
  public: Omit<Database["public"], "Functions"> & {
    Functions: Database["public"]["Functions"] & {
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
    };
  };
};

const uuid = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;
const kinds = new Set<CampaignType>(["tiktok_shop", "ugc", "meta_ads"]);
const validChannel = (channel: string): channel is CampaignRoomChannel =>
  channel === "main" || channel === "announcement";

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
  const { data: version, error: versionError } = await client
    .from("campaign_versions")
    .select("title,brief,requirements,deliverables_summary,rights_summary,account_requirements,due_at")
    .eq("campaign_id", campaign.id).eq("version", versionNumber).single();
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

// Both RPCs belong to local-only migration twenty-nine.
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
