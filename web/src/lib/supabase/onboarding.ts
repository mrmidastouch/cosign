import type { SupabaseClient } from "@supabase/supabase-js";
import {
  OnboardingValidationError,
  validateIdentity,
  type IdentityInput,
} from "../onboarding-validation";

export type CreatorSignupIdentity = { profileId: string };
export type BrandSignupIdentity = { workspaceId: string; profileId: string };

async function beginSignup(
  client: SupabaseClient,
  operation: "begin_creator_signup" | "begin_brand_signup",
  input: IdentityInput,
) {
  const issues = validateIdentity(input);
  if (issues.length) throw new OnboardingValidationError(issues);

  const { data, error } = await client.rpc(operation, {
    p_handle: input.handle.trim(),
    p_display_name: input.displayName.trim(),
  });

  if (error) throw error;
  if (typeof data !== "string") throw new Error("Signup did not return an ID.");
  return data;
}

export async function beginCreatorSignup(
  client: SupabaseClient,
  input: IdentityInput,
): Promise<CreatorSignupIdentity> {
  const profileId = await beginSignup(client, "begin_creator_signup", input);
  return { profileId };
}

export async function beginBrandSignup(
  client: SupabaseClient,
  input: IdentityInput,
): Promise<BrandSignupIdentity> {
  const workspaceId = await beginSignup(client, "begin_brand_signup", input);
  // The brand RPC returns a workspace ID. Drafts are keyed by its profile ID.
  const { data, error } = await client
    .from("brand_workspaces")
    .select("id,profile_id")
    .eq("id", workspaceId)
    .single();
  if (error) throw error;
  if (data?.id !== workspaceId || typeof data.profile_id !== "string") {
    throw new Error("Brand workspace identity could not be loaded.");
  }
  return { workspaceId, profileId: data.profile_id };
}
