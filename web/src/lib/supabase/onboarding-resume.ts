import type { SupabaseClient } from "@supabase/supabase-js";
import type { Database } from "./database.types";
import {
  loadOwnedSignupIdentities,
  type BrandSignupIdentity,
} from "./onboarding";
import {
  loadBrandDraft,
  loadCreatorDraft,
  type BrandDraft,
  type CreatorDraft,
} from "./onboarding-drafts";

export type CreatorOnboardingResume =
  | { kind: "identity_required"; role: "creator" }
  | { kind: "creator_draft"; profileId: string; screen: CreatorDraft["current_screen"]; draft: CreatorDraft | null }
  | { kind: "creator_ready"; profileId: string };

export type BrandOnboardingResume =
  | { kind: "identity_required"; role: "brand" }
  | { kind: "choose_brand_workspace"; workspaces: BrandSignupIdentity[] }
  | { kind: "brand_draft"; workspaceId: string; profileId: string; brandName: string; screen: BrandDraft["current_screen"]; draft: BrandDraft | null }
  | { kind: "brand_ready"; workspaceId: string; profileId: string; brandName: string };

async function loadProfileState(
  client: SupabaseClient<Database>,
  profileId: string,
): Promise<{ published: boolean; displayName: string }> {
  const { data, error } = await client
    .from("profiles")
    .select("id,published_at,display_name")
    .eq("id", profileId)
    .single();
  if (error) throw error;
  if (!data || data.id !== profileId) {
    throw new Error("Onboarding profile is unavailable.");
  }
  return { published: data.published_at !== null, displayName: data.display_name };
}

export async function loadCreatorOnboardingResume(
  client: SupabaseClient<Database>,
): Promise<CreatorOnboardingResume> {
  const identities = await loadOwnedSignupIdentities(client);
  const creator = identities.creator;
  if (!creator) return { kind: "identity_required", role: "creator" };

  const { published } = await loadProfileState(client, creator.profileId);
  if (creator.onboardingState === "complete") {
    if (!published) throw new Error("Creator setup state needs reconciliation.");
    return { kind: "creator_ready", profileId: creator.profileId };
  }
  if (published) throw new Error("Creator setup state needs reconciliation.");

  const draft = await loadCreatorDraft(client, creator.profileId);
  return {
    kind: "creator_draft",
    profileId: creator.profileId,
    screen: draft?.current_screen ?? "CON-ONB-001",
    draft,
  };
}

export async function loadBrandOnboardingResume(
  client: SupabaseClient<Database>,
  selectedWorkspaceId?: string,
): Promise<BrandOnboardingResume> {
  const identities = await loadOwnedSignupIdentities(client);
  if (identities.brands.length === 0) {
    return { kind: "identity_required", role: "brand" };
  }
  if (!selectedWorkspaceId && identities.brands.length > 1) {
    return { kind: "choose_brand_workspace", workspaces: identities.brands };
  }

  const workspace = selectedWorkspaceId
    ? identities.brands.find(({ workspaceId }) => workspaceId === selectedWorkspaceId)
    : identities.brands[0];
  if (!workspace) throw new Error("Brand workspace is unavailable.");

  const profile = await loadProfileState(client, workspace.profileId);
  if (profile.published) {
    return {
      kind: "brand_ready",
      workspaceId: workspace.workspaceId,
      profileId: workspace.profileId,
      brandName: profile.displayName,
    };
  }

  const draft = await loadBrandDraft(client, workspace.profileId);
  return {
    kind: "brand_draft",
    workspaceId: workspace.workspaceId,
    profileId: workspace.profileId,
    brandName: profile.displayName,
    screen: draft?.current_screen ?? "BR-ONB-001",
    draft,
  };
}
