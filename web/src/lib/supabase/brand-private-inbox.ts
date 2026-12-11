import type { SupabaseClient } from "@supabase/supabase-js";
import type { Database } from "./database.types";
import type { CampaignType } from "./campaigns";
import type { CreatorDealOrigin, CreatorDealStage } from "./creator-deals";

export type BrandPrivateInboxRow = {
  deal_id: string;
  campaign_id: string;
  campaign_version: number;
  campaign_type: CampaignType;
  campaign_title: string | null;
  creator_profile_id: string;
  creator_handle: string;
  creator_display_name: string;
  deal_stage: CreatorDealStage;
  deal_origin: CreatorDealOrigin;
  accepted_at: string;
  activity_at: string;
  last_message_at: string | null;
  last_message_preview: string | null;
  last_message_sender_role: "creator" | "brand" | null;
};
export type BrandInboxCursor = { activityAt: string; dealId: string };
export type BrandInboxPage = {
  conversations: BrandPrivateInboxRow[];
  nextCursor: BrandInboxCursor | null;
};
export type BrandInboxWorkspace = { id: string; name: string };

type PendingDatabase = Omit<Database, "public"> & {
  public: Omit<Database["public"], "Functions" | "Tables"> & {
    Tables: Omit<Database["public"]["Tables"], "deals"> & {
      deals: {
        Row: {
          id: string;
          campaign_id: string;
          campaign_version: number;
          creator_profile_id: string;
          brand_workspace_id: string;
        };
        Insert: never;
        Update: never;
        Relationships: [];
      };
    };
    Functions: Omit<Database["public"]["Functions"], "list_brand_private_inbox"> & {
      list_brand_private_inbox: {
        Args: {
          p_workspace_id: string;
          p_before_at?: string | null;
          p_before_id?: string | null;
          p_limit?: number;
        };
        Returns: BrandPrivateInboxRow[];
      };
    };
  };
};

const uuid = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;
const kinds = new Set<CampaignType>(["tiktok_shop", "ugc", "meta_ads"]);
const stages = new Set<CreatorDealStage>([
  "accepted_or_outreach", "contract_pending", "signed_pre_start",
  "in_progress", "creator_marked_complete", "brand_dispute",
  "approved", "payment_due", "payment_in_progress", "completed",
  "read_only_archive",
]);
const origins = new Set<CreatorDealOrigin>(["campaign_application", "brand_outreach"]);

// The hosted RPC rechecks active membership and only returns accepted
// private deal threads. It never includes campaign rooms or announcements.
export async function listBrandPrivateInbox(
  client: SupabaseClient<Database>,
  workspaceId: string,
  options: { before?: BrandInboxCursor | null; limit?: number } = {},
): Promise<BrandInboxPage> {
  const before = options.before ?? null;
  const limit = options.limit ?? 20;
  if (!uuid.test(workspaceId) || !Number.isInteger(limit) || limit < 1 || limit > 49
      || (before !== null && (!uuid.test(before.dealId)
        || !Number.isFinite(Date.parse(before.activityAt))))) {
    throw new Error("Invalid Brand Inbox page request.");
  }
  const pendingClient = client as unknown as SupabaseClient<PendingDatabase>;
  const { data, error } = await pendingClient.rpc("list_brand_private_inbox", {
    p_workspace_id: workspaceId.toLowerCase(),
    p_before_at: before?.activityAt ?? null,
    p_before_id: before?.dealId.toLowerCase() ?? null,
    p_limit: limit + 1,
  });
  if (error) throw error;
  if (!Array.isArray(data) || data.length > limit + 1 || data.some((row) =>
    !uuid.test(row.deal_id) || !uuid.test(row.campaign_id)
    || !uuid.test(row.creator_profile_id)
    || !Number.isInteger(row.campaign_version) || row.campaign_version < 1
    || !kinds.has(row.campaign_type) || !stages.has(row.deal_stage)
    || !origins.has(row.deal_origin)
    || typeof row.creator_handle !== "string"
    || typeof row.creator_display_name !== "string"
    || !Number.isFinite(Date.parse(row.accepted_at))
    || !Number.isFinite(Date.parse(row.activity_at))
    || (row.last_message_at !== null
      && !Number.isFinite(Date.parse(row.last_message_at)))
    || (row.last_message_preview !== null
      && (typeof row.last_message_preview !== "string"
        || Array.from(row.last_message_preview).length > 160))
    || (row.last_message_sender_role !== null
      && !["creator", "brand"].includes(row.last_message_sender_role)))) {
    throw new Error("Brand Inbox was not confirmed by the server.");
  }
  const conversations = data.slice(0, limit);
  const last = conversations.at(-1);
  return {
    conversations,
    nextCursor: data.length > limit && last
      ? { activityAt: last.activity_at, dealId: last.deal_id }
      : null,
  };
}

// RLS restricts both reads: membership rows to the current user and
// workspaces to active members. A readable profile supplies the display name.
export async function listActiveBrandInboxWorkspaces(
  client: SupabaseClient<Database>, userId: string,
): Promise<BrandInboxWorkspace[]> {
  if (!uuid.test(userId)) throw new Error("Invalid user ID.");
  const memberships = await client.from("brand_memberships")
    .select("workspace_id").eq("user_id", userId).is("revoked_at", null);
  if (memberships.error) throw memberships.error;
  const ids = [...new Set((memberships.data ?? []).map((row) => row.workspace_id))];
  if (ids.length === 0) return [];
  const workspaces = await client.from("brand_workspaces")
    .select("id,profile_id").in("id", ids);
  if (workspaces.error) throw workspaces.error;
  if (!workspaces.data || workspaces.data.length !== ids.length) {
    throw new Error("Brand workspace membership could not be confirmed.");
  }
  const profiles = await client.from("profiles")
    .select("id,display_name").in("id", workspaces.data.map((row) => row.profile_id));
  if (profiles.error) throw profiles.error;
  const names = new Map((profiles.data ?? []).map((row) => [row.id, row.display_name]));
  return workspaces.data.map((row) => ({
    id: row.id,
    name: names.get(row.profile_id) ?? `Brand workspace ${row.id.slice(0, 8)}`,
  }));
}

export async function loadBrandDealConversationContext(
  client: SupabaseClient<Database>, workspaceId: string, dealId: string,
): Promise<{ campaignId: string; creatorName: string; campaignTitle: string }> {
  if (!uuid.test(workspaceId) || !uuid.test(dealId)) {
    throw new Error("Invalid deal conversation.");
  }
  const pendingClient = client as unknown as SupabaseClient<PendingDatabase>;
  const { data: deal, error } = await pendingClient.from("deals")
    .select("campaign_id,campaign_version,creator_profile_id,brand_workspace_id")
    .eq("id", dealId.toLowerCase()).single();
  if (error) throw error;
  if (!deal || deal.brand_workspace_id !== workspaceId.toLowerCase()) {
    throw new Error("Deal conversation is unavailable.");
  }
  // Recheck active private-thread membership through the same server-owned
  // gate used by message reads before returning any conversation context.
  const { error: membershipError } = await client.rpc("list_deal_private_messages", {
    p_deal_id: dealId.toLowerCase(), p_limit: 1,
  });
  if (membershipError) throw membershipError;
  const [creator, version] = await Promise.all([
    client.from("profiles").select("display_name")
      .eq("id", deal.creator_profile_id).maybeSingle(),
    client.from("campaign_versions").select("title")
      .eq("campaign_id", deal.campaign_id)
      .eq("version", deal.campaign_version).single(),
  ]);
  if (creator.error) throw creator.error;
  if (version.error) throw version.error;
  return {
    campaignId: deal.campaign_id,
    creatorName: creator.data?.display_name ?? "Creator",
    campaignTitle: version.data?.title || "Campaign",
  };
}
