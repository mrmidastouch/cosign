import type { SupabaseClient } from "@supabase/supabase-js";
import type { Database, Json } from "./database.types";
import { emptyCampaignFinancialTerms, loadCampaignVersionFinancialTerms } from "./campaign-financial-terms.ts";

export type CampaignType = "tiktok_shop" | "ugc" | "meta_ads";
export type CampaignVisibility = "public" | "invite_only";
export type CampaignApplicationIntake = "open" | "paused" | "closed";

export type CreateCampaignDraftInput = {
  workspaceId: string;
  kind: CampaignType;
  visibility: CampaignVisibility;
  requestId: string;
};

// Keep requestId stable across retries when the first response is lost. The
// server returns the original campaign ID and emits only one audit event.
export async function createCampaignDraft(
  client: SupabaseClient<Database>,
  input: CreateCampaignDraftInput,
): Promise<string> {
  const { data, error } = await client.rpc("create_campaign_draft", {
    p_workspace_id: input.workspaceId,
    p_kind: input.kind,
    p_visibility: input.visibility,
    p_request_id: input.requestId,
  });
  if (error) throw error;
  if (typeof data !== "string") {
    throw new Error("Campaign draft creation was not confirmed by the server.");
  }
  return data;
}

export type CampaignDraftExample = {
  url: string;
  note?: string | null;
};

export type CampaignDeliverableItem = {
  id: string;
  title: string;
  instructions?: string | null;
};

// This preview migration is intentionally not in the generated hosted-schema
// types until it has been applied and those types can be regenerated.
type CampaignDeliverableFunctions = {
  save_shop_campaign_draft_with_deliverables: {
    Args: Database["public"]["Functions"]["save_shop_campaign_draft"]["Args"] &
      { p_deliverable_items?: Json };
    Returns: number;
  };
  save_ugc_campaign_draft_with_deliverables: {
    Args: Database["public"]["Functions"]["save_ugc_campaign_draft"]["Args"] &
      { p_deliverable_items?: Json };
    Returns: number;
  };
  save_meta_ads_campaign_draft_with_deliverables: {
    Args: Database["public"]["Functions"]["save_meta_ads_campaign_draft"]["Args"] &
      { p_deliverable_items?: Json };
    Returns: number;
  };
};

type CampaignAccountRequirementFunctions = {
  save_shop_campaign_draft_with_account_requirements: {
    Args: CampaignDeliverableFunctions["save_shop_campaign_draft_with_deliverables"]["Args"] &
      { p_required_two_account_platforms?: string[] };
    Returns: number;
  };
  save_ugc_campaign_draft_with_account_requirements: {
    Args: CampaignDeliverableFunctions["save_ugc_campaign_draft_with_deliverables"]["Args"] &
      { p_required_two_account_platforms?: string[] };
    Returns: number;
  };
  save_meta_ads_campaign_draft_with_account_requirements: {
    Args: CampaignDeliverableFunctions["save_meta_ads_campaign_draft_with_deliverables"]["Args"] &
      { p_required_two_account_platforms?: string[] };
    Returns: number;
  };
};

type CampaignCreatorRequirementFunctions = {
  save_ugc_campaign_draft_with_creator_requirements: {
    Args: CampaignAccountRequirementFunctions[
      "save_ugc_campaign_draft_with_account_requirements"
    ]["Args"] & {
      p_creator_account_setup?: string | null;
      p_follower_minimum?: number | null;
      p_account_age_minimum?: string | null;
    };
    Returns: number;
  };
};
type CampaignDraftFunctions = CampaignAccountRequirementFunctions & CampaignCreatorRequirementFunctions;
type AssignedCampaignDraftFunction = {
  save_assigned_campaign_draft: {
    Args: { p_campaign_id: string; p_expected_version: number; p_request_id: string; p_draft: Json };
    Returns: number;
  };
};

type CampaignVersionTable = Database["public"]["Tables"]["campaign_versions"];
type CampaignUGCDetailsTable = Database["public"]["Tables"]["campaign_ugc_details"];
type CampaignDeliverablesDatabase = Omit<Database, "public"> & {
  public: Omit<Database["public"], "Tables" | "Functions"> & {
    Tables: Omit<Database["public"]["Tables"], "campaign_versions" | "campaign_ugc_details"> & {
      campaign_versions: Omit<CampaignVersionTable, "Row" | "Insert" | "Update"> & {
        Row: CampaignVersionTable["Row"] & {
          deliverable_items: Json;
          required_two_account_platforms: string[];
        };
        Insert: CampaignVersionTable["Insert"] & {
          deliverable_items?: Json;
          required_two_account_platforms?: string[];
        };
        Update: CampaignVersionTable["Update"] & {
          deliverable_items?: Json;
          required_two_account_platforms?: string[];
        };
      };
      campaign_ugc_details: Omit<CampaignUGCDetailsTable, "Row" | "Insert" | "Update"> & {
        Row: CampaignUGCDetailsTable["Row"] & {
          creator_account_setup: string | null;
          follower_minimum: number | null;
          account_age_minimum: string | null;
        };
        Insert: CampaignUGCDetailsTable["Insert"] & {
          creator_account_setup?: string | null;
          follower_minimum?: number | null;
          account_age_minimum?: string | null;
        };
        Update: CampaignUGCDetailsTable["Update"] & {
          creator_account_setup?: string | null;
          follower_minimum?: number | null;
          account_age_minimum?: string | null;
        };
      };
    };
    Functions: Omit<Database["public"]["Functions"],
      keyof CampaignDeliverableFunctions | keyof CampaignAccountRequirementFunctions |
      keyof CampaignCreatorRequirementFunctions | keyof AssignedCampaignDraftFunction> &
      CampaignDeliverableFunctions & CampaignDraftFunctions & AssignedCampaignDraftFunction;
  };
};

export type CampaignDraftContent = {
  title?: string | null;
  brief?: string | null;
  requirements?: string | null;
  deliverablesSummary?: string | null;
  rightsSummary?: string | null;
  accountRequirements?: string | null;
  flatPayMinor?: number | null;
  currencyCode?: string | null;
  commissionTerms?: string | null;
  productTerms?: string | null;
  reimbursementTerms?: string | null;
  dueAt?: string | null;
  examples?: CampaignDraftExample[];
  deliverableItems?: CampaignDeliverableItem[];
  requiredTwoAccountPlatforms?: string[];
};

type CampaignDraftSaveBase = {
  campaignId: string;
  expectedVersion: number;
  requestId: string;
  content: CampaignDraftContent;
};

function optionalRpcArg<T>(value: T | null | undefined): T | undefined {
  return value ?? undefined;
}

export type SaveCampaignDraftInput = CampaignDraftSaveBase & (
  | {
      kind: "tiktok_shop";
      productName?: string | null;
      shopProductUrl?: string | null;
      productVideoUrl?: string | null;
      productImagePaths?: string[];
    }
  | {
      kind: "ugc";
      postingModel?: string | null;
      requiredPlatform?: string | null;
      usageTerms?: string | null;
      revisionRounds?: number | null;
      creatorAccountSetup: string | null;
      followerMinimum?: number | null;
      accountAgeMinimum?: string | null;
    }
  | {
      kind: "meta_ads";
      creativeScope?: string | null;
      plannedAdBudgetMinor?: number | null;
      adBudgetCurrencyCode?: string | null;
      usageTerms?: string | null;
    }
);

// Each call sends a complete draft snapshot. The caller keeps requestId and
// the same input for unknown-result retries; a changed edit gets a new key.
export async function saveCampaignDraft(
  client: SupabaseClient<Database>,
  input: SaveCampaignDraftInput,
  mode?: "assigned",
): Promise<number> {
  const deliverableClient = client as unknown as SupabaseClient<CampaignDeliverablesDatabase>;
  function writeDraft<Name extends keyof CampaignDraftFunctions>(
    name: Name, args: CampaignDraftFunctions[Name]["Args"],
  ) {
    if (mode !== "assigned") return deliverableClient.rpc(name, args);
    return deliverableClient.rpc("save_assigned_campaign_draft", {
      p_campaign_id: input.campaignId, p_expected_version: input.expectedVersion,
      p_request_id: input.requestId,
      p_draft: {
        ...args,
        p_campaign_id: undefined, p_expected_version: undefined, p_request_id: undefined,
        p_flat_pay_minor: undefined, p_currency_code: undefined, p_commission_terms: undefined,
        p_product_terms: undefined, p_reimbursement_terms: undefined,
        p_planned_ad_budget_minor: undefined, p_ad_budget_currency_code: undefined,
        p_product_image_paths: undefined,
      },
    });
  }
  const common = {
    p_campaign_id: input.campaignId,
    p_expected_version: input.expectedVersion,
    p_request_id: input.requestId,
    p_title: optionalRpcArg(input.content.title),
    p_brief: optionalRpcArg(input.content.brief),
    p_requirements: optionalRpcArg(input.content.requirements),
    p_deliverables_summary: optionalRpcArg(input.content.deliverablesSummary),
    p_rights_summary: optionalRpcArg(input.content.rightsSummary),
    p_account_requirements: optionalRpcArg(input.content.accountRequirements),
    p_flat_pay_minor: optionalRpcArg(input.content.flatPayMinor),
    p_currency_code: optionalRpcArg(input.content.currencyCode),
    p_commission_terms: optionalRpcArg(input.content.commissionTerms),
    p_product_terms: optionalRpcArg(input.content.productTerms),
    p_reimbursement_terms: optionalRpcArg(input.content.reimbursementTerms),
    p_due_at: optionalRpcArg(input.content.dueAt),
    p_example_urls: input.content.examples?.map((example) => example.url) ?? [],
    p_example_notes: input.content.examples?.map((example) => example.note ?? "") ?? [],
  };

  let result;
  switch (input.kind) {
    case "tiktok_shop":
      result = await writeDraft("save_shop_campaign_draft_with_account_requirements", {
        ...common,
        p_product_name: optionalRpcArg(input.productName),
        p_shop_product_url: optionalRpcArg(input.shopProductUrl),
        p_product_video_url: optionalRpcArg(input.productVideoUrl),
        p_product_image_paths: input.productImagePaths ?? [],
        p_deliverable_items: input.content.deliverableItems ?? [],
        p_required_two_account_platforms: input.content.requiredTwoAccountPlatforms ?? [],
      });
      break;
    case "ugc":
      result = await writeDraft("save_ugc_campaign_draft_with_creator_requirements", {
        ...common,
        p_posting_model: optionalRpcArg(input.postingModel),
        p_required_platform: optionalRpcArg(input.requiredPlatform),
        p_usage_terms: optionalRpcArg(input.usageTerms),
        p_revision_rounds: optionalRpcArg(input.revisionRounds),
        p_creator_account_setup: optionalRpcArg(input.creatorAccountSetup),
        p_follower_minimum: optionalRpcArg(input.followerMinimum),
        p_account_age_minimum: optionalRpcArg(input.accountAgeMinimum),
        p_deliverable_items: input.content.deliverableItems ?? [],
        p_required_two_account_platforms: input.content.requiredTwoAccountPlatforms ?? [],
      });
      break;
    case "meta_ads":
      result = await writeDraft("save_meta_ads_campaign_draft_with_account_requirements", {
        ...common,
        p_creative_scope: optionalRpcArg(input.creativeScope),
        p_planned_ad_budget_minor: optionalRpcArg(input.plannedAdBudgetMinor),
        p_ad_budget_currency_code: optionalRpcArg(input.adBudgetCurrencyCode),
        p_usage_terms: optionalRpcArg(input.usageTerms),
        p_deliverable_items: input.content.deliverableItems ?? [],
        p_required_two_account_platforms: input.content.requiredTwoAccountPlatforms ?? [],
      });
      break;
  }
  if (result.error) throw result.error;
  if (!Number.isInteger(result.data) || result.data < 2) {
    throw new Error("Campaign draft save was not confirmed by the server.");
  }
  return result.data;
}

export type CampaignRecord = {
  id: string;
  brand_workspace_id: string;
  kind: CampaignType;
  visibility: CampaignVisibility;
  state: string;
  application_intake: CampaignApplicationIntake;
  applications_close_at: string | null;
  latest_version: number;
  published_version: number | null;
};

export type CampaignVersionRecord = {
  campaign_id: string;
  version: number;
  kind: CampaignType;
  title: string | null;
  brief: string | null;
  requirements: string | null;
  deliverables_summary: string | null;
  deliverable_items: CampaignDeliverableItem[];
  required_two_account_platforms?: import("./applications").SocialPlatform[];
  rights_summary: string | null;
  account_requirements: string | null;
  flat_pay_minor: number | null;
  currency_code: string | null;
  commission_terms: string | null;
  product_terms: string | null;
  reimbursement_terms: string | null;
  due_at: string | null;
};

export type CampaignExampleRecord = {
  position: number;
  reference_url: string | null;
  note: string | null;
};

export type CampaignProductImageRecord = {
  position: number;
  storage_path: string;
};

export type CampaignSnapshot = {
  campaign: CampaignRecord;
  version: CampaignVersionRecord;
  examples: CampaignExampleRecord[];
} & (
  | {
      kind: "tiktok_shop";
      details: {
        product_name: string | null;
        shop_product_url: string | null;
        product_video_url: string | null;
      } | null;
      productImages: CampaignProductImageRecord[];
    }
  | {
      kind: "ugc";
      details: {
        posting_model: string | null;
        required_platform: string | null;
        usage_terms: string | null;
        revision_rounds: number | null;
        creator_account_setup: string | null;
        follower_minimum: number | null;
        account_age_minimum: string | null;
      } | null;
    }
  | {
      kind: "meta_ads";
      details: {
        creative_scope: string | null;
        planned_ad_budget_minor: number | null;
        ad_budget_currency_code: string | null;
        usage_terms: string | null;
      } | null;
    }
);

// RLS includes private drafts for active brand members and only published
// public listings for unrelated callers.
export async function listWorkspaceCampaigns(
  client: SupabaseClient<Database>,
  workspaceId: string,
): Promise<CampaignRecord[]> {
  const { data, error } = await client
    .from("campaigns")
    .select("id,brand_workspace_id,kind,visibility,state,application_intake,applications_close_at,latest_version,published_version")
    .eq("brand_workspace_id", workspaceId)
    .order("updated_at", { ascending: false });
  if (error) throw error;
  return (data ?? []) as CampaignRecord[];
}

// "latest" resumes a brand draft; "published" loads the immutable listing
// that a public Board reader is allowed to see. The selected version is held
// fixed across the detail queries, even if another device saves afterward.
export async function loadCampaignSnapshot(
  client: SupabaseClient<Database>,
  campaignId: string,
  selection: "latest" | "published" | "published_or_latest" | number,
): Promise<CampaignSnapshot | null> {
  if (typeof selection === "number" && (!Number.isInteger(selection) || selection < 1)) return null;
  const campaignResult = await client
    .from("campaigns")
    .select("id,brand_workspace_id,kind,visibility,state,application_intake,applications_close_at,latest_version,published_version")
    .eq("id", campaignId)
    .maybeSingle();
  if (campaignResult.error) throw campaignResult.error;
  const campaign = campaignResult.data as CampaignRecord | null;
  if (!campaign) return null;

  const versionNumber = typeof selection === "number" ? selection
    : selection === "published" ? campaign.published_version
    : selection === "latest" ? campaign.latest_version
    : campaign.published_version ?? campaign.latest_version;
  if (versionNumber === null) return null;
  const versionClient = client as unknown as SupabaseClient<CampaignDeliverablesDatabase>;
  const [versionResult, financials, examplesResult] = await Promise.all([
    versionClient.from("campaign_versions")
      .select("campaign_id,version,kind,title,brief,requirements,deliverables_summary,deliverable_items,required_two_account_platforms,rights_summary,account_requirements,due_at")
      .eq("campaign_id", campaignId).eq("version", versionNumber).maybeSingle(),
    loadCampaignVersionFinancialTerms(client, campaignId, versionNumber, campaign.kind === "meta_ads"),
    client.from("campaign_examples").select("position,reference_url,note")
      .eq("campaign_id", campaignId).eq("version", versionNumber).order("position"),
  ]);
  if (versionResult.error) throw versionResult.error;
  if (!versionResult.data) return null;
  const { planned_ad_budget_minor, ad_budget_currency_code, ...commonTerms } =
    financials ?? emptyCampaignFinancialTerms;
  const version = { ...versionResult.data, ...commonTerms } as unknown as CampaignVersionRecord;
  if (examplesResult.error) throw examplesResult.error;
  const examples = (examplesResult.data ?? []) as CampaignExampleRecord[];
  const snapshot = { campaign, version, examples };

  switch (campaign.kind) {
    case "tiktok_shop": {
      const detailResult = await client
        .from("campaign_shop_details")
        .select("product_name,shop_product_url,product_video_url")
        .eq("campaign_id", campaignId)
        .eq("version", versionNumber)
        .maybeSingle();
      if (detailResult.error) throw detailResult.error;
      const imageResult = await client
        .from("campaign_shop_images")
        .select("position,storage_path")
        .eq("campaign_id", campaignId)
        .eq("version", versionNumber)
        .order("position");
      if (imageResult.error) throw imageResult.error;
      return {
        ...snapshot, kind: "tiktok_shop",
        details: detailResult.data,
        productImages: imageResult.data ?? [],
      };
    }
    case "ugc": {
      const detailResult = await versionClient
        .from("campaign_ugc_details")
        .select("posting_model,required_platform,usage_terms,revision_rounds,creator_account_setup,follower_minimum,account_age_minimum")
        .eq("campaign_id", campaignId)
        .eq("version", versionNumber)
        .maybeSingle();
      if (detailResult.error) throw detailResult.error;
      return { ...snapshot, kind: "ugc", details: detailResult.data };
    }
    case "meta_ads": {
      const detailResult = await client
        .from("campaign_meta_ads_details")
        .select("creative_scope,usage_terms")
        .eq("campaign_id", campaignId)
        .eq("version", versionNumber)
        .maybeSingle();
      if (detailResult.error) throw detailResult.error;
      return { ...snapshot, kind: "meta_ads", details: detailResult.data && {
        ...detailResult.data, planned_ad_budget_minor, ad_budget_currency_code,
      } };
    }
  }
}

export type SetCampaignIntakeInput = {
  campaignId: string;
  expectedPublishedVersion: number;
  requestId: string;
} & (
  | { expectedIntake: "open"; nextIntake: "paused" }
  | { expectedIntake: "paused"; nextIntake: "open" }
);

// Intake affects new applications only. Campaign state, published brief, and
// active deals stay separate. Keep the request key stable for exact retries.
export async function setCampaignApplicationIntake(
  client: SupabaseClient<Database>,
  input: SetCampaignIntakeInput,
): Promise<"open" | "paused"> {
  const { data, error } = await client.rpc("set_campaign_application_intake", {
    p_campaign_id: input.campaignId,
    p_expected_published_version: input.expectedPublishedVersion,
    p_expected_intake: input.expectedIntake,
    p_next_intake: input.nextIntake,
    p_request_id: input.requestId,
  });
  if (error) throw error;
  if (data !== input.nextIntake) {
    throw new Error("Campaign application intake change was not confirmed by the server.");
  }
  return data;
}

export async function loadOwnCampaignIntake(
  client: SupabaseClient<Database>, campaignId: string, workspaceId?: string,
): Promise<{ state: string; publishedVersion: number | null;
  intake: "open" | "paused" | "closed" } | null> {
  const campaign = client.from("campaigns")
    .select("state,published_version,application_intake")
    .eq("id", campaignId);
  if (workspaceId) campaign.eq("brand_workspace_id", workspaceId);
  const { data, error } = await campaign.maybeSingle();
  if (error) throw error;
  if (!data) return null;
  if (!["open", "paused", "closed"].includes(data.application_intake)) {
    throw new Error("Campaign intake was not confirmed by the server.");
  }
  return {
    state: data.state, publishedVersion: data.published_version,
    intake: data.application_intake,
  };
}

export async function closeCampaignListing(client: SupabaseClient<Database>, input: {
  campaignId: string;
  publishedVersion: number;
  expectedState: "published" | "paused";
  requestId: string;
}): Promise<void> {
  const { data, error } = await client.rpc("close_campaign_listing", {
    p_campaign_id: input.campaignId,
    p_expected_published_version: input.publishedVersion,
    p_expected_state: input.expectedState,
    p_request_id: input.requestId,
  });
  if (error) throw error;
  if (data !== "filled_or_closed") throw new Error("Listing closure was not confirmed by the server.");
}
