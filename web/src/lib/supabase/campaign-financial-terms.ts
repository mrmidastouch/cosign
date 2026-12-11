import type { SupabaseClient } from "@supabase/supabase-js";
import type { Database } from "./database.types";

type CampaignVersion = Database["public"]["Tables"]["campaign_versions"]["Row"];
type MetaDetails = Database["public"]["Tables"]["campaign_meta_ads_details"]["Row"];

type CampaignFinancialTerms = Pick<CampaignVersion, "flat_pay_minor" | "currency_code" |
  "commission_terms" | "product_terms" | "reimbursement_terms"> &
  Pick<MetaDetails, "planned_ad_budget_minor" | "ad_budget_currency_code">;

type FinancialTermsRow = CampaignFinancialTerms & { campaign_id: string; campaign_version: number };
type ScopedCampaignDatabase = Omit<Database, "public"> & {
  public: Omit<Database["public"], "Functions"> & {
    Functions: Database["public"]["Functions"] & {
      get_campaign_version_financial_terms: {
        Args: { p_campaign_id: string; p_campaign_version: number };
        Returns: FinancialTermsRow[];
      };
    };
  };
};

export const emptyCampaignFinancialTerms: CampaignFinancialTerms = {
  flat_pay_minor: null,
  currency_code: null,
  commission_terms: null,
  product_terms: null,
  reimbursement_terms: null,
  planned_ad_budget_minor: null,
  ad_budget_currency_code: null,
};

const nullableMoney = (value: unknown) =>
  value === null || (typeof value === "number" && Number.isSafeInteger(value) && value >= 0);
const nullableText = (value: unknown) => value === null || typeof value === "string";

export async function loadCampaignVersionFinancialTerms(
  client: SupabaseClient<Database>, campaignId: string, version: number, includeMetaBudget = false,
): Promise<CampaignFinancialTerms | null> {
  const reader = client as unknown as SupabaseClient<ScopedCampaignDatabase>;
  const result = await reader.rpc("get_campaign_version_financial_terms", {
    p_campaign_id: campaignId, p_campaign_version: version,
  });
  if (!result.error) {
    if (Array.isArray(result.data) && result.data.length === 0) return null;
    const row = result.data?.[0];
    if (!Array.isArray(result.data) || result.data.length !== 1 ||
        row?.campaign_id !== campaignId.toLowerCase() || row.campaign_version !== version ||
        !nullableMoney(row.flat_pay_minor) || !nullableMoney(row.planned_ad_budget_minor) ||
        ![row.currency_code, row.commission_terms, row.product_terms, row.reimbursement_terms,
          row.ad_budget_currency_code].every(nullableText)) {
      throw new Error("Campaign financial terms were not confirmed by the server.");
    }
    const { campaign_id: _id, campaign_version: _version, ...terms } = row;
    return terms;
  }
  if (result.error.code !== "PGRST202") throw result.error;

  // Older deployments still expose these columns. A denied or empty answer
  // from the scoped reader never reaches this fallback.
  const [fee, meta] = await Promise.all([
    client.from("campaign_versions")
      .select("flat_pay_minor,currency_code,commission_terms,product_terms,reimbursement_terms")
      .eq("campaign_id", campaignId).eq("version", version).maybeSingle(),
    includeMetaBudget ? client.from("campaign_meta_ads_details")
      .select("planned_ad_budget_minor,ad_budget_currency_code")
      .eq("campaign_id", campaignId).eq("version", version).maybeSingle()
      : Promise.resolve({ data: null, error: null }),
  ]);
  if (fee.error) throw fee.error;
  if (meta.error) throw meta.error;
  return fee.data ? { ...emptyCampaignFinancialTerms, ...fee.data, ...meta.data } : null;
}
