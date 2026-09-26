import type { SupabaseClient } from "@supabase/supabase-js";
import type { Database } from "./database.types";
import type { PublicCampaignCard, PublicCampaignCursor } from "./public-campaign-cards";

export type PublicBrandCampaignQuery = {
  before?: PublicCampaignCursor;
  limit?: number;
};

type BrandCampaignDatabase = Omit<Database, "public"> & {
  public: Omit<Database["public"], "Functions"> & {
    Functions: Omit<Database["public"]["Functions"], "list_public_brand_campaign_cards"> & {
      list_public_brand_campaign_cards: {
        Args: {
          p_brand_handle: string;
          p_before_at?: string | null;
          p_before_id?: string | null;
          p_limit?: number;
        };
        Returns: PublicCampaignCard[];
      };
    };
  };
};

// This anonymous read uses its own bounded, handle-scoped RPC. It never scans
// a Board page and filters it locally, which could silently omit campaigns.
export async function listPublicBrandCampaignCards(
  client: SupabaseClient<Database>,
  brandHandle: string,
  query: PublicBrandCampaignQuery = {},
): Promise<{ cards: PublicCampaignCard[]; nextCursor: PublicCampaignCursor | null }> {
  if (!brandHandle || brandHandle.length > 80 || brandHandle !== brandHandle.trim()) {
    throw new Error("Enter a valid Brand handle.");
  }
  const limit = query.limit ?? 12;
  if (!Number.isInteger(limit) || limit < 1 || limit > 20) {
    throw new Error("Choose a Brand campaign page size from 1 to 20.");
  }
  if (query.before && (!query.before.publishedAt || !query.before.campaignId)) {
    throw new Error("The Brand campaign cursor is incomplete.");
  }
  if (query.before && (!Number.isFinite(Date.parse(query.before.publishedAt))
      || !/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i
        .test(query.before.campaignId))) {
    throw new Error("The Brand campaign cursor is invalid.");
  }

  const pendingClient = client as unknown as SupabaseClient<BrandCampaignDatabase>;
  const { data, error } = await pendingClient.rpc("list_public_brand_campaign_cards", {
    p_brand_handle: brandHandle,
    p_before_at: query.before?.publishedAt ?? null,
    p_before_id: query.before?.campaignId ?? null,
    p_limit: limit + 1,
  });
  if (error) throw error;
  if (!Array.isArray(data)) {
    throw new Error("Brand campaigns were not confirmed by the server.");
  }

  const cards = data.slice(0, limit);
  const last = cards.at(-1);
  return {
    cards,
    nextCursor: data.length > limit && last
      ? { publishedAt: last.published_at, campaignId: last.campaign_id }
      : null,
  };
}
