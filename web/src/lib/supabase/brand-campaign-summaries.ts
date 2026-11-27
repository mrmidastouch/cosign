import type { SupabaseClient } from "@supabase/supabase-js";
import type { Database } from "./database.types";
import type {
  CampaignApplicationIntake, CampaignType, CampaignVisibility,
} from "./campaigns";

export type BrandCampaignState =
  | "draft" | "pending_checks" | "published" | "paused"
  | "filled_or_closed" | "archived" | "removed";

export type BrandCampaignSummary = {
  campaign_id: string;
  campaign_type: CampaignType;
  visibility: CampaignVisibility;
  campaign_state: BrandCampaignState;
  application_intake: CampaignApplicationIntake;
  applications_close_at: string | null;
  latest_version: number;
  published_version: number | null;
  updated_at: string;
  title: string | null;
  latest_draft_title: string | null;
  deliverables_summary: string | null;
  flat_pay_minor: number | null;
  currency_code: string | null;
  commission_terms: string | null;
  product_terms: string | null;
  reimbursement_terms: string | null;
  applicant_count: number;
  pending_review_count: number;
  all_pending_review_count?: number;
  // Optional for compatibility while older Staging schemas are rolled forward.
  edit_campaigns_visible?: boolean;
  edit_ugc_creator_requirements_visible?: boolean;
  review_applications_visible?: boolean;
  budget_visible?: boolean;
  view_campaigns_visible?: boolean;
};

export type BrandCampaignCursor = { updatedAt: string; campaignId: string };
export type BrandCampaignPage = {
  campaigns: BrandCampaignSummary[];
  nextCursor: BrandCampaignCursor | null;
};

type PendingDatabase = Omit<Database, "public"> & {
  public: Omit<Database["public"], "Functions"> & {
    Functions: Omit<Database["public"]["Functions"], "list_brand_campaign_summaries"> & {
      list_brand_campaign_summaries: {
        Args: {
          p_workspace_id: string;
          p_before_at?: string | null;
          p_before_id?: string | null;
          p_limit?: number;
        };
        Returns: BrandCampaignSummary[];
      };
    };
  };
};

const uuidPattern = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;

// This RPC enforces active Brand membership and per-campaign permissions on
// the server before returning draft, applicant, or budget summary data.
export async function listBrandCampaignSummaries(
  client: SupabaseClient<Database>,
  workspaceId: string,
  before: BrandCampaignCursor | null = null,
  limit = 20,
): Promise<BrandCampaignPage> {
  if (!uuidPattern.test(workspaceId) || !Number.isInteger(limit)
      || limit < 1 || limit > 50 ||
      (before !== null && (!uuidPattern.test(before.campaignId)
        || !Number.isFinite(Date.parse(before.updatedAt))))) {
    throw new Error("Invalid Brand campaign page request.");
  }
  const pendingClient = client as unknown as SupabaseClient<PendingDatabase>;
  const { data, error } = await pendingClient.rpc("list_brand_campaign_summaries", {
    p_workspace_id: workspaceId.toLowerCase(),
    p_before_at: before?.updatedAt ?? null,
    p_before_id: before?.campaignId.toLowerCase() ?? null,
    p_limit: limit,
  });
  if (error) throw error;
  if (!Array.isArray(data) || data.some((row) =>
    !uuidPattern.test(row.campaign_id)
    || !Number.isInteger(row.latest_version) || row.latest_version < 1
    || !Number.isSafeInteger(row.applicant_count) || row.applicant_count < 0
    || !Number.isSafeInteger(row.pending_review_count) || row.pending_review_count < 0
    || row.pending_review_count > row.applicant_count
    || (row.all_pending_review_count !== undefined && (!Number.isSafeInteger(row.all_pending_review_count)
      || row.all_pending_review_count < row.pending_review_count))
    || !Number.isFinite(Date.parse(row.updated_at)))) {
    throw new Error("Brand campaign summaries were not confirmed by the server.");
  }
  const last = data.at(-1);
  return {
    campaigns: data,
    nextCursor: data.length === limit && last
      ? { updatedAt: last.updated_at, campaignId: last.campaign_id }
      : null,
  };
}

export async function findAssignedBrandCampaignSummary(
  client: SupabaseClient<Database>, workspaceId: string, campaignId: string,
): Promise<BrandCampaignSummary | null> {
  if (!uuidPattern.test(campaignId)) return null;
  const target = campaignId.toLowerCase();
  let cursor: BrandCampaignCursor | null = null;
  // A non-owner can have at most 100 campaign assignments. An older or partial
  // response cannot establish campaign-specific permission.
  for (let pageIndex = 0; pageIndex < 2; pageIndex++) {
    const page = await listBrandCampaignSummaries(client, workspaceId, cursor, 50);
    const match = page.campaigns.find((row) => row.campaign_id.toLowerCase() === target);
    if (match) return match.view_campaigns_visible === true ? match : null;
    if (!page.nextCursor) return null;
    cursor = page.nextCursor;
  }
  return null;
}
