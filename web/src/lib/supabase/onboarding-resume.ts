import type { SupabaseClient } from "@supabase/supabase-js";
import type { Database } from "./database.types";
import {
  loadAccountSignupIdentities,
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
  | { kind: "creator_draft"; profileId: string; displayName: string; handle: string; screen: CreatorDraft["current_screen"]; draft: CreatorDraft | null }
  | { kind: "creator_ready"; profileId: string; displayName: string; handle: string };

export type BrandOnboardingResume =
  | { kind: "identity_required"; role: "brand" }
  | { kind: "choose_brand_workspace"; workspaces: BrandWorkspaceOption[] }
  | { kind: "brand_draft"; workspaceId: string; profileId: string; brandName: string; handle: string; screen: BrandDraft["current_screen"]; draft: BrandDraft | null }
  | { kind: "brand_ready"; workspaceId: string; profileId: string; brandName: string };

export type BrandWorkspaceOption = BrandSignupIdentity & { brandName: string; handle: string };

async function loadProfileState(
  client: SupabaseClient<Database>,
  profileId: string,
): Promise<{ published: boolean; displayName: string; handle: string }> {
  const { data, error } = await client
    .from("profiles")
    .select("id,published_at,display_name,handle")
    .eq("id", profileId)
    .single();
  if (error) throw error;
  if (!data || data.id !== profileId) {
    throw new Error("Onboarding profile is unavailable.");
  }
  return { published: data.published_at !== null, displayName: data.display_name, handle: data.handle };
}

export async function loadCreatorOnboardingResume(
  client: SupabaseClient<Database>,
): Promise<CreatorOnboardingResume> {
  const identities = await loadAccountSignupIdentities(client);
  const creator = identities.creator;
  if (identities.role !== "creator" || !creator) {
    return { kind: "identity_required", role: "creator" };
  }

  const { published, displayName, handle } = await loadProfileState(client, creator.profileId);
  if (creator.onboardingState === "complete") {
    if (!published) throw new Error("Creator setup state needs reconciliation.");
    return { kind: "creator_ready", profileId: creator.profileId, displayName, handle };
  }
  if (published) throw new Error("Creator setup state needs reconciliation.");

  const draft = await loadCreatorDraft(client, creator.profileId);
  return {
    kind: "creator_draft",
    profileId: creator.profileId,
    displayName,
    handle,
    screen: draft?.current_screen ?? "CON-ONB-001",
    draft,
  };
}

export async function loadBrandOnboardingResume(
  client: SupabaseClient<Database>,
  selectedWorkspaceId?: string,
): Promise<BrandOnboardingResume> {
  const identities = await loadAccountSignupIdentities(client);
  if (identities.role !== "brand" || identities.brands.length === 0) {
    return { kind: "identity_required", role: "brand" };
  }
  if (!selectedWorkspaceId && identities.brands.length > 1) {
    const { data: profiles, error } = await client
      .from("profiles")
      .select("id,display_name,handle")
      .in("id", identities.brands.map(({ profileId }) => profileId));
    if (error) throw error;
    const byId = new Map((profiles ?? []).map((profile) => [profile.id, profile]));
    const workspaces = identities.brands.map((brand) => {
      const profile = byId.get(brand.profileId);
      if (!profile) throw new Error("Brand workspace profile is unavailable.");
      return { ...brand, brandName: profile.display_name, handle: profile.handle };
    });
    return { kind: "choose_brand_workspace", workspaces };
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
    handle: profile.handle,
    screen: draft?.current_screen ?? "BR-ONB-001",
    draft,
  };
}
