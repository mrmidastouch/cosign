import type { SupabaseClient } from "@supabase/supabase-js";
import type { Database } from "./database.types";

type CompletionArgs = { p_profile_id: string; p_expected_revision: number; p_request_id: string };
type CompletionDatabase = Omit<Database, "public"> & {
  public: Omit<Database["public"], "Functions"> & {
    Functions: Database["public"]["Functions"] & {
      complete_creator_onboarding_web: { Args: CompletionArgs; Returns: string };
      complete_brand_onboarding_web: { Args: CompletionArgs; Returns: string };
    };
  };
};

type CampaignType = "tiktok_shop" | "ugc" | "meta_ads";
type CreatorScreen =
  | "CON-ONB-001"
  | "CON-ONB-002"
  | "CON-ONB-003"
  | "CON-ONB-004"
  | "CON-ONB-005";
type BrandScreen = "BR-ONB-001" | "BR-ONB-002" | "BR-ONB-003";

export type CreatorDraftFields = {
  current_screen: CreatorScreen;
  avatar_path: string | null;
  experience: string | null;
  campaign_types: CampaignType[];
  bio: string | null;
  niches: string[];
  creative_signature: string[];
  work_example_urls: string[];
};

export type BrandDraftFields = {
  current_screen: BrandScreen;
  logo_path: string | null;
  work_email: string | null;
  website: string | null;
  phone: string | null;
  years_in_business: number | null;
  industry: string | null;
  about: string | null;
  campaign_types: CampaignType[];
  partnership_goal: string | null;
};

export type CreatorDraft = CreatorDraftFields & {
  profile_id: string;
  revision: number;
  updated_at: string;
};

export type BrandDraft = BrandDraftFields & {
  profile_id: string;
  revision: number;
  updated_at: string;
};

export function initialCreatorDraftFields(): CreatorDraftFields {
  return {
    current_screen: "CON-ONB-001",
    avatar_path: null,
    experience: null,
    campaign_types: [],
    bio: null,
    niches: [],
    creative_signature: [],
    work_example_urls: [],
  };
}

export function initialBrandDraftFields(): BrandDraftFields {
  return {
    current_screen: "BR-ONB-001",
    logo_path: null,
    work_email: null,
    website: null,
    phone: null,
    years_in_business: null,
    industry: null,
    about: null,
    campaign_types: [],
    partnership_goal: null,
  };
}

export class DraftConflictError extends Error {
  constructor() {
    super("This draft changed or is unavailable. Reload it before saving again.");
    this.name = "DraftConflictError";
  }
}

export class DraftConfirmationError extends Error {
  constructor() {
    super("The onboarding draft save could not be confirmed. Reload before continuing.");
    this.name = "DraftConfirmationError";
  }
}

export class OnboardingCompletionConflictError extends Error {
  constructor() {
    super("The onboarding profile changed or has already been completed. Reload it before continuing.");
    this.name = "OnboardingCompletionConflictError";
  }
}

function isOnboardingCompletionConflict(error: unknown): boolean {
  if (!error || typeof error !== "object") return false;
  const candidate = error as { code?: unknown; message?: unknown };
  return candidate.code === "40001"
    || (candidate.code === "P0001" && candidate.message === "onboarding_draft_changed")
    || (candidate.code === "23505" && candidate.message === "onboarding_already_complete");
}

function confirmDraft<T extends { profile_id: string; current_screen: string; revision: number }>(
  data: unknown,
  profileId: string,
  expectedRevision: number,
  screen: string,
): T {
  const draft = data as { profile_id?: unknown; current_screen?: unknown; revision?: unknown } | null;
  if (
    !draft || draft.profile_id !== profileId ||
    draft.current_screen !== screen || draft.revision !== expectedRevision + 1
  ) throw new DraftConfirmationError();
  return data as T;
}

async function loadDraft<T>(
  client: SupabaseClient<Database>,
  table: "creator_onboarding_drafts" | "brand_onboarding_drafts",
  profileId: string,
): Promise<T | null> {
  const { data, error } = await client
    .from(table)
    .select("*")
    .eq("profile_id", profileId)
    .maybeSingle();
  if (error) throw error;
  return data as T | null;
}

async function saveDraft<T extends { profile_id: string; current_screen: string; revision: number }>(
  client: SupabaseClient<Database>,
  table: "creator_onboarding_drafts" | "brand_onboarding_drafts",
  profileId: string,
  expectedRevision: number,
  fields: CreatorDraftFields | BrandDraftFields,
): Promise<T> {
  if (!Number.isSafeInteger(expectedRevision + 1) || expectedRevision < 0) {
    throw new Error("Invalid draft revision.");
  }

  if (expectedRevision === 0) {
    const { data: auth, error: authError } = await client.auth.getUser();
    if (authError) throw authError;
    if (!auth.user) throw new Error("Authentication is required to save a draft.");
    const { data, error } = await client
      .from(table)
      .insert({ ...fields, profile_id: profileId, owner_user_id: auth.user.id })
      .select("*")
      .single();
    if (error?.code === "23505") throw new DraftConflictError();
    if (error) throw error;
    return confirmDraft<T>(data, profileId, expectedRevision, fields.current_screen);
  }

  // A stale client gets zero rows instead of silently replacing a newer draft.
  const { data, error } = await client
    .from(table)
    .update(fields)
    .eq("profile_id", profileId)
    .eq("revision", expectedRevision)
    .select("*")
    .maybeSingle();
  if (error) throw error;
  if (!data) throw new DraftConflictError();
  return confirmDraft<T>(data, profileId, expectedRevision, fields.current_screen);
}

export function loadCreatorDraft(client: SupabaseClient<Database>, profileId: string) {
  return loadDraft<CreatorDraft>(client, "creator_onboarding_drafts", profileId);
}

export function saveCreatorDraft(
  client: SupabaseClient<Database>,
  profileId: string,
  expectedRevision: number,
  fields: CreatorDraftFields,
) {
  return saveDraft<CreatorDraft>(
    client, "creator_onboarding_drafts", profileId, expectedRevision, fields,
  );
}

export function loadBrandDraft(client: SupabaseClient<Database>, profileId: string) {
  return loadDraft<BrandDraft>(client, "brand_onboarding_drafts", profileId);
}

export function saveBrandDraft(
  client: SupabaseClient<Database>,
  profileId: string,
  expectedRevision: number,
  fields: BrandDraftFields,
) {
  return saveDraft<BrandDraft>(
    client, "brand_onboarding_drafts", profileId, expectedRevision, fields,
  );
}

export async function ensureCreatorDraft(
  client: SupabaseClient<Database>,
  profileId: string,
): Promise<CreatorDraft> {
  const existing = await loadCreatorDraft(client, profileId);
  if (existing) return existing;
  try {
    return await saveCreatorDraft(client, profileId, 0, initialCreatorDraftFields());
  } catch (error) {
    if (!(error instanceof DraftConflictError)) throw error;
    const raced = await loadCreatorDraft(client, profileId);
    if (!raced) throw error;
    return raced;
  }
}

export async function ensureBrandDraft(
  client: SupabaseClient<Database>,
  profileId: string,
): Promise<BrandDraft> {
  const existing = await loadBrandDraft(client, profileId);
  if (existing) return existing;
  try {
    return await saveBrandDraft(client, profileId, 0, initialBrandDraftFields());
  } catch (error) {
    if (!(error instanceof DraftConflictError)) throw error;
    const raced = await loadBrandDraft(client, profileId);
    if (!raced) throw error;
    return raced;
  }
}

async function completeOnboarding(
  client: SupabaseClient<Database>,
  operation: "complete_creator_onboarding_web" | "complete_brand_onboarding_web",
  profileId: string,
  expectedRevision: number,
  requestId: string,
): Promise<string> {
  if (!Number.isSafeInteger(expectedRevision) || expectedRevision < 1) {
    throw new Error("Save the latest onboarding draft before finishing.");
  }
  // Keep requestId stable across retries when a response is lost.
  // The wrapper is required: falling back to the legacy RPC can retry a stale
  // revision indefinitely on PostgREST. Deploy the wrapper before this client.
  const completionClient = client as unknown as SupabaseClient<CompletionDatabase>;
  const { data, error } = await completionClient.rpc(operation, {
    p_profile_id: profileId,
    p_expected_revision: expectedRevision,
    p_request_id: requestId,
  });
  if (error) {
    if (isOnboardingCompletionConflict(error)) throw new OnboardingCompletionConflictError();
    throw error;
  }
  if (data !== profileId) throw new Error("Onboarding completion returned an unexpected profile.");
  return data;
}

export function completeCreatorOnboarding(
  client: SupabaseClient<Database>,
  profileId: string,
  expectedRevision: number,
  requestId: string,
) {
  return completeOnboarding(
    client, "complete_creator_onboarding_web", profileId, expectedRevision, requestId,
  );
}

export function completeBrandOnboarding(
  client: SupabaseClient<Database>,
  profileId: string,
  expectedRevision: number,
  requestId: string,
) {
  return completeOnboarding(
    client, "complete_brand_onboarding_web", profileId, expectedRevision, requestId,
  );
}

export async function loadBrandWorkEmailVerification(
  client: SupabaseClient<Database>,
  profileId: string,
): Promise<boolean> {
  const { data, error } = await client.rpc("brand_work_email_is_verified", {
    p_profile_id: profileId,
  });
  if (error) throw error;
  if (typeof data !== "boolean") throw new Error("Brand email verification could not be confirmed.");
  return data;
}
