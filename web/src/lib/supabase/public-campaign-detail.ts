import type { SupabaseClient } from "@supabase/supabase-js";
import type { Database } from "./database.types";
import type {
  CampaignApplicationIntake, CampaignDeliverableItem, CampaignType,
} from "./campaigns";
import type { SocialPlatform } from "./applications";
import { hasValidUgcEligibility } from "../ugc-account-requirements.ts";
import { withBoardReadTimeout } from "../creator-board-read-timeout.ts";

export type PublicCampaignDetail = {
  campaign_id: string;
  published_version: number;
  published_at: string;
  campaign_type: CampaignType;
  application_intake: CampaignApplicationIntake;
  applications_close_at: string | null;
  brand_profile_id: string;
  brand_handle: string;
  brand_display_name: string;
  brand_avatar_path: string | null;
  title: string | null;
  brief: string | null;
  requirements: string | null;
  deliverables_summary: string | null;
  deliverable_items: CampaignDeliverableItem[];
  required_two_account_platforms: SocialPlatform[];
  rights_summary: string | null;
  account_requirements: string | null;
  flat_pay_minor: number | null;
  currency_code: string | null;
  commission_terms: string | null;
  product_terms: string | null;
  reimbursement_terms: string | null;
  due_at: string | null;
  examples: { position: number; reference_url: string | null; note: string | null }[];
  shop: { product_name: string | null; shop_product_url: string | null;
    product_video_url: string | null; images: { position: number; storage_path: string }[] } | null;
  ugc: { posting_model: string | null; required_platform: string | null;
    usage_terms: string | null; revision_rounds: number | null;
    creator_account_setup?: string | null; follower_minimum?: number | null;
    account_age_minimum?: string | null } | null;
  meta_ads: { creative_scope: string | null; planned_ad_budget_minor: number | null;
    ad_budget_currency_code: string | null; usage_terms: string | null } | null;
};

export type PublicCampaignDetailMedia = {
  brandAvatarUrl: string | null;
  shopImageUrls: string[];
};

type DetailDatabase = Omit<Database, "public"> & {
  public: Omit<Database["public"], "Functions"> & {
    Functions: Omit<Database["public"]["Functions"], "get_public_campaign_detail"> & {
      get_public_campaign_detail: {
        Args: { p_campaign_id: string; p_expected_published_version?: number };
        Returns: PublicCampaignDetail | null;
      };
    };
  };
};

const uuidPattern = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;

function isDeliverableItem(value: unknown): value is CampaignDeliverableItem {
  if (value === null || typeof value !== "object" || Array.isArray(value)) return false;
  const item = value as CampaignDeliverableItem;
  return typeof item.id === "string" && uuidPattern.test(item.id) &&
    typeof item.title === "string" && item.title.trim().length > 0 &&
    item.title.length <= 120 && (item.instructions == null ||
      (typeof item.instructions === "string" && item.instructions.length <= 2000));
}

function publicMediaStorageName(path: string | null, bucket: string, ownerId: string): string | null {
  if (!path?.startsWith(`${bucket}/${ownerId}/`)) return null;
  const name = path.slice(bucket.length + 1);
  return /^[0-9a-f-]{36}\/[0-9a-f-]{36}\.(?:jpg|jpeg|png|webp)$/i.test(name)
    ? name : null;
}

export async function getPublicCampaignDetail(
  client: SupabaseClient<Database>,
  campaignId: string,
  expectedPublishedVersion?: number,
  timeoutMs?: number,
): Promise<PublicCampaignDetail | null> {
  if (!uuidPattern.test(campaignId) || (expectedPublishedVersion !== undefined &&
      (!Number.isSafeInteger(expectedPublishedVersion) || expectedPublishedVersion < 1))) return null;
  const normalizedId = campaignId.toLowerCase();
  const pendingClient = client as unknown as SupabaseClient<DetailDatabase>;
  const args = expectedPublishedVersion === undefined
    ? { p_campaign_id: normalizedId }
    : { p_campaign_id: normalizedId, p_expected_published_version: expectedPublishedVersion };
  const { data, error } = await withBoardReadTimeout(
    Promise.resolve(pendingClient.rpc("get_public_campaign_detail", args)), timeoutMs,
  );
  if (error) throw error;
  if (data === null) return null;
  if (typeof data !== "object" || data.campaign_id !== normalizedId
      || !Number.isInteger(data.published_version)
      || !["tiktok_shop", "ugc", "meta_ads"].includes(data.campaign_type)
      || !Array.isArray(data.deliverable_items) || data.deliverable_items.length > 50
      || !data.deliverable_items.every(isDeliverableItem)
      || !Array.isArray(data.required_two_account_platforms ?? [])
      || (data.required_two_account_platforms ?? []).length > 5
      || new Set(data.required_two_account_platforms ?? []).size !==
        (data.required_two_account_platforms ?? []).length
      || !(data.required_two_account_platforms ?? []).every((platform) =>
        ["tiktok", "tiktok_shop", "instagram", "facebook", "youtube"].includes(platform))
      || !hasValidUgcEligibility(data.ugc)) {
    throw new Error("Published campaign detail was not confirmed by the server.");
  }
  return { ...data, required_two_account_platforms: data.required_two_account_platforms ?? [] };
}

export async function getPublicCampaignDetailMedia(
  client: SupabaseClient<Database>,
  detail: PublicCampaignDetail,
  timeoutMs?: number,
): Promise<PublicCampaignDetailMedia> {
  async function sign(bucket: string, name: string | null): Promise<string | null> {
    if (!name) return null;
    try {
      const { data, error } = await withBoardReadTimeout(
        client.storage.from(bucket).createSignedUrl(name, 300), timeoutMs,
      );
      return error ? null : data?.signedUrl ?? null;
    } catch {
      return null;
    }
  }
  const brandAvatar = sign("brand-public-media", publicMediaStorageName(
    detail.brand_avatar_path, "brand-public-media", detail.brand_profile_id,
  ));
  const imageUrls = detail.campaign_type === "tiktok_shop" ? detail.shop?.images ?? [] : [];
  const [brandAvatarUrl, signed] = await Promise.all([brandAvatar, Promise.all(imageUrls.map((image) => sign(
    "campaign-shop-media",
    publicMediaStorageName(image.storage_path, "campaign-shop-media", detail.campaign_id),
  )))]);
  return { brandAvatarUrl, shopImageUrls: signed.filter((url): url is string => url !== null) };
}
