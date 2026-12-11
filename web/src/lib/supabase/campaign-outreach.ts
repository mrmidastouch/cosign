import type { PostgrestError, SupabaseClient } from "@supabase/supabase-js";
import type { Database } from "./database.types";
import { listBrandCampaignSummaries } from "./brand-campaign-summaries.ts";
import type { CampaignType, CampaignVisibility } from "./campaigns";

export type OutreachCampaign = {
  campaign_id: string;
  campaign_type: CampaignType;
  visibility: CampaignVisibility;
  published_version: number;
  title: string | null;
  updated_at: string;
};

export type OutreachCatalog = { campaigns: OutreachCampaign[]; legacy: boolean };

export type CampaignOutreachRequest = {
  /** Captured when the attempt was created; optional for older in-memory callers. */
  expectedActorId?: string;
  workspaceId: string;
  campaignId: string;
  expectedVersion: number;
  creatorProfileId: string;
  requestId: string;
  messageId: string;
  message: string;
};

type PendingDatabase = Omit<Database, "public"> & {
  public: Omit<Database["public"], "Functions"> & {
    Functions: Omit<Database["public"]["Functions"], "send_campaign_outreach_offer" | "get_brand_creator_invite_eligibility" | "list_brand_outreach_campaigns"> & {
      list_brand_outreach_campaigns: {
        Args: { p_workspace_id: string; p_before_at: string | null; p_before_id: string | null; p_limit: number };
        Returns: OutreachCampaign[];
      };
      get_brand_creator_invite_eligibility: {
        Args: { p_workspace_id: string; p_creator_profile_id: string };
        Returns: { rank_name: string | null; private_campaign_access: boolean };
      };
      send_campaign_outreach_offer: {
        Args: {
          p_expected_actor_id: string;
          p_workspace_id: string;
          p_campaign_id: string;
          p_expected_version: number;
          p_creator_profile_id: string;
          p_request_id: string;
          p_message_id: string;
          p_message: string;
        };
        Returns: string;
      };
    };
  };
};

const uuid = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;
const campaignKinds = new Set(["tiktok_shop", "ugc", "meta_ads"]);

export async function isLegacyOutreachOwner(
  client: SupabaseClient<Database>, workspaceId: string, userId: string,
): Promise<boolean> {
  const { data, error } = await client.from("brand_memberships").select("role")
    .eq("workspace_id", workspaceId).eq("user_id", userId).is("revoked_at", null).maybeSingle();
  if (error) throw error;
  return data?.role === "owner";
}

export async function listBrandOutreachCampaigns(
  client: SupabaseClient<Database>, workspaceId: string, userId: string,
): Promise<OutreachCatalog | null> {
  if (!uuid.test(workspaceId) || !uuid.test(userId)) {
    throw new Error("Invalid outreach campaign request.");
  }
  const pendingClient = client as unknown as SupabaseClient<PendingDatabase>;
  const byId = new Map<string, OutreachCampaign>();
  let beforeAt: string | null = null;
  let beforeId: string | null = null;
  do {
    const response: { data: OutreachCampaign[] | null; error: PostgrestError | null }
      = await pendingClient.rpc("list_brand_outreach_campaigns", {
        p_workspace_id: workspaceId, p_before_at: beforeAt, p_before_id: beforeId, p_limit: 50,
      });
    const { data, error } = response;
    if (error?.code === "PGRST202" && beforeId === null) {
      // Older servers authorize the send only at workspace level. Keep the
      // established owner workflow and wait for scoped writes for teammates.
      if (!await isLegacyOutreachOwner(client, workspaceId, userId)) return null;
      const page = await listBrandCampaignSummaries(client, workspaceId, null, 50);
      const campaigns = page.campaigns.flatMap((campaign) =>
        campaign.campaign_state === "published" && campaign.published_version !== null
          ? [{ ...campaign, published_version: campaign.published_version }] : []);
      return { campaigns, legacy: true };
    }
    if (error) throw error;
    if (!Array.isArray(data) || data.length > 50 || data.some((row) =>
      !row || !uuid.test(row.campaign_id) || !campaignKinds.has(row.campaign_type)
      || (row.visibility !== "public" && row.visibility !== "invite_only")
      || !Number.isSafeInteger(row.published_version) || row.published_version < 1
      || (row.title !== null && typeof row.title !== "string")
      || !Number.isFinite(Date.parse(row.updated_at)))) {
      throw new Error("Outreach campaigns were not confirmed by the server.");
    }
    for (const row of data) byId.set(row.campaign_id, row);
    const last = data.at(-1);
    if (last && beforeId === last.campaign_id && beforeAt === last.updated_at) {
      throw new Error("The next outreach campaign page did not advance.");
    }
    if (data.length < 50 || !last) break;
    beforeAt = last.updated_at;
    beforeId = last.campaign_id;
  } while (true);
  return { campaigns: [...byId.values()], legacy: false };
}

export async function loadCreatorPrivateCampaignAccess(
  client: SupabaseClient<Database>, workspaceId: string, creatorProfileId: string,
): Promise<boolean> {
  if (!uuid.test(workspaceId) || !uuid.test(creatorProfileId)) {
    throw new Error("Invalid Creator eligibility request.");
  }
  const pendingClient = client as unknown as SupabaseClient<PendingDatabase>;
  const { data, error } = await pendingClient.rpc("get_brand_creator_invite_eligibility", {
    p_workspace_id: workspaceId.toLowerCase(), p_creator_profile_id: creatorProfileId.toLowerCase(),
  });
  if (error) throw error;
  if (typeof data?.private_campaign_access !== "boolean") {
    throw new Error("Creator eligibility was not confirmed by the server.");
  }
  return data.private_campaign_access;
}

// The server rechecks the actor, workspace, published campaign version, and
// Creator eligibility before creating a deal.
export async function sendCampaignOutreachOffer(
  client: SupabaseClient<Database>, request: CampaignOutreachRequest,
): Promise<string> {
  const message = request.message.trim();
  if (![request.workspaceId, request.campaignId, request.creatorProfileId,
    request.requestId, request.messageId].every((value) => uuid.test(value))
      || (request.expectedActorId !== undefined && !uuid.test(request.expectedActorId))
      || !Number.isInteger(request.expectedVersion) || request.expectedVersion < 1
      || !message || Array.from(message).length > 4000) {
    throw new Error("Invalid campaign outreach request.");
  }
  const { data: authData, error: authError } = await client.auth.getUser();
  if (authError) throw authError;
  const currentActorId = authData.user?.id;
  if (!currentActorId) throw new Error("Sign in again before sending this invitation.");
  const expectedActorId = request.expectedActorId?.toLowerCase() ?? currentActorId.toLowerCase();
  if (expectedActorId !== currentActorId.toLowerCase()) {
    throw new Error("The signed-in account changed. Reload before retrying this invitation.");
  }
  const pendingClient = client as unknown as SupabaseClient<PendingDatabase>;
  const { data, error } = await pendingClient.rpc("send_campaign_outreach_offer", {
    p_expected_actor_id: expectedActorId,
    p_workspace_id: request.workspaceId.toLowerCase(),
    p_campaign_id: request.campaignId.toLowerCase(),
    p_expected_version: request.expectedVersion,
    p_creator_profile_id: request.creatorProfileId.toLowerCase(),
    p_request_id: request.requestId.toLowerCase(),
    p_message_id: request.messageId.toLowerCase(),
    p_message: message,
  });
  if (error) throw error;
  if (typeof data !== "string" || !uuid.test(data)) {
    throw new Error("The outreach offer was not confirmed by the server.");
  }
  return data.toLowerCase();
}
