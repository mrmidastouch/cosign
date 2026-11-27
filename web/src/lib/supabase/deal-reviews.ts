import type { SupabaseClient } from "@supabase/supabase-js";
import type { Database } from "./database.types";
import { validDealId } from "./deal-messages.ts";

export type DealReviewState = Database["public"]["Functions"]["get_my_deal_review_state"]["Returns"][number];
export type DealReviewAttempt = { rating: number; requestId: string };

export function validDealRating(value: unknown): value is number {
  return typeof value === "number" && Number.isInteger(value) && value >= 1 && value <= 5;
}

export async function getDealReviewState(client: SupabaseClient<Database>, dealId: string) {
  if (!validDealId(dealId)) throw new Error("Invalid deal.");
  const { data, error } = await client.rpc("get_my_deal_review_state", { p_deal_id: dealId });
  if (error?.code === "PGRST202") return null;
  if (error) throw error;
  const row = data?.[0];
  if (data?.length !== 1 || !row || typeof row.review_available !== "boolean"
      || typeof row.review_published !== "boolean" || typeof row.review_submitted !== "boolean"
      || (row.my_rating !== null && !validDealRating(row.my_rating))
      || row.review_submitted !== (row.my_rating !== null)
      || (row.counterpart_rating !== null
        && (!validDealRating(row.counterpart_rating) || !row.review_published))
      || (row.review_available && (row.review_submitted || row.review_published))
      || (row.review_window_closes_at !== null && (typeof row.review_window_closes_at !== "string"
        || !Number.isFinite(Date.parse(row.review_window_closes_at))))
      || (row.review_window_closes_at === null
        && (row.review_available || row.review_published || row.review_submitted))) {
    throw new Error("The deal rating could not be verified.");
  }
  return row;
}

export async function submitDealReview(client: SupabaseClient<Database>, dealId: string, attempt: DealReviewAttempt) {
  if (!validDealId(dealId) || !validDealId(attempt.requestId) || !validDealRating(attempt.rating)) {
    throw new Error("Invalid rating.");
  }
  const { error } = await client.rpc("submit_my_deal_review", {
    p_deal_id: dealId, p_rating: attempt.rating, p_request_id: attempt.requestId,
  });
  if (error) throw error;
}

export async function getPublishedCreatorRating(client: SupabaseClient<Database>, profileId: string) {
  if (!validDealId(profileId)) return null;
  const { data, error } = await client.rpc("get_published_creator_review_summary", {
    p_creator_profile_id: profileId,
  });
  if (error) return null;
  const row = data?.[0];
  if (data?.length !== 1 || !row || !Number.isSafeInteger(row.rating_count) || row.rating_count < 1
      || typeof row.average_rating !== "number" || !Number.isFinite(row.average_rating)
      || row.average_rating < 1 || row.average_rating > 5) return null;
  return { count: row.rating_count, average: row.average_rating };
}
