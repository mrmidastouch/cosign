import type { SupabaseClient } from "@supabase/supabase-js";
import type { Database, Json } from "./database.types";
import type { ApplicationState, SocialConnectionState, SocialPlatform } from "./applications";
import type { ApplicationPassAttempt } from "../application-pass-session";
import type { ApplicationAcceptAttempt } from "../application-accept-session";
import type { ApplicationReviewAttempt } from "../application-review-session";
import type { CampaignType, CampaignDeliverableItem, CampaignSnapshot } from "./campaigns";
import { formatMinorCurrency } from "../money-format.mjs";
import { findAssignedBrandCampaignSummary } from "./brand-campaign-summaries.ts";
import { emptyCampaignFinancialTerms, loadCampaignVersionFinancialTerms } from "./campaign-financial-terms.ts";
import { hasValidUgcEligibility } from "../ugc-account-requirements.ts";

export type ApplicantFilter = "all" | "to_review" | ApplicationState;
export type ApplicantAccountEvidence = {
  position: number;
  platform: SocialPlatform;
  display_handle: string | null;
  state: SocialConnectionState;
  ownership_verified_at: string | null;
  last_synced_at: string | null;
};
export type BrandApplicant = {
  application_id: string;
  campaign_id: string;
  campaign_version: number;
  application_state: ApplicationState;
  pitch: string | null;
  submitted_at: string;
  creator_profile_id: string;
  creator_handle: string | null;
  creator_display_name: string | null;
  creator_avatar_path: string | null;
  creator_bio: string | null;
  creator_experience: string | null;
  creator_niches: string[] | null;
  creator_signature: string[] | null;
  creator_work_example_urls: string[] | null;
  selected_accounts: ApplicantAccountEvidence[];
};
export type ApplicantCursor = { submittedAt: string; applicationId: string };
export type ApplicantPage = { applicants: BrandApplicant[]; nextCursor: ApplicantCursor | null };
export type BrandApplicantBrief = {
  campaign_id: string;
  campaign_version: number;
  kind: CampaignType;
  title: string | null;
  brief: string | null;
  requirements: string | null;
  deliverables_summary: string | null;
  deliverable_items: CampaignDeliverableItem[];
  required_two_account_platforms: SocialPlatform[];
  rights_summary: string | null;
  account_requirements: string | null;
  can_view_budget: boolean;
  flat_pay_minor: number | null;
  currency_code: string | null;
  commission_terms: string | null;
  product_terms: string | null;
  reimbursement_terms: string | null;
  due_at: string | null;
  examples: { position: number; reference_url: string | null; note: string | null }[];
  shop: {
    product_name: string | null;
    shop_product_url: string | null;
    product_video_url: string | null;
    image_urls: string[];
  } | null;
  ugc: Extract<CampaignSnapshot, { kind: "ugc" }>["details"];
  meta_ads: {
    creative_scope: string | null;
    planned_ad_budget_minor: number | null;
    ad_budget_currency_code: string | null;
    usage_terms: string | null;
  } | null;
};

export type ApplicantBriefStatus = "idle" | "loading" | "ready" | "error";

// Brand acceptance must be tied to the immutable brief version this Creator
// applied to, which can differ from the campaign's current published version.
export function applicantBriefConfirmedForDecision(
  brief: BrandApplicantBrief | null,
  status: ApplicantBriefStatus,
  campaignId: string,
  applicationVersion: number,
): boolean {
  return status === "ready" && brief !== null
    && brief.campaign_id === campaignId
    && brief.campaign_version === applicationVersion;
}

type PendingDatabase = Omit<Database, "public"> & {
  public: Omit<Database["public"], "Functions"> & {
    Functions: Omit<Database["public"]["Functions"], "get_brand_applicant" | "list_brand_applicants" | "pass_campaign_application" | "accept_campaign_application" | "mark_campaign_application_under_review"> & {
      get_brand_applicant: {
        Args: { p_application_id: string; p_campaign_id: string };
        Returns: BrandApplicant[];
      };
      list_brand_applicants: {
        Args: {
          p_campaign_id: string;
          p_campaign_version?: number | null;
          p_filter?: ApplicantFilter;
          p_search?: string | null;
          p_before_at?: string | null;
          p_before_id?: string | null;
          p_limit?: number;
        };
        Returns: BrandApplicant[];
      };
      pass_campaign_application: {
        Args: {
          p_application_id: string;
          p_expected_state: ApplicationPassAttempt["expectedState"];
          p_request_id: string;
        };
        Returns: ApplicationState;
      };
      accept_campaign_application: {
        Args: {
          p_application_id: string;
          p_expected_state: ApplicationAcceptAttempt["expectedState"];
          p_request_id: string;
        };
        Returns: string;
      };
      mark_campaign_application_under_review: {
        Args: {
          p_application_id: string;
          p_brand_workspace_id: string;
          p_campaign_version: number;
          p_expected_state: ApplicationReviewAttempt["expectedState"];
          p_request_id: string;
        };
        Returns: ApplicationState;
      };
    };
  };
};

type CampaignVersionTable = Database["public"]["Tables"]["campaign_versions"];
type ApplicantBriefDatabase = Omit<Database, "public"> & {
  public: Omit<Database["public"], "Tables"> & {
    Tables: Omit<Database["public"]["Tables"], "campaign_versions"> & {
      campaign_versions: Omit<CampaignVersionTable, "Row" | "Insert" | "Update"> & {
        Row: CampaignVersionTable["Row"] & { required_two_account_platforms: string[] };
        Insert: CampaignVersionTable["Insert"] & { required_two_account_platforms?: string[] };
        Update: CampaignVersionTable["Update"] & { required_two_account_platforms?: string[] };
      };
    };
  };
};

const uuid = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;
const filters = new Set<ApplicantFilter>([
  "all", "to_review", "submitted", "under_review", "accepted", "passed",
  "withdrawn_by_creator", "campaign_closed",
]);
const platforms = new Set<SocialPlatform>([
  "tiktok", "tiktok_shop", "instagram", "facebook", "youtube",
]);
const applicationStates = new Set<ApplicationState>([
  "submitted", "under_review", "accepted", "passed", "withdrawn_by_creator", "campaign_closed",
]);

export function isBrandApplicantAccessError(error: unknown): boolean {
  if (typeof error !== "object" || error === null || !("code" in error)) return false;
  const code = error.code;
  return typeof code === "string"
    && ["42501", "28000", "PGRST301", "PGRST302", "PGRST303"].includes(code);
}

const connectionStates = new Set<SocialConnectionState>([
  "authorization_pending", "connected", "sync_pending", "healthy",
  "permission_limited", "disconnected", "revoked", "provider_unavailable",
]);
const campaignKinds = new Set<CampaignType>(["tiktok_shop", "ugc", "meta_ads"]);
const socialPlatforms = new Set<SocialPlatform>(["tiktok", "tiktok_shop", "instagram", "facebook", "youtube"]);

type ApplicantHeadingRow = Pick<CampaignVersionTable["Row"], "campaign_id" | "kind" | "version" |
  "title" | "deliverables_summary">;
type ApplicantBriefRow = ApplicantHeadingRow & Pick<CampaignVersionTable["Row"], "brief" | "requirements" |
  "deliverable_items" | "rights_summary" | "account_requirements" | "due_at"> & { required_two_account_platforms: string[] };
const applicantUgcColumns = "posting_model,required_platform,usage_terms,revision_rounds,creator_account_setup,follower_minimum,account_age_minimum";

export async function loadBrandApplicantAccess(
  client: SupabaseClient<Database>, userId: string, workspaceId: string, campaignId: string,
) {
  if (!uuid.test(userId) || !uuid.test(workspaceId) || !uuid.test(campaignId)) return null;
  const workspace = workspaceId.toLowerCase();
  const id = campaignId.toLowerCase();
  const [membership, campaign] = await Promise.all([
    client.from("brand_memberships").select("role,revoked_at")
      .eq("workspace_id", workspace).eq("user_id", userId.toLowerCase()).maybeSingle(),
    client.from("campaigns").select("id,brand_workspace_id,kind,state,published_version,application_intake,applications_close_at")
      .eq("id", id).eq("brand_workspace_id", workspace).maybeSingle(),
  ]);
  if (membership.error) throw membership.error;
  if (campaign.error) throw campaign.error;
  if (!membership.data || membership.data.revoked_at !== null || !campaign.data ||
      campaign.data.id !== id || campaign.data.brand_workspace_id !== workspace) return null;
  const workspaceOwner = membership.data.role === "owner";
  const assignment = workspaceOwner ? null : await findAssignedBrandCampaignSummary(client, workspace, id);
  if (!workspaceOwner && assignment?.review_applications_visible !== true) return null;
  return { campaign: campaign.data, assignment, workspaceOwner,
    canViewBudget: workspaceOwner || assignment?.budget_visible === true };
}

export async function loadBrandApplicantCampaignHeading(
  client: SupabaseClient<Database>, campaignId: string, campaignVersion: number, canViewBudget: boolean,
) {
  const id = campaignId.toLowerCase();
  const columns = "campaign_id,kind,version,title,deliverables_summary";
  const [{ data, error }, financials] = await Promise.all([
    client.from("campaign_versions").select<typeof columns, ApplicantHeadingRow>(columns)
      .eq("campaign_id", id).eq("version", campaignVersion).maybeSingle(),
    canViewBudget ? loadCampaignVersionFinancialTerms(client, id, campaignVersion) : null,
  ]);
  if (error) throw error;
  if (!data || data.campaign_id !== id || data.version !== campaignVersion) return null;
  let compensation: string | null = null;
  if (financials) {
    const flatFee = formatMinorCurrency(financials.flat_pay_minor, financials.currency_code, "en-US");
    compensation = [flatFee ? `${flatFee} flat fee` : null, financials.commission_terms,
      financials.product_terms, financials.reimbursement_terms]
      .filter((part): part is string => typeof part === "string" && part.trim().length > 0)
      .join(" · ") || "To be agreed";
  }
  return { kind: data.kind, title: data.title, deliverablesSummary: data.deliverables_summary, compensation };
}

function validDeliverables(value: Json): CampaignDeliverableItem[] {
  if (!Array.isArray(value) || value.length > 50) {
    throw new Error("Campaign brief deliverables were not confirmed by the server.");
  }
  return value.map((item) => {
    if (item === null || typeof item !== "object" || Array.isArray(item)
        || typeof item.id !== "string" || !uuid.test(item.id)
        || typeof item.title !== "string" || !item.title.trim()
        || item.title.length > 120
        || (item.instructions != null && (typeof item.instructions !== "string"
          || item.instructions.length > 2000))) {
      throw new Error("Campaign brief deliverables were not confirmed by the server.");
    }
    return { id: item.id, title: item.title, instructions: item.instructions ?? null };
  });
}

function productImageObjectName(path: string, campaignId: string): string | null {
  const prefix = `campaign-shop-media/${campaignId}/`;
  if (!path.startsWith(prefix)) return null;
  const name = path.slice("campaign-shop-media/".length);
  return /^[0-9a-f-]{36}\/[0-9a-f-]{36}\.(?:jpg|jpeg|png|webp)$/i.test(name)
    ? name : null;
}

function validApplicant(
  row: BrandApplicant, campaignId: string, version: number | null,
): boolean {
  return uuid.test(row.application_id) && row.campaign_id === campaignId
    && uuid.test(row.creator_profile_id)
    && Number.isInteger(row.campaign_version) && row.campaign_version > 0
    && (version === null || row.campaign_version === version)
    && applicationStates.has(row.application_state)
    && Number.isFinite(Date.parse(row.submitted_at))
    && Array.isArray(row.selected_accounts) && row.selected_accounts.length <= 10
    && row.selected_accounts.every((account) =>
      Number.isInteger(account.position) && account.position > 0
      && platforms.has(account.platform) && connectionStates.has(account.state));
}

// Migration twenty-two is hosted. The server checks active Brand
// membership before returning any row, including selected account evidence.
export async function listBrandApplicantPage(
  client: SupabaseClient<Database>,
  campaignId: string,
  options: {
    version?: number | null;
    filter?: ApplicantFilter;
    search?: string;
    before?: ApplicantCursor | null;
    limit?: number;
  } = {},
): Promise<ApplicantPage> {
  const version = options.version ?? null;
  const filter = options.filter ?? "all";
  const search = options.search ?? "";
  const before = options.before ?? null;
  const limit = options.limit ?? 20;
  if (!uuid.test(campaignId) || !filters.has(filter)
      || (version !== null && (!Number.isInteger(version) || version < 1))
      || search.length > 80 || search !== search.trim() || /[\x00-\x1f]/.test(search)
      || !Number.isInteger(limit) || limit < 1 || limit > 49
      || (before !== null && (!uuid.test(before.applicationId)
        || !Number.isFinite(Date.parse(before.submittedAt))))) {
    throw new Error("Invalid Brand applicant page request.");
  }
  const normalizedId = campaignId.toLowerCase();
  const pendingClient = client as unknown as SupabaseClient<PendingDatabase>;
  const { data, error } = await pendingClient.rpc("list_brand_applicants", {
    p_campaign_id: normalizedId,
    p_campaign_version: version,
    p_filter: filter,
    p_search: search || null,
    p_before_at: before?.submittedAt ?? null,
    p_before_id: before?.applicationId.toLowerCase() ?? null,
    p_limit: limit + 1,
  });
  if (error) throw error;
  if (!Array.isArray(data) || data.length > limit + 1 || data.some((row) =>
    !validApplicant(row, normalizedId, version))) {
    throw new Error("Brand applicant page was not confirmed by the server.");
  }
  const applicants = data.slice(0, limit);
  const last = applicants.at(-1);
  return {
    applicants,
    nextCursor: data.length > limit && last
      ? { submittedAt: last.submitted_at, applicationId: last.application_id }
      : null,
  };
}

// Migration thirty-four is hosted. An active Brand member can resolve one
// exact application without walking an arbitrarily long applicant queue.
export async function getBrandApplicantDetail(
  client: SupabaseClient<Database>, campaignId: string, applicationId: string,
): Promise<BrandApplicant | null> {
  if (!uuid.test(campaignId) || !uuid.test(applicationId)) {
    throw new Error("Invalid Brand applicant detail request.");
  }
  const normalizedCampaign = campaignId.toLowerCase();
  const normalizedApplication = applicationId.toLowerCase();
  const pendingClient = client as unknown as SupabaseClient<PendingDatabase>;
  const { data, error } = await pendingClient.rpc("get_brand_applicant", {
    p_application_id: normalizedApplication,
    p_campaign_id: normalizedCampaign,
  });
  if (error) throw error;
  if (!Array.isArray(data) || data.length > 1 || data.some((row) =>
    row.application_id !== normalizedApplication
    || !validApplicant(row, normalizedCampaign, null))) {
    throw new Error("Brand applicant detail was not confirmed by the server.");
  }
  return data[0] ?? null;
}

// Resolve the exact application and its immutable brief under the viewer's
// current review and budget grants. Request no financial columns without it.
export async function loadBrandApplicantBrief(
  client: SupabaseClient<Database>, campaignId: string, workspaceId: string,
  applicationId: string, expectedVersion: number, expectedUserId: string,
  includeBudget = true, accessToken?: string,
): Promise<BrandApplicantBrief> {
  if (!uuid.test(campaignId) || !uuid.test(workspaceId) || !uuid.test(applicationId)
      || !uuid.test(expectedUserId) || !Number.isInteger(expectedVersion) || expectedVersion < 1) {
    throw new Error("Invalid applicant brief request.");
  }
  const normalizedCampaign = campaignId.toLowerCase();
  const normalizedWorkspace = workspaceId.toLowerCase();
  const normalizedApplication = applicationId.toLowerCase();
  const { data: auth, error: authError } = await client.auth.getUser(accessToken);
  if (authError) throw authError;
  if (auth.user?.id.toLowerCase() !== expectedUserId.toLowerCase()) {
    throw { code: "42501", message: "The application brief is unavailable." };
  }
  const access = await loadBrandApplicantAccess(client, auth.user.id, normalizedWorkspace, normalizedCampaign);
  if (!access) throw { code: "42501", message: "The application brief is unavailable." };
  const applicant = await getBrandApplicantDetail(
    client, normalizedCampaign, normalizedApplication,
  );
  if (!applicant || applicant.campaign_id !== normalizedCampaign
      || applicant.campaign_version !== expectedVersion) {
    throw new Error("The application brief is unavailable.");
  }

  const { campaign, canViewBudget } = access;
  if (!campaignKinds.has(campaign.kind)) {
    throw new Error("The application brief is unavailable.");
  }

  const briefClient = client as unknown as SupabaseClient<ApplicantBriefDatabase>;
  const columns = "campaign_id,version,kind,title,brief,requirements,deliverables_summary,deliverable_items,required_two_account_platforms,rights_summary,account_requirements,due_at";
  const [{ data: version, error: versionError }, financials] = await Promise.all([
    briefClient.from("campaign_versions").select<typeof columns, ApplicantBriefRow>(columns)
      .eq("campaign_id", normalizedCampaign).eq("version", expectedVersion).maybeSingle(),
    includeBudget && canViewBudget
      ? loadCampaignVersionFinancialTerms(client, normalizedCampaign, expectedVersion, campaign.kind === "meta_ads")
      : null,
  ]);
  if (versionError) throw versionError;
  if (!version || version.campaign_id !== normalizedCampaign
      || version.version !== expectedVersion || version.kind !== campaign.kind) {
    throw new Error("The application brief version is unavailable.");
  }
  const { planned_ad_budget_minor, ad_budget_currency_code, ...budget } =
    financials ?? emptyCampaignFinancialTerms;

  const [examplesResult, shopResult, ugcResult, metaResult, imagesResult] = await Promise.all([
    briefClient.from("campaign_examples").select("position,reference_url,note")
      .eq("campaign_id", normalizedCampaign).eq("version", expectedVersion).order("position"),
    campaign.kind === "tiktok_shop"
      ? briefClient.from("campaign_shop_details")
        .select("product_name,shop_product_url,product_video_url")
        .eq("campaign_id", normalizedCampaign).eq("version", expectedVersion).maybeSingle()
      : Promise.resolve({ data: null, error: null }),
    campaign.kind === "ugc"
      ? briefClient.from("campaign_ugc_details")
        .select<typeof applicantUgcColumns, NonNullable<BrandApplicantBrief["ugc"]>>(applicantUgcColumns)
        .eq("campaign_id", normalizedCampaign).eq("version", expectedVersion).maybeSingle()
      : Promise.resolve({ data: null, error: null }),
    campaign.kind === "meta_ads"
      ? briefClient.from("campaign_meta_ads_details")
        .select("creative_scope,usage_terms")
        .eq("campaign_id", normalizedCampaign).eq("version", expectedVersion).maybeSingle()
      : Promise.resolve({ data: null, error: null }),
    campaign.kind === "tiktok_shop"
      ? briefClient.from("campaign_shop_images").select("position,storage_path")
        .eq("campaign_id", normalizedCampaign).eq("version", expectedVersion).order("position")
      : Promise.resolve({ data: [], error: null }),
  ]);
  if (examplesResult.error) throw examplesResult.error;
  if (shopResult.error) throw shopResult.error;
  if (ugcResult.error) throw ugcResult.error;
  if (metaResult.error) throw metaResult.error;
  if (imagesResult.error) throw imagesResult.error;

  const examples = examplesResult.data ?? [];
  if (examples.length > 30 || examples.some((item) =>
    !Number.isInteger(item.position) || item.position < 1
    || (item.reference_url !== null && typeof item.reference_url !== "string")
    || (item.note !== null && typeof item.note !== "string"))) {
    throw new Error("Campaign brief examples were not confirmed by the server.");
  }
  const deliverableItems = validDeliverables(version.deliverable_items ?? []);
  const requiredPlatforms = version.required_two_account_platforms ?? [];
  if (!Array.isArray(requiredPlatforms) || requiredPlatforms.length > 5
      || new Set(requiredPlatforms).size !== requiredPlatforms.length
      || !requiredPlatforms.every((platform) => socialPlatforms.has(platform as SocialPlatform))) {
    throw new Error("Campaign account requirements were not confirmed by the server.");
  }
  if (budget.flat_pay_minor !== null && (!Number.isSafeInteger(budget.flat_pay_minor)
      || budget.flat_pay_minor < 0)) {
    throw new Error("Campaign payment terms were not confirmed by the server.");
  }
  if (version.due_at !== null && !Number.isFinite(Date.parse(version.due_at))) {
    throw new Error("Campaign due date was not confirmed by the server.");
  }

  let shop: BrandApplicantBrief["shop"] = null;
  if (campaign.kind === "tiktok_shop") {
    if (!shopResult.data) throw new Error("Campaign product terms are unavailable.");
    const paths = (imagesResult.data ?? []).map((image) =>
      productImageObjectName(image.storage_path, normalizedCampaign));
    const imageUrls = (await Promise.all(paths.map(async (name) => {
      if (!name) return null;
      try {
        const { data, error } = await client.storage.from("campaign-shop-media")
          .createSignedUrl(name, 300);
        return error ? null : data?.signedUrl ?? null;
      } catch { return null; }
    }))).filter((url): url is string => url !== null);
    shop = { ...shopResult.data, image_urls: imageUrls };
  }

  let ugc: BrandApplicantBrief["ugc"] = null;
  if (campaign.kind === "ugc") {
    if (!ugcResult.data || !hasValidUgcEligibility(ugcResult.data)) {
      throw new Error("Campaign UGC terms are unavailable.");
    }
    ugc = ugcResult.data;
  }

  let metaAds: BrandApplicantBrief["meta_ads"] = null;
  if (campaign.kind === "meta_ads") {
    if (!metaResult.data) throw new Error("Campaign Meta Ads terms are unavailable.");
    metaAds = { ...metaResult.data, planned_ad_budget_minor, ad_budget_currency_code };
  }

  return {
    campaign_id: normalizedCampaign,
    campaign_version: version.version,
    kind: version.kind,
    title: version.title,
    brief: version.brief,
    requirements: version.requirements,
    deliverables_summary: version.deliverables_summary,
    deliverable_items: deliverableItems,
    required_two_account_platforms: requiredPlatforms as SocialPlatform[],
    rights_summary: version.rights_summary,
    account_requirements: version.account_requirements,
    can_view_budget: financials !== null,
    ...budget,
    due_at: version.due_at,
    examples,
    shop,
    ugc,
    meta_ads: metaAds,
  };
}

export async function signApplicantAvatar(
  client: SupabaseClient<Database>, applicant: BrandApplicant,
): Promise<string | null> {
  const path = applicant.creator_avatar_path;
  const prefix = `public-profile-media/${applicant.creator_profile_id}/`;
  if (!applicant.creator_handle || !path?.startsWith(prefix)) return null;
  const name = path.slice("public-profile-media/".length);
  if (!/^[0-9a-f-]{36}\/[0-9a-f-]{36}\.(?:jpg|jpeg|png|webp)$/i.test(name)) return null;
  try {
    const { data, error } = await client.storage.from("public-profile-media")
      .createSignedUrl(name, 300);
    return error ? null : data?.signedUrl ?? null;
  } catch { return null; }
}

export async function signApplicantAvatars(
  client: SupabaseClient<Database>, applicants: BrandApplicant[],
): Promise<Record<string, string>> {
  const pathsByApplication = new Map<string, string>();
  for (const applicant of applicants) {
    const path = applicant.creator_avatar_path;
    const prefix = `public-profile-media/${applicant.creator_profile_id}/`;
    if (!applicant.creator_handle || !path?.startsWith(prefix)) continue;
    const name = path.slice("public-profile-media/".length);
    if (/^[0-9a-f-]{36}\/[0-9a-f-]{36}\.(?:jpg|jpeg|png|webp)$/i.test(name)) {
      pathsByApplication.set(applicant.application_id, name);
    }
  }
  const paths = [...new Set(pathsByApplication.values())];
  if (paths.length === 0) return {};

  try {
    const { data, error } = await client.storage.from("public-profile-media")
      .createSignedUrls(paths, 300);
    if (error || !data) return {};
    const urlsByPath = new Map(data.flatMap((item) =>
      item.path && item.signedUrl ? [[item.path, item.signedUrl] as const] : []));
    return Object.fromEntries([...pathsByApplication].flatMap(([applicationId, path]) => {
      const url = urlsByPath.get(path);
      return url ? [[applicationId, url] as const] : [];
    }));
  } catch {
    return {};
  }
}

// Migration twenty-four is hosted. The server verifies current Brand
// membership and the expected state before it records an audited private Pass.
export async function passBrandApplication(
  client: SupabaseClient<Database>, attempt: ApplicationPassAttempt,
): Promise<"passed"> {
  if (!uuid.test(attempt.applicationId) || !uuid.test(attempt.requestId)
      || !["submitted", "under_review"].includes(attempt.expectedState)) {
    throw new Error("Invalid application decision request.");
  }
  const pendingClient = client as unknown as SupabaseClient<PendingDatabase>;
  const { data, error } = await pendingClient.rpc("pass_campaign_application", {
    p_application_id: attempt.applicationId.toLowerCase(),
    p_expected_state: attempt.expectedState,
    p_request_id: attempt.requestId.toLowerCase(),
  });
  if (error) throw error;
  if (data !== "passed") throw new Error("The Pass decision was not confirmed by the server.");
  return "passed";
}

// Migration 20261020000100 is hosted. The server confirms active membership,
// workspace, exact brief version, submitted state, and an idempotent audit row.
export async function markBrandApplicationUnderReview(
  client: SupabaseClient<Database>, attempt: ApplicationReviewAttempt,
): Promise<"under_review"> {
  if (!uuid.test(attempt.applicationId) || !uuid.test(attempt.brandWorkspaceId)
      || !Number.isInteger(attempt.campaignVersion) || attempt.campaignVersion < 1
      || !uuid.test(attempt.requestId) || attempt.expectedState !== "submitted") {
    throw new Error("Invalid application review request.");
  }
  const pendingClient = client as unknown as SupabaseClient<PendingDatabase>;
  const { data, error } = await pendingClient.rpc("mark_campaign_application_under_review", {
    p_application_id: attempt.applicationId.toLowerCase(),
    p_brand_workspace_id: attempt.brandWorkspaceId.toLowerCase(),
    p_campaign_version: attempt.campaignVersion,
    p_expected_state: attempt.expectedState,
    p_request_id: attempt.requestId.toLowerCase(),
  });
  if (error) throw error;
  if (data !== "under_review") {
    throw new Error("The review update was not confirmed by the server.");
  }
  return "under_review";
}

// Migration twenty-five is hosted. Acceptance creates one shared deal and
// an unsent Brand commercial draft; this return value is the canonical deal ID.
export async function acceptBrandApplication(
  client: SupabaseClient<Database>, attempt: ApplicationAcceptAttempt,
): Promise<string> {
  if (!uuid.test(attempt.applicationId) || !uuid.test(attempt.requestId)
      || !["submitted", "under_review"].includes(attempt.expectedState)) {
    throw new Error("Invalid application decision request.");
  }
  const pendingClient = client as unknown as SupabaseClient<PendingDatabase>;
  const { data, error } = await pendingClient.rpc("accept_campaign_application", {
    p_application_id: attempt.applicationId.toLowerCase(),
    p_expected_state: attempt.expectedState,
    p_request_id: attempt.requestId.toLowerCase(),
  });
  if (error) throw error;
  if (typeof data !== "string" || !uuid.test(data)) {
    throw new Error("The Accept decision was not confirmed by the server.");
  }
  return data.toLowerCase();
}

// Accepted applications create their deal in the same server transaction.
// Reading the deal through RLS lets a Brand reopen that conversation after a
// refresh, when the original Accept response is no longer in client state.
export async function getAcceptedApplicationDealId(
  client: SupabaseClient<Database>, applicationId: string,
  campaignId: string, workspaceId: string,
): Promise<string | null> {
  if (!uuid.test(applicationId) || !uuid.test(campaignId) || !uuid.test(workspaceId)) {
    throw new Error("Invalid accepted application conversation request.");
  }
  const { data, error } = await client.from("deals")
    .select("id,application_id,campaign_id,brand_workspace_id")
    .eq("application_id", applicationId.toLowerCase())
    .maybeSingle();
  if (error) throw error;
  if (!data) return null;
  if (!uuid.test(data.id) || data.application_id !== applicationId.toLowerCase()
      || data.campaign_id !== campaignId.toLowerCase()
      || data.brand_workspace_id !== workspaceId.toLowerCase()) {
    throw new Error("Accepted application conversation was not confirmed.");
  }
  return data.id;
}

export async function loadBrandApplicationState(
  client: SupabaseClient<Database>, applicationId: string,
  campaignId: string, version: number,
): Promise<ApplicationState | null> {
  if (!uuid.test(applicationId) || !uuid.test(campaignId) ||
      !Number.isInteger(version) || version < 1) {
    throw new Error("Invalid application status request.");
  }
  const { data, error } = await client.from("campaign_applications")
    .select("campaign_id,campaign_version,state")
    .eq("id", applicationId).maybeSingle();
  if (error) throw error;
  if (!data) return null;
  if (data.campaign_id !== campaignId.toLowerCase()
      || data.campaign_version !== version || !applicationStates.has(data.state)) {
    throw new Error("Application status was not confirmed by the server.");
  }
  return data.state;
}
