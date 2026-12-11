import type { SupabaseClient } from "@supabase/supabase-js";
import type { Database } from "./database.types";
import type { CampaignType } from "./campaigns";

const applicationStates = ["submitted", "under_review", "accepted", "passed", "withdrawn", "closed"] as const;
const deliverableStates = ["not_started", "submitted", "in_review", "revision_requested", "approved"] as const;
const postPlatforms = ["tiktok", "instagram", "youtube"] as const;
type Counts<K extends string> = Record<K | "total", number>;

export type BrandCampaignReport = {
  campaign_id: string;
  campaign_type: CampaignType;
  title: string | null;
  as_of: string;
  applicants_available: boolean;
  applications: Counts<(typeof applicationStates)[number]> | null;
  deliverables: Counts<(typeof deliverableStates)[number]> | null;
  verified_post_links: (Counts<(typeof postPlatforms)[number]> & { published_after_deadline: number }) | null;
};

type PendingDatabase = Omit<Database, "public"> & {
  public: Omit<Database["public"], "Functions"> & {
    Functions: Omit<Database["public"]["Functions"], "get_brand_campaign_activity_report"> & {
      get_brand_campaign_activity_report: {
        Args: { p_workspace_id: string; p_campaign_id: string };
        Returns: BrandCampaignReport[];
      };
    };
  };
};

export const campaignReportId = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;
const kinds = new Set(["tiktok_shop", "ugc", "meta_ads"]);

function validCounts<K extends string>(value: Counts<K> | null, keys: readonly K[]): boolean {
  if (value === null) return true;
  if (!value || !Number.isSafeInteger(value.total) || value.total < 0) return false;
  return keys.every((key) => Number.isSafeInteger(value[key]) && value[key] >= 0)
    && keys.reduce((total, key) => total + value[key], 0) === value.total;
}

export function brandCampaignReportDenied(cause: unknown): boolean {
  return !!cause && typeof cause === "object" && "code" in cause
    && (cause.code === "42501" || cause.code === "28000");
}

export async function loadBrandCampaignReport(
  client: SupabaseClient<Database>, workspaceId: string, campaignId: string,
): Promise<BrandCampaignReport> {
  if (!campaignReportId.test(workspaceId) || !campaignReportId.test(campaignId)) {
    throw new Error("Invalid campaign report request.");
  }
  const adapter = client as unknown as SupabaseClient<PendingDatabase>;
  const { data, error } = await adapter.rpc("get_brand_campaign_activity_report", {
    p_workspace_id: workspaceId.toLowerCase(), p_campaign_id: campaignId.toLowerCase(),
  });
  if (error) throw error;
  const row = Array.isArray(data) && data.length === 1 ? data[0] : null;
  if (!row || row.campaign_id !== campaignId.toLowerCase() || !kinds.has(row.campaign_type)
      || (row.title !== null && typeof row.title !== "string")
      || typeof row.as_of !== "string" || !Number.isFinite(Date.parse(row.as_of))
      || typeof row.applicants_available !== "boolean" || (row.applicants_available && row.applications === null)
      || !validCounts(row.applications, applicationStates) || !validCounts(row.deliverables, deliverableStates)
      || !validCounts(row.verified_post_links, postPlatforms)) {
    throw new Error("Campaign activity was not confirmed by the server.");
  }
  const links = row.verified_post_links;
  if ((row.campaign_type === "ugc" && (row.deliverables === null) !== (links === null))
      || (row.campaign_type !== "ugc" && links !== null)
      || (links && (!Number.isSafeInteger(links.published_after_deadline)
        || links.published_after_deadline < 0 || links.published_after_deadline > links.total))) {
    throw new Error("Campaign post-link counts were not confirmed by the server.");
  }
  return row;
}
