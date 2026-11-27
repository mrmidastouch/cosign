import type { SupabaseClient } from "@supabase/supabase-js";
import type { Database } from "./database.types";
import { resolveAccountRole, type CosignAccountRole } from "./account-role";
import {
  OnboardingValidationError,
  validateIdentity,
  type IdentityInput,
} from "../onboarding-validation";
import { getRequestAuthResponse, memoizeRequestValue } from "./request-scope";

export type CreatorSignupIdentity = { profileId: string };
export type BrandSignupIdentity = { workspaceId: string; profileId: string };

export class SignupIdentityMismatchError extends Error {
  constructor() {
    super("This account already has different identity details. Reload to resume setup.");
    this.name = "SignupIdentityMismatchError";
  }
}
export class SignupRoleConflictError extends Error {
  constructor() {
    super("This account already has a different Cosign role. Sign in to continue with that account.");
    this.name = "SignupRoleConflictError";
  }
}
export type AccountSignupIdentities = {
  creator: { profileId: string; onboardingState: "in_progress" | "complete" } | null;
  brands: BrandSignupIdentity[];
  role: CosignAccountRole;
};

const accountIdentityResponses = new WeakMap<object, Promise<AccountSignupIdentities>>();

function creatorOnboardingState(value: string): "in_progress" | "complete" {
  if (value === "in_progress" || value === "complete") return value;
  throw new Error("Creator onboarding state is not recognized.");
}

export async function loadAccountSignupIdentities(
  client: SupabaseClient<Database>,
): Promise<AccountSignupIdentities> {
  return memoizeRequestValue(client, accountIdentityResponses, () =>
    loadAccountSignupIdentitiesUncached(client),
  );
}

async function loadAccountSignupIdentitiesUncached(
  client: SupabaseClient<Database>,
): Promise<AccountSignupIdentities> {
  const { data: auth, error: authError } = await getRequestAuthResponse(client);
  if (authError) throw authError;
  if (!auth.user) throw new Error("Authentication is required to resume onboarding.");

  const [creatorResult, brandsResult, membershipsResult] = await Promise.all([
    client.from("creator_accounts")
      .select("profile_id,onboarding_state")
      .eq("user_id", auth.user.id)
      .maybeSingle(),
    client.from("brand_workspaces")
      // RLS returns only workspaces this user can currently access through
      // active Brand membership, including workspaces created by teammates.
      .select("id,profile_id"),
    // Membership history preserves the account's Brand assignment if an
    // individual workspace access is later revoked.
    client.from("brand_memberships")
      .select("workspace_id")
      .eq("user_id", auth.user.id)
      .limit(1),
  ]);
  if (creatorResult.error) throw creatorResult.error;
  if (brandsResult.error) throw brandsResult.error;
  if (membershipsResult.error) throw membershipsResult.error;

  // This public build flag only controls whether clients query the Staff role
  // signal. Authorization remains in the database; the private Staff table is
  // never exposed to clients. Keep it off until the migration is deployed.
  let hasStaffAccount = false;
  if (process.env.NEXT_PUBLIC_COSIGN_ENABLE_STAFF_WORKSPACE_SWITCH === "true") {
    const { data, error } = await client.rpc("has_current_staff_account");
    if (error) throw error;
    hasStaffAccount = data === true;
  }

  const brands = brandsResult.data ?? [];
  const creator = creatorResult.data;
  const hasBrandAccount = brands.length > 0 || (membershipsResult.data?.length ?? 0) > 0;

  return {
    creator: creator
      ? {
          profileId: creator.profile_id,
          onboardingState: creatorOnboardingState(creator.onboarding_state),
        }
      : null,
    brands: brands.map((brand) => ({
      workspaceId: brand.id,
      profileId: brand.profile_id,
    })),
    role: resolveAccountRole(creator !== null, hasBrandAccount, hasStaffAccount),
  };
}

async function beginSignup(
  client: SupabaseClient<Database>,
  operation: "begin_creator_signup" | "begin_brand_signup",
  input: IdentityInput,
) {
  const issues = validateIdentity(input);
  if (issues.length) throw new OnboardingValidationError(issues);

  const { data, error } = await client.rpc(operation, {
    p_handle: input.handle.trim(),
    p_display_name: input.displayName.trim(),
  });

  if (error?.code === "P0001" && error.message === "account_role_conflict") {
    throw new SignupRoleConflictError();
  }
  if (error) throw error;
  if (typeof data !== "string") throw new Error("Signup did not return an ID.");
  return data;
}

async function verifySignupProfile(
  client: SupabaseClient<Database>,
  profileId: string,
  kind: "creator" | "brand",
  input: IdentityInput,
) {
  const { data, error } = await client
    .from("profiles")
    .select("id,kind,handle,display_name")
    .eq("id", profileId)
    .single();
  if (error) throw error;
  if (
    !data || data.id !== profileId || data.kind !== kind ||
    data.handle !== input.handle.trim() ||
    data.display_name !== input.displayName.trim()
  ) {
    throw new SignupIdentityMismatchError();
  }
}

export async function beginCreatorSignup(
  client: SupabaseClient<Database>,
  input: IdentityInput,
): Promise<CreatorSignupIdentity> {
  const profileId = await beginSignup(client, "begin_creator_signup", input);
  await verifySignupProfile(client, profileId, "creator", input);
  return { profileId };
}

export async function beginBrandSignup(
  client: SupabaseClient<Database>,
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
  await verifySignupProfile(client, data.profile_id, "brand", input);
  return { workspaceId, profileId: data.profile_id };
}
