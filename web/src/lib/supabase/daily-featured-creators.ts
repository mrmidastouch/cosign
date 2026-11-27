import type { SupabaseClient } from "@supabase/supabase-js";
import type { Database } from "./database.types";
import { runWithOwnerAccess } from "./owner-access.ts";

export type DailyFeaturedCreator = {
  avatarPath: string | null;
  bio: string | null;
  campaignTypes: string[];
  displayName: string;
  experience: string | null;
  handle: string;
  niches: string[];
  signature: string[];
};

export async function listDailyFeaturedCreators(
  client: SupabaseClient<Database>,
): Promise<DailyFeaturedCreator[]> {
  const { data, error } = await client.rpc("list_daily_featured_creators");
  if (error) throw error;
  if (!Array.isArray(data) || data.length > 3) {
    throw new Error("The daily Creator feature could not be confirmed.");
  }

  return data.map((row) => {
    const handle = row.creator_handle?.trim();
    const displayName = row.creator_display_name?.trim();
    if (!handle || handle.length > 80 || /[\x00-\x1f\x7f]/.test(handle)
      || !displayName || displayName.length > 120 || /[\x00-\x1f\x7f]/.test(displayName)) {
      throw new Error("The daily Creator feature returned an invalid public profile.");
    }

    return {
      avatarPath: row.creator_avatar_path,
      bio: row.creator_bio,
      campaignTypes: row.creator_campaign_types ?? [],
      displayName,
      experience: row.creator_experience,
      handle,
      niches: row.creator_niches ?? [],
      signature: row.creator_signature ?? [],
    };
  });
}

export function loadDailyFeaturedCreatorsForOwner(
  client: SupabaseClient<Database>, expectedUserId: string,
): Promise<DailyFeaturedCreator[]> {
  return runWithOwnerAccess(client, expectedUserId, listDailyFeaturedCreators);
}
