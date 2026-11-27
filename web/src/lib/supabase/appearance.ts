import type { SupabaseClient } from "@supabase/supabase-js";
import type { Database } from "./database.types";
import { captureOwnerAccessToken } from "./owner-access.ts";
import { getRequestAuthResponse } from "./request-scope.ts";

export type Appearance = "light" | "dark" | "system";

async function currentUserId(client: SupabaseClient<Database>): Promise<string> {
  const { data, error } = await getRequestAuthResponse(client);
  if (error) throw error;
  if (!data.user) throw new Error("Authentication is required for appearance settings.");
  return data.user.id;
}

function assertUserId(userId: string): string {
  if (!/^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i.test(userId)) {
    throw new Error("Authentication is required for appearance settings.");
  }
  return userId;
}

/** Capture credentials only after checking both the verified user and stored session. */
export async function captureAppearanceAccessToken(
  client: SupabaseClient<Database>, expectedUserId: string,
): Promise<string> {
  try { return await captureOwnerAccessToken(client, expectedUserId); }
  catch { throw new Error("Appearance session owner changed."); }
}

export async function loadAppearance(
  client: SupabaseClient<Database>,
): Promise<Appearance | null> {
  const userId = await currentUserId(client);
  return loadAppearanceForOwner(client, userId);
}

export async function loadAppearanceForOwner(
  client: SupabaseClient<Database>, userId: string,
): Promise<Appearance | null> {
  assertUserId(userId);
  const { data, error } = await client
    .from("user_preferences")
    .select("appearance")
    .eq("user_id", userId)
    .maybeSingle();
  if (error) throw error;
  const appearance = data?.appearance;
  if (appearance == null) return null;
  if (!["light", "dark", "system"].includes(appearance)) {
    throw new Error("Appearance preference was not confirmed by the server.");
  }
  return appearance as Appearance;
}

export async function saveAppearance(
  client: SupabaseClient<Database>,
  appearance: Appearance,
): Promise<Appearance> {
  if (!["light", "dark", "system"].includes(appearance)) {
    throw new Error("Invalid appearance choice.");
  }
  const userId = await currentUserId(client);
  return saveAppearanceForOwner(client, appearance, userId);
}

export async function saveAppearanceForOwner(
  client: SupabaseClient<Database>, appearance: Appearance, userId: string,
): Promise<Appearance> {
  if (!["light", "dark", "system"].includes(appearance)) {
    throw new Error("Invalid appearance choice.");
  }
  assertUserId(userId);

  const updateOwnedPreference = async () => {
    const { data, error } = await client
      .from("user_preferences")
      .update({ appearance })
      .eq("user_id", userId)
      .select("appearance")
      .maybeSingle();
    if (error) throw error;
    if (data && data.appearance !== appearance) {
      throw new Error("Appearance preference was not confirmed by the server.");
    }
    return (data?.appearance as Appearance | null | undefined) ?? null;
  };

  const updated = await updateOwnedPreference();
  if (updated) return updated;

  const { data, error } = await client
    .from("user_preferences")
    .insert({ user_id: userId, appearance })
    .select("appearance")
    .single();

  if (error?.code === "23505") {
    // Another device may have created the first preference after our update
    // returned no row. Reapply this owner's selection without rewriting the
    // owner key; the table intentionally grants UPDATE only on appearance.
    const racedUpdate = await updateOwnedPreference();
    if (racedUpdate) return racedUpdate;
  }
  if (error) throw error;
  if (!data || data.appearance !== appearance) {
    throw new Error("Appearance preference was not confirmed by the server.");
  }
  return data.appearance;
}
