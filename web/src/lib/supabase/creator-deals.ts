import type { SupabaseClient } from "@supabase/supabase-js";
import type { Database } from "./database.types";
import type { CampaignType } from "./campaigns";

export type CreatorDealStage =
  | "accepted_or_outreach" | "contract_pending" | "signed_pre_start"
  | "in_progress" | "creator_marked_complete" | "brand_dispute"
  | "approved" | "payment_due" | "payment_in_progress"
  | "completed" | "read_only_archive";

export type CreatorDealOrigin = "campaign_application" | "brand_outreach";

export type CreatorDealCard = {
  deal_id: string;
  campaign_id: string;
  campaign_version: number;
  accepted_at: string;
  deal_stage: CreatorDealStage;
  deal_origin: CreatorDealOrigin;
  campaign_type: CampaignType;
  title: string | null;
  brand_profile_id: string;
  brand_handle: string;
  brand_display_name: string;
  brand_avatar_path: string | null;
};

export type CreatorDealCursor = { acceptedAt: string; dealId: string };
export type CreatorDealPage = {
  deals: CreatorDealCard[];
  nextCursor: CreatorDealCursor | null;
};

type PendingDatabase = Omit<Database, "public"> & {
  public: Omit<Database["public"], "Functions"> & {
    Functions: Omit<Database["public"]["Functions"], "list_creator_deal_cards"> & {
      list_creator_deal_cards: {
        Args: {
          p_before_at?: string | null;
          p_before_id?: string | null;
          p_limit?: number;
        };
        Returns: CreatorDealCard[];
      };
    };
  };
};

const uuid = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;
const stages = new Set<CreatorDealStage>([
  "accepted_or_outreach", "contract_pending", "signed_pre_start",
  "in_progress", "creator_marked_complete", "brand_dispute",
  "approved", "payment_due", "payment_in_progress", "completed",
  "read_only_archive",
]);
const kinds = new Set<CampaignType>(["tiktok_shop", "ugc", "meta_ads"]);
const origins = new Set<CreatorDealOrigin>(["campaign_application", "brand_outreach"]);

// Migration twenty-six is hosted. The RPC scopes every row to auth.uid()
// and never returns Pending/Passed applications or Brand contract drafts.
export async function listCreatorDealPage(
  client: SupabaseClient<Database>,
  options: { before?: CreatorDealCursor | null; limit?: number } = {},
): Promise<CreatorDealPage> {
  const before = options.before ?? null;
  const limit = options.limit ?? 20;
  if (!Number.isInteger(limit) || limit < 1 || limit > 49
      || (before !== null && (!uuid.test(before.dealId)
        || !Number.isFinite(Date.parse(before.acceptedAt))))) {
    throw new Error("Invalid Creator Deals page request.");
  }
  const pendingClient = client as unknown as SupabaseClient<PendingDatabase>;
  const { data, error } = await pendingClient.rpc("list_creator_deal_cards", {
    p_before_at: before?.acceptedAt ?? null,
    p_before_id: before?.dealId.toLowerCase() ?? null,
    p_limit: limit + 1,
  });
  if (error) throw error;
  if (!Array.isArray(data) || data.length > limit + 1 || data.some((row) =>
    !uuid.test(row.deal_id) || !uuid.test(row.campaign_id)
    || !uuid.test(row.brand_profile_id)
    || !Number.isInteger(row.campaign_version) || row.campaign_version < 1
    || !Number.isFinite(Date.parse(row.accepted_at))
    || !stages.has(row.deal_stage) || !kinds.has(row.campaign_type)
    || !origins.has(row.deal_origin)
    || typeof row.brand_display_name !== "string"
    || typeof row.brand_handle !== "string")) {
    throw new Error("Creator Deals were not confirmed by the server.");
  }
  const deals = data.slice(0, limit);
  const last = deals.at(-1);
  return {
    deals,
    nextCursor: data.length > limit && last
      ? { acceptedAt: last.accepted_at, dealId: last.deal_id }
      : null,
  };
}

export async function signDealBrandAvatar(
  client: SupabaseClient<Database>, card: CreatorDealCard,
): Promise<string | null> {
  const prefix = `brand-public-media/${card.brand_profile_id}/`;
  const path = card.brand_avatar_path;
  if (!path?.startsWith(prefix)) return null;
  const name = path.slice("brand-public-media/".length);
  if (!/^[0-9a-f-]{36}\/[0-9a-f-]{36}\.(?:jpg|jpeg|png|webp)$/i.test(name)) return null;
  try {
    const { data, error } = await client.storage.from("brand-public-media")
      .createSignedUrl(name, 300);
    return error ? null : data?.signedUrl ?? null;
  } catch { return null; }
}
