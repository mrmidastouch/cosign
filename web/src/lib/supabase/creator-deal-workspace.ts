import type { SupabaseClient } from "@supabase/supabase-js";
import type { Database } from "./database.types";
import type { CampaignDeliverableItem, CampaignType } from "./campaigns";
import type { CreatorDealStage } from "./creator-deals";
import type { SocialPlatform } from "./applications";

export type CreatorDealWorkspaceExample = {
  position: number;
  reference_url: string | null;
  note: string | null;
};

export type CreatorDealWorkspaceImage = {
  position: number;
  storage_path: string;
};

export type CreatorDealWorkspaceUGCDetails = {
  posting_model: string | null;
  required_platform: string | null;
  usage_terms: string | null;
  revision_rounds: number | null;
  creator_account_setup: "new_account" | "existing_account" | null;
  follower_minimum: number | null;
  account_age_minimum: "none" | "3_months" | "6_months" | "1_year" | null;
};

type CreatorDealWorkspaceShopDetails = Pick<Database["public"]["Tables"]["campaign_shop_details"]["Row"],
  "product_name" | "shop_product_url" | "product_video_url">;

type CreatorDealWorkspaceMetaAdsDetails = Pick<Database["public"]["Tables"]["campaign_meta_ads_details"]["Row"],
  "creative_scope" | "planned_ad_budget_minor" | "ad_budget_currency_code" | "usage_terms">;

export type CreatorDealWorkspace = {
  deal_id: string;
  campaign_id: string;
  campaign_version: number;
  accepted_at: string;
  deal_stage: CreatorDealStage;
  deal_origin: "campaign_application" | "brand_outreach";
  campaign_type: CampaignType;
  title: string | null;
  brand_profile_id: string;
  brand_handle: string;
  brand_display_name: string;
  brand_avatar_path: string | null;
  brief: string | null;
  requirements: string | null;
  deliverables_summary: string | null;
  deliverable_items: CampaignDeliverableItem[];
  required_two_account_platforms: SocialPlatform[];
  rights_summary: string | null;
  account_requirements: string | null;
  due_at: string | null;
  examples: CreatorDealWorkspaceExample[];
  shop_images: CreatorDealWorkspaceImage[];
  ugc_details?: CreatorDealWorkspaceUGCDetails | null;
  flat_pay_minor?: number | null;
  currency_code?: string | null;
  commission_terms?: string | null;
  product_terms?: string | null;
  reimbursement_terms?: string | null;
  shop_details?: CreatorDealWorkspaceShopDetails | null;
  meta_ads_details?: CreatorDealWorkspaceMetaAdsDetails | null;
};

export type CreatorDealWorkspaceMedia = {
  brandAvatarUrl: string | null;
  shopImageUrls: string[];
};

type WorkspaceDatabase = Omit<Database, "public"> & {
  public: Omit<Database["public"], "Functions"> & {
    Functions: Omit<Database["public"]["Functions"], "get_creator_deal_workspace"> & {
      get_creator_deal_workspace: {
        Args: { p_deal_id: string };
        Returns: CreatorDealWorkspace[];
      };
    };
  };
};

const uuid = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;
const stages = new Set<CreatorDealStage>([
  "accepted_or_outreach", "contract_pending", "signed_pre_start",
  "in_progress", "creator_marked_complete", "brand_dispute", "approved",
  "payment_due", "payment_in_progress", "completed", "read_only_archive",
]);
const campaignTypes = new Set<CampaignType>(["tiktok_shop", "ugc", "meta_ads"]);
const dealOrigins = new Set(["campaign_application", "brand_outreach"]);
const socialPlatforms = new Set<SocialPlatform>([
  "tiktok", "tiktok_shop", "instagram", "facebook", "youtube",
]);

function isNullableString(value: unknown): value is string | null {
  return value === null || typeof value === "string";
}

function isNullableMinorAmount(value: unknown): boolean {
  return value === null || (typeof value === "number" && Number.isSafeInteger(value) && value >= 0);
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return value !== null && typeof value === "object" && !Array.isArray(value);
}

function isExample(value: unknown): value is CreatorDealWorkspaceExample {
  return isRecord(value) && Number.isInteger(value.position) &&
    Number(value.position) >= 1 && isNullableString(value.reference_url) &&
    isNullableString(value.note);
}

function isShopImage(value: unknown): value is CreatorDealWorkspaceImage {
  return isRecord(value) && Number.isInteger(value.position) &&
    Number(value.position) >= 1 && typeof value.storage_path === "string";
}

function isUGCDetails(value: unknown): value is CreatorDealWorkspaceUGCDetails | null | undefined {
  if (value === undefined || value === null) return true;
  if (!isRecord(value)) return false;
  const setup = value.creator_account_setup;
  const age = value.account_age_minimum;
  const followers = value.follower_minimum;
  return isNullableString(value.posting_model) &&
    isNullableString(value.required_platform) &&
    isNullableString(value.usage_terms) &&
    (value.revision_rounds === null || Number.isInteger(value.revision_rounds)) &&
    (setup === null || setup === "new_account" || setup === "existing_account") &&
    (followers === null || (Number.isSafeInteger(followers) && Number(followers) >= 0 &&
      Number(followers) <= 100_000_000)) &&
    (age === null || age === "none" || age === "3_months" || age === "6_months" || age === "1_year") &&
    !(setup === "new_account" && age !== null);
}

function isShopDetails(value: unknown): boolean {
  return value == null || (isRecord(value) && isNullableString(value.product_name)
    && isNullableString(value.shop_product_url) && isNullableString(value.product_video_url));
}

function isMetaAdsDetails(value: unknown): boolean {
  return value == null || (isRecord(value) && isNullableString(value.creative_scope)
    && isNullableString(value.usage_terms) && isNullableMinorAmount(value.planned_ad_budget_minor)
    && isNullableString(value.ad_budget_currency_code));
}

function isDeliverableItem(value: unknown): value is CampaignDeliverableItem {
  return isRecord(value) && typeof value.id === "string" && uuid.test(value.id) &&
    typeof value.title === "string" && value.title.trim().length > 0 &&
    value.title.length <= 120 && (value.instructions == null ||
      (typeof value.instructions === "string" && value.instructions.length <= 2000));
}

function isRequiredAccountPlatformArray(value: unknown): value is SocialPlatform[] {
  return Array.isArray(value) && value.length <= 5 &&
    new Set(value).size === value.length && value.every((platform: unknown) =>
      typeof platform === "string" && socialPlatforms.has(platform as SocialPlatform));
}

function isWorkspace(value: unknown, dealId: string): value is CreatorDealWorkspace {
  return isRecord(value) && value.deal_id === dealId &&
    uuid.test(String(value.campaign_id)) &&
    Number.isInteger(value.campaign_version) && Number(value.campaign_version) > 0 &&
    Number.isFinite(Date.parse(String(value.accepted_at))) &&
    stages.has(value.deal_stage as CreatorDealStage) &&
    dealOrigins.has(String(value.deal_origin)) &&
    campaignTypes.has(value.campaign_type as CampaignType) &&
    uuid.test(String(value.brand_profile_id)) &&
    typeof value.brand_handle === "string" &&
    typeof value.brand_display_name === "string" &&
    isNullableString(value.title) && isNullableString(value.brand_avatar_path) &&
    isNullableString(value.brief) && isNullableString(value.requirements) &&
    isNullableString(value.deliverables_summary) &&
    Array.isArray(value.deliverable_items) && value.deliverable_items.length <= 50 &&
    value.deliverable_items.every(isDeliverableItem) &&
    isRequiredAccountPlatformArray(value.required_two_account_platforms ?? []) &&
    isNullableString(value.rights_summary) &&
    isNullableString(value.account_requirements) &&
    isUGCDetails(value.ugc_details) &&
    isNullableMinorAmount(value.flat_pay_minor ?? null) &&
    isNullableString(value.currency_code ?? null) &&
    isNullableString(value.commission_terms ?? null) &&
    isNullableString(value.product_terms ?? null) &&
    isNullableString(value.reimbursement_terms ?? null) &&
    isShopDetails(value.shop_details) && (value.shop_details == null || value.campaign_type === "tiktok_shop") &&
    isMetaAdsDetails(value.meta_ads_details) && (value.meta_ads_details == null || value.campaign_type === "meta_ads") &&
    isNullableString(value.due_at) &&
    (value.due_at === null || Number.isFinite(Date.parse(String(value.due_at)))) &&
    Array.isArray(value.examples) && value.examples.every(isExample) &&
    Array.isArray(value.shop_images) && value.shop_images.every(isShopImage);
}

export async function getCreatorDealWorkspace(
  client: SupabaseClient<Database>, dealId: string,
): Promise<CreatorDealWorkspace | null> {
  if (!uuid.test(dealId)) return null;
  const normalizedId = dealId.toLowerCase();
  const pendingClient = client as unknown as SupabaseClient<WorkspaceDatabase>;
  const { data, error } = await pendingClient.rpc("get_creator_deal_workspace", {
    p_deal_id: normalizedId,
  });
  if (error?.code === "42501" && error.message === "creator_deal_unavailable") return null;
  if (error) throw error;
  if (!Array.isArray(data) || data.length > 1) {
    throw new Error("Deal workspace was not confirmed by the server.");
  }
  if (data.length === 0) return null;
  if (!isWorkspace(data[0], normalizedId)) {
    throw new Error("Deal workspace was not confirmed by the server.");
  }
  return { ...data[0], required_two_account_platforms:
    data[0].required_two_account_platforms ?? [] };
}

function storageName(path: string | null, bucket: string, ownerId: string): string | null {
  if (!path?.startsWith(`${bucket}/${ownerId}/`)) return null;
  const name = path.slice(bucket.length + 1);
  return /^[0-9a-f-]{36}\/[0-9a-f-]{36}\.(?:jpg|jpeg|png|webp)$/i.test(name)
    ? name : null;
}

export async function getCreatorDealWorkspaceMedia(
  client: SupabaseClient<Database>, workspace: CreatorDealWorkspace,
): Promise<CreatorDealWorkspaceMedia> {
  async function sign(bucket: string, name: string | null): Promise<string | null> {
    if (!name) return null;
    try {
      const { data, error } = await client.storage.from(bucket).createSignedUrl(name, 300);
      return error ? null : data?.signedUrl ?? null;
    } catch { return null; }
  }

  const brandAvatarUrl = await sign("brand-public-media", storageName(
    workspace.brand_avatar_path, "brand-public-media", workspace.brand_profile_id,
  ));
  const imageUrls = await Promise.all(workspace.shop_images.map((image) => sign(
    "campaign-shop-media",
    storageName(image.storage_path, "campaign-shop-media", workspace.campaign_id),
  )));
  return { brandAvatarUrl, shopImageUrls: imageUrls.filter((url): url is string => url !== null) };
}
