import type { SupabaseClient } from "@supabase/supabase-js";
import type { Database } from "./database.types";
import type { CampaignType } from "./campaigns";

export type CreatorDealStage =
  | "accepted_or_outreach" | "contract_pending" | "signed_pre_start"
  | "in_progress" | "creator_marked_complete" | "brand_dispute"
  | "approved" | "payment_due" | "payment_in_progress"
  | "completed" | "read_only_archive";

export type CreatorDealOrigin = "campaign_application" | "brand_outreach";
export type CreatorOutreachResponse = "pending" | "accepted" | "declined" | "expired";
export type CreatorOutreachOfferState =
  Database["public"]["Enums"]["cosign_outreach_offer_state"];
export type CreatorRespondableOfferState =
  | "sent" | "opened" | "negotiating" | "contract_ready";
export type CreatorOutreachAction = "accept" | "decline";

export type CreatorDealCard = {
  deal_id: string;
  campaign_id: string;
  campaign_version: number;
  accepted_at: string;
  deal_stage: CreatorDealStage;
  deal_origin: CreatorDealOrigin;
  campaign_type: CampaignType;
  title: string | null;
  brand_profile_id: string;
  brand_handle: string;
  brand_display_name: string;
  brand_avatar_path: string | null;
  // Optional for compatibility with a deployment before the response migration.
  outreach_offer_state?: CreatorOutreachOfferState | null;
  creator_response?: CreatorOutreachResponse | null;
  outreach_expires_at?: string | null;
};

export type CreatorOutreachResponseAttempt = {
  dealId: string;
  expectedState: CreatorRespondableOfferState;
  action: CreatorOutreachAction;
  requestId: string;
};

export type CreatorOutreachResponseResult = {
  dealId: string;
  creatorResponse: Exclude<CreatorOutreachResponse, "pending">;
};

export type CreatorDealCursor = { acceptedAt: string; dealId: string };
export type CreatorDealPage = {
  deals: CreatorDealCard[];
  nextCursor: CreatorDealCursor | null;
};

type PendingDatabase = Omit<Database, "public"> & {
  public: Omit<Database["public"], "Functions"> & {
    Functions: Omit<Database["public"]["Functions"],
      "list_creator_deal_cards" | "respond_to_campaign_outreach_offer"> & {
      list_creator_deal_cards: {
        Args: {
          p_before_at?: string | null;
          p_before_id?: string | null;
          p_limit?: number;
        };
        Returns: CreatorDealCard[];
      };
      respond_to_campaign_outreach_offer: {
        Args: {
          p_deal_id: string;
          p_expected_state: CreatorOutreachOfferState;
          p_action: CreatorOutreachAction;
          p_request_id: string;
        };
        Returns: Array<{
          deal_id: string;
          creator_response: Exclude<CreatorOutreachResponse, "pending">;
        }>;
      };
    };
  };
};

const uuid = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;
const stages = new Set<CreatorDealStage>([
  "accepted_or_outreach", "contract_pending", "signed_pre_start",
  "in_progress", "creator_marked_complete", "brand_dispute",
  "approved", "payment_due", "payment_in_progress", "completed",
  "read_only_archive",
]);
const kinds = new Set<CampaignType>(["tiktok_shop", "ugc", "meta_ads"]);
const origins = new Set<CreatorDealOrigin>(["campaign_application", "brand_outreach"]);
const outreachStates = new Set<CreatorOutreachOfferState>([
  "created", "sent", "opened", "negotiating", "contract_ready",
  "withdrawn_pre_start", "accepted_signed",
]);
const outreachResponses = new Set<CreatorOutreachResponse>([
  "pending", "accepted", "declined", "expired",
]);
const responseStates = new Set<CreatorRespondableOfferState>([
  "sent", "opened", "negotiating", "contract_ready",
]);

export function isRespondableCreatorOutreachState(
  state: CreatorOutreachOfferState | null | undefined,
): state is CreatorRespondableOfferState {
  return state !== null && state !== undefined
    && responseStates.has(state as CreatorRespondableOfferState);
}

// Migration twenty-six is hosted. The RPC scopes every row to auth.uid()
// and never returns Pending/Passed applications or Brand contract drafts.
export async function listCreatorDealPage(
  client: SupabaseClient<Database>,
  options: { before?: CreatorDealCursor | null; limit?: number } = {},
): Promise<CreatorDealPage> {
  const before = options.before ?? null;
  const limit = options.limit ?? 20;
  if (!Number.isInteger(limit) || limit < 1 || limit > 49
      || (before !== null && (!uuid.test(before.dealId)
        || !Number.isFinite(Date.parse(before.acceptedAt))))) {
    throw new Error("Invalid Creator Deals page request.");
  }
  const pendingClient = client as unknown as SupabaseClient<PendingDatabase>;
  const { data, error } = await pendingClient.rpc("list_creator_deal_cards", {
    p_before_at: before?.acceptedAt ?? null,
    p_before_id: before?.dealId.toLowerCase() ?? null,
    p_limit: limit + 1,
  });
  if (error) throw error;
  if (!Array.isArray(data) || data.length > limit + 1 || data.some((row) =>
    !uuid.test(row.deal_id) || !uuid.test(row.campaign_id)
    || !uuid.test(row.brand_profile_id)
    || !Number.isInteger(row.campaign_version) || row.campaign_version < 1
    || !Number.isFinite(Date.parse(row.accepted_at))
    || !stages.has(row.deal_stage) || !kinds.has(row.campaign_type)
    || !origins.has(row.deal_origin)
    || (row.outreach_offer_state != null && !outreachStates.has(row.outreach_offer_state))
    || (row.creator_response != null && !outreachResponses.has(row.creator_response))
    || (row.outreach_expires_at != null
      && !Number.isFinite(Date.parse(row.outreach_expires_at)))
    || typeof row.brand_display_name !== "string"
    || typeof row.brand_handle !== "string")) {
    throw new Error("Creator Deals were not confirmed by the server.");
  }
  const deals = data.slice(0, limit);
  const last = deals.at(-1);
  return {
    deals,
    nextCursor: data.length > limit && last
      ? { acceptedAt: last.accepted_at, dealId: last.deal_id }
      : null,
  };
}

// A Creator response records interest only. The RPC never signs contract terms,
// reserves campaign capacity, creates a payment, or starts fulfillment.
export async function respondToCreatorOutreachOffer(
  client: SupabaseClient<Database>,
  attempt: CreatorOutreachResponseAttempt,
): Promise<CreatorOutreachResponseResult> {
  if (!uuid.test(attempt.dealId) || !uuid.test(attempt.requestId)
      || !responseStates.has(attempt.expectedState)
      || (attempt.action !== "accept" && attempt.action !== "decline")) {
    throw new Error("Invalid Creator outreach response.");
  }
  const pendingClient = client as unknown as SupabaseClient<PendingDatabase>;
  const { data, error } = await pendingClient.rpc("respond_to_campaign_outreach_offer", {
    p_deal_id: attempt.dealId.toLowerCase(),
    p_expected_state: attempt.expectedState,
    p_action: attempt.action,
    p_request_id: attempt.requestId.toLowerCase(),
  });
  if (error) throw error;
  if (!Array.isArray(data) || data.length !== 1) {
    throw new Error("The Creator outreach response was not confirmed by the server.");
  }
  const row = data[0];
  const expectedResponse = attempt.action === "accept" ? "accepted" : "declined";
  if (typeof row.deal_id !== "string"
      || row.deal_id.toLowerCase() !== attempt.dealId.toLowerCase()
      || (row.creator_response !== expectedResponse && row.creator_response !== "expired")) {
    throw new Error("The Creator outreach response was not confirmed by the server.");
  }
  return { dealId: row.deal_id.toLowerCase(), creatorResponse: row.creator_response };
}

export async function signDealBrandAvatar(
  client: SupabaseClient<Database>, card: CreatorDealCard,
): Promise<string | null> {
  const prefix = `brand-public-media/${card.brand_profile_id}/`;
  const path = card.brand_avatar_path;
  if (!path?.startsWith(prefix)) return null;
  const name = path.slice("brand-public-media/".length);
  if (!/^[0-9a-f-]{36}\/[0-9a-f-]{36}\.(?:jpg|jpeg|png|webp)$/i.test(name)) return null;
  try {
    const { data, error } = await client.storage.from("brand-public-media")
      .createSignedUrl(name, 300);
    return error ? null : data?.signedUrl ?? null;
  } catch { return null; }
}
