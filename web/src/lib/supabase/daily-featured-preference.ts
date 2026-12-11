import type { SupabaseClient } from "@supabase/supabase-js";
import type { Database } from "./database.types";
import { runWithOwnerAccess } from "./owner-access.ts";

export async function getMyDailyFeaturedPreference(
  client: SupabaseClient<Database>,
): Promise<boolean> {
  const { data, error } = await client.rpc("get_my_daily_featured_preference");
  if (error) throw error;
  if (typeof data !== "boolean") {
    throw new Error("Daily featured preference was not confirmed by the server.");
  }
  return data;
}

export async function setMyDailyFeaturedPreference(
  client: SupabaseClient<Database>, optedIn: boolean,
): Promise<boolean> {
  const { data, error } = await client.rpc("set_my_daily_featured_preference", {
    p_opted_in: optedIn,
  });
  if (error) throw error;
  if (typeof data !== "boolean" || data !== optedIn) {
    throw new Error("Daily featured preference was not confirmed by the server.");
  }
  return data;
}

export function loadDailyFeaturedPreferenceForOwner(
  client: SupabaseClient<Database>, expectedUserId: string,
): Promise<boolean> {
  return runWithOwnerAccess(client, expectedUserId, getMyDailyFeaturedPreference);
}

export function saveDailyFeaturedPreferenceForOwner(
  client: SupabaseClient<Database>, expectedUserId: string, optedIn: boolean,
): Promise<boolean> {
  return runWithOwnerAccess(client, expectedUserId, (ownerClient) =>
    setMyDailyFeaturedPreference(ownerClient, optedIn));
}
