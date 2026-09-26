import type { SupabaseClient } from "@supabase/supabase-js";
import type { Database } from "./database.types";
import type { CampaignType, CampaignApplicationIntake } from "./campaigns";

export type PublicCampaignCard = {
  campaign_id: string;
  published_version: number;
  published_at: string;
  campaign_type: CampaignType;
  application_intake: CampaignApplicationIntake;
  applications_close_at: string | null;
  title: string | null;
  deliverables_summary: string | null;
  flat_pay_minor: number | null;
  currency_code: string | null;
  commission_terms: string | null;
  product_terms: string | null;
  reimbursement_terms: string | null;
  brand_profile_id: string;
  brand_handle: string;
  brand_display_name: string;
  brand_avatar_path: string | null;
  shop_image_path: string | null;
};

export type PublicCampaignCursor = {
  publishedAt: string;
  campaignId: string;
};

export type PublicCampaignQuery = {
  kind?: CampaignType;
  search?: string;
  before?: PublicCampaignCursor;
  limit?: number;
};

export type PublicCampaignCardMedia = {
  brandAvatarUrl: string | null;
  shopImageUrl: string | null;
};

function publicMediaStorageName(path: string | null, bucket: string, ownerId: string): string | null {
  if (!path?.startsWith(`${bucket}/${ownerId}/`)) return null;
  const name = path.slice(bucket.length + 1);
  return /^[0-9a-f-]{36}\/[0-9a-f-]{36}\.(?:jpg|jpeg|png|webp)$/i.test(name)
    ? name : null;
}

export async function getPublicCampaignCardMedia(
  client: SupabaseClient<Database>,
  card: PublicCampaignCard,
  options: { brandAvatarUrl?: string | null } = {},
): Promise<PublicCampaignCardMedia> {
  async function sign(bucket: string, name: string | null): Promise<string | null> {
    if (!name) return null;
    try {
      const { data, error } = await client.storage.from(bucket).createSignedUrl(name, 300);
      return error ? null : data?.signedUrl ?? null;
    } catch {
      return null;
    }
  }
  const [brandAvatarUrl, shopImageUrl] = await Promise.all([
    "brandAvatarUrl" in options
      ? Promise.resolve(options.brandAvatarUrl ?? null)
      : sign("brand-public-media", publicMediaStorageName(
        card.brand_avatar_path, "brand-public-media", card.brand_profile_id,
      )),
    sign("campaign-shop-media", card.campaign_type === "tiktok_shop"
      ? publicMediaStorageName(card.shop_image_path, "campaign-shop-media", card.campaign_id)
      : null),
  ]);
  return { brandAvatarUrl, shopImageUrl };
}

// Generated Database types cover the live 41-migration schema. This narrow
// response shape keeps the public card RPC typed at the client boundary.
type BoardDatabase = Omit<Database, "public"> & {
  public: Omit<Database["public"], "Functions"> & {
    Functions: Omit<Database["public"]["Functions"], "list_public_campaign_cards"> & {
      list_public_campaign_cards: {
        Args: {
          p_kind?: CampaignType | null;
          p_search?: string | null;
          p_before_at?: string | null;
          p_before_id?: string | null;
          p_limit?: number;
        };
        Returns: PublicCampaignCard[];
      };
    };
  };
};

export async function listPublicCampaignCards(
  client: SupabaseClient<Database>,
  query: PublicCampaignQuery = {},
): Promise<{ cards: PublicCampaignCard[]; nextCursor: PublicCampaignCursor | null }> {
  const limit = query.limit ?? 20;
  if (!Number.isInteger(limit) || limit < 1 || limit > 50) {
    throw new Error("Choose a Board page size from 1 to 50.");
  }
  const search = query.search?.trim() || null;
  if (search && search.length > 80) {
    throw new Error("Search must be 80 characters or fewer.");
  }
  if (query.before && (!query.before.publishedAt || !query.before.campaignId)) {
    throw new Error("The Board cursor is incomplete.");
  }
  const pendingClient = client as unknown as SupabaseClient<BoardDatabase>;
  const { data, error } = await pendingClient.rpc("list_public_campaign_cards", {
    p_kind: query.kind ?? null,
    p_search: search,
    p_before_at: query.before?.publishedAt ?? null,
    p_before_id: query.before?.campaignId ?? null,
    p_limit: limit,
  });
  if (error) throw error;
  if (!Array.isArray(data)) {
    throw new Error("Board cards were not confirmed by the server.");
  }
  const last = data.at(-1);
  return {
    cards: data,
    nextCursor: data.length === limit && last
      ? { publishedAt: last.published_at, campaignId: last.campaign_id }
      : null,
  };
}
