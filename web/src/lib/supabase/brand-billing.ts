import type { SupabaseClient } from "@supabase/supabase-js";
import { listBrandPrivateInbox } from "./brand-private-inbox.ts";
import type { Database } from "./database.types";

export type BrandBillingDeal = {
  deal_id: string;
  campaign_title: string | null;
  creator_display_name: string;
  creator_handle: string;
};

export type BrandBillingCursor = {
  source: "billing" | "inbox";
  timestamp: string;
  dealId: string;
};

type BrandBillingPage = { items: BrandBillingDeal[]; nextCursor: BrandBillingCursor | null };
type BillingDatabase = Omit<Database, "public"> & {
  public: Omit<Database["public"], "Functions"> & {
    Functions: Omit<Database["public"]["Functions"], "list_brand_billing_deals"> & {
      list_brand_billing_deals: {
        Args: { p_workspace_id: string; p_before_at: string | null; p_before_id: string | null; p_limit: number };
        Returns: (BrandBillingDeal & { accepted_at: string })[];
      };
    };
  };
};

const uuid = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;
const pageSize = 20;

export async function listBrandBillingDeals(
  client: SupabaseClient<Database>, workspaceId: string, before: BrandBillingCursor | null,
): Promise<BrandBillingPage> {
  if (!uuid.test(workspaceId) || (before !== null && (!uuid.test(before.dealId)
      || !Number.isFinite(Date.parse(before.timestamp))))) {
    throw new Error("Invalid Brand billing request.");
  }

  if (before?.source !== "inbox") {
    const billingClient = client as unknown as SupabaseClient<BillingDatabase>;
    const { data, error } = await billingClient.rpc("list_brand_billing_deals", {
      p_workspace_id: workspaceId.toLowerCase(), p_before_at: before?.timestamp ?? null,
      p_before_id: before?.dealId.toLowerCase() ?? null, p_limit: pageSize + 1,
    });
    if (!error) {
      if (!Array.isArray(data) || data.length > pageSize + 1 || data.some((row) =>
        !row || !uuid.test(row.deal_id) || !Number.isFinite(Date.parse(row.accepted_at))
        || (row.campaign_title !== null && typeof row.campaign_title !== "string")
        || typeof row.creator_display_name !== "string" || typeof row.creator_handle !== "string")) {
        throw new Error("Brand billing records were not confirmed by the server.");
      }
      const page = data.slice(0, pageSize);
      const last = page.at(-1);
      return {
        items: page.map(({ deal_id, campaign_title, creator_display_name, creator_handle }) =>
          ({ deal_id, campaign_title, creator_display_name, creator_handle })),
        nextCursor: data.length > pageSize && last
          ? { source: "billing", timestamp: last.accepted_at, dealId: last.deal_id } : null,
      };
    }
    if (before || error.code !== "PGRST202") throw error;
  }

  // Older deployments still use the inbox reader. Keep its activity cursor
  // separate from billing's acceptance cursor for the duration of the paging run.
  const legacy = await listBrandPrivateInbox(client, workspaceId, {
    before: before ? { activityAt: before.timestamp, dealId: before.dealId } : null, limit: pageSize,
  });
  return {
    items: legacy.conversations.map(({ deal_id, campaign_title, creator_display_name, creator_handle }) =>
      ({ deal_id, campaign_title, creator_display_name, creator_handle })),
    nextCursor: legacy.nextCursor
      ? { source: "inbox", timestamp: legacy.nextCursor.activityAt, dealId: legacy.nextCursor.dealId } : null,
  };
}
