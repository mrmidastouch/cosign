import type { SupabaseClient } from "@supabase/supabase-js";
import type { Database } from "./database.types";

export type CampaignType = "tiktok_shop" | "ugc" | "meta_ads";
export const PROFILE_CAMPAIGN_TYPES: { value: CampaignType; label: string }[] = [
  { value: "tiktok_shop", label: "TikTok Shop" },
  { value: "ugc", label: "UGC" },
  { value: "meta_ads", label: "Meta Ads" },
];

export type CreatorEditableProfile = {
  profile_id: string;
  profile_revision: number;
  handle: string;
  display_name: string;
  avatar_path: string | null;
  bio: string | null;
  experience: string;
  campaign_types: CampaignType[];
  niches: string[];
  creative_signature: string[];
  work_example_urls: string[];
};

export type BrandEditableProfile = {
  profile_id: string;
  profile_revision: number;
  handle: string;
  display_name: string;
  avatar_path: string;
  bio: string | null;
  contact_email: string | null;
  work_email_verified: boolean;
  website: string | null;
  years_in_business: number;
  industry: string;
  about: string | null;
  campaign_types: CampaignType[];
  partnership_goal: string | null;
};

export type CreatorProfileSave = Omit<CreatorEditableProfile, "profile_revision">;
export type BrandProfileSave = Omit<BrandEditableProfile,
  "profile_revision" | "contact_email" | "work_email_verified" | "bio">;

type CreatorEditRow = CreatorEditableProfile;
type BrandEditRow = Omit<BrandEditableProfile, "avatar_path"> & { avatar_path: string | null };
type CreatorUpdateArgs = {
  p_profile_id: string; p_expected_revision: number; p_request_id: string;
  p_handle: string; p_display_name: string; p_avatar_path: string | null;
  p_bio: string | null; p_experience: string; p_campaign_types: string[];
  p_niches: string[]; p_creative_signature: string[]; p_work_example_urls: string[];
};
type BrandUpdateArgs = {
  p_profile_id: string; p_expected_revision: number; p_request_id: string;
  p_handle: string; p_display_name: string; p_avatar_path: string;
  p_website: string | null; p_years_in_business: number; p_industry: string;
  p_about: string | null; p_campaign_types: string[]; p_partnership_goal: string | null;
};

type ProfileEditorDatabase = Omit<Database, "public"> & {
  public: Omit<Database["public"], "Functions"> & {
    Functions: Omit<Database["public"]["Functions"],
      "get_my_creator_profile_for_edit" | "get_my_brand_profile_for_edit"
      | "update_my_creator_profile" | "update_my_brand_profile"> & {
      get_my_creator_profile_for_edit: {
        Args: { p_profile_id: string };
        Returns: CreatorEditRow[];
      };
      get_my_brand_profile_for_edit: {
        Args: { p_profile_id: string };
        Returns: BrandEditRow[];
      };
      update_my_creator_profile: {
        Args: CreatorUpdateArgs;
        Returns: number;
      };
      update_my_creator_profile_web: { Args: CreatorUpdateArgs; Returns: number };
      update_my_brand_profile: {
        Args: BrandUpdateArgs;
        Returns: number;
      };
      update_my_brand_profile_web: { Args: BrandUpdateArgs; Returns: number };
    };
  };
};

type EditorOperation = "invalid" | "handle-unavailable" | "conflict" | "unavailable" | "retryable";

export class ProfileEditorError extends Error {
  readonly operation: EditorOperation;

  constructor(operation: EditorOperation) {
    super(operation === "conflict"
      ? "This profile changed in another session. Reload the latest profile before saving."
      : operation === "unavailable"
        ? "This profile is unavailable to this account."
        : operation === "handle-unavailable"
          ? "That handle is unavailable. Choose another."
        : operation === "invalid"
          ? "Review your profile details and try again."
          : "Cosign could not confirm the save. Retry the same save to check its status.");
    this.name = "ProfileEditorError";
    this.operation = operation;
  }
}

const uuid = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;
const campaignTypes = new Set(PROFILE_CAMPAIGN_TYPES.map(({ value }) => value));

function editorClient(client: SupabaseClient<Database>) {
  return client as unknown as SupabaseClient<ProfileEditorDatabase>;
}

function mapError(error: { code?: string | null; message?: string | null }): ProfileEditorError {
  if (error.code === "40001" || (error.code === "P0001" && error.message === "profile_changed")) return new ProfileEditorError("conflict");
  if (error.code === "42501") return new ProfileEditorError("unavailable");
  if (error.code === "23505") return new ProfileEditorError("handle-unavailable");
  if (error.code === "22023") return new ProfileEditorError("invalid");
  return new ProfileEditorError("retryable");
}

function validCommon(row: { profile_id: string; profile_revision: number;
  handle: string; display_name: string; campaign_types: string[] }): boolean {
  return uuid.test(row.profile_id) && Number.isSafeInteger(row.profile_revision)
    && row.profile_revision > 0 && typeof row.handle === "string"
    && typeof row.display_name === "string" && Array.isArray(row.campaign_types)
    && row.campaign_types.length > 0 && row.campaign_types.length <= 3
    && row.campaign_types.every((value) => campaignTypes.has(value as CampaignType))
    && new Set(row.campaign_types).size === row.campaign_types.length;
}

export async function readConfirmedProfile<T extends { profile_revision: number }>(
  load: () => Promise<T>, confirmedRevision: number,
): Promise<T | null> {
  // The save receipt identifies the original revision, which another session
  // may already have superseded. Never reopen edits on an older read.
  const current = await load().catch(() => null);
  return current && current.profile_revision >= confirmedRevision ? current : null;
}

export async function loadMyCreatorProfileForEdit(
  client: SupabaseClient<Database>, profileId: string,
): Promise<CreatorEditableProfile> {
  if (!uuid.test(profileId)) throw new ProfileEditorError("unavailable");
  const { data, error } = await editorClient(client).rpc("get_my_creator_profile_for_edit", {
    p_profile_id: profileId.toLowerCase(),
  });
  if (error) throw mapError(error);
  if (!Array.isArray(data) || data.length !== 1 || !validCommon(data[0])
      || data[0].profile_id.toLowerCase() !== profileId.toLowerCase()
      || typeof data[0].experience !== "string"
      || !Array.isArray(data[0].niches) || !Array.isArray(data[0].creative_signature)
      || !Array.isArray(data[0].work_example_urls)) {
    throw new ProfileEditorError("unavailable");
  }
  return data[0];
}

export async function loadMyBrandProfileForEdit(
  client: SupabaseClient<Database>, profileId: string,
): Promise<BrandEditableProfile> {
  if (!uuid.test(profileId)) throw new ProfileEditorError("unavailable");
  const { data, error } = await editorClient(client).rpc("get_my_brand_profile_for_edit", {
    p_profile_id: profileId.toLowerCase(),
  });
  if (error) throw mapError(error);
  if (!Array.isArray(data) || data.length !== 1 || !validCommon(data[0])
      || data[0].profile_id.toLowerCase() !== profileId.toLowerCase()
      || (data[0].avatar_path !== null && typeof data[0].avatar_path !== "string")
      || !Number.isSafeInteger(data[0].years_in_business)
      || typeof data[0].industry !== "string"
      || typeof data[0].work_email_verified !== "boolean") {
    throw new ProfileEditorError("unavailable");
  }
  return { ...data[0], avatar_path: data[0].avatar_path ?? "" };
}

export async function saveMyCreatorProfile(
  client: SupabaseClient<Database>,
  attempt: CreatorProfileSave & { expectedRevision: number; requestId: string },
): Promise<number> {
  if (!uuid.test(attempt.profile_id) || !uuid.test(attempt.requestId)
      || !Number.isSafeInteger(attempt.expectedRevision) || attempt.expectedRevision < 1) {
    throw new ProfileEditorError("invalid");
  }
  const args = {
    p_profile_id: attempt.profile_id,
    p_expected_revision: attempt.expectedRevision,
    p_request_id: attempt.requestId,
    p_handle: attempt.handle,
    p_display_name: attempt.display_name,
    p_avatar_path: attempt.avatar_path,
    p_bio: attempt.bio,
    p_experience: attempt.experience,
    p_campaign_types: attempt.campaign_types,
    p_niches: attempt.niches,
    p_creative_signature: attempt.creative_signature,
    p_work_example_urls: attempt.work_example_urls,
  };
  let { data, error } = await editorClient(client).rpc("update_my_creator_profile_web", args);
  if (error?.code === "PGRST202") ({ data, error } = await editorClient(client).rpc("update_my_creator_profile", args));
  if (error) throw mapError(error);
  if (typeof data !== "number" || !Number.isSafeInteger(data)
      || data < attempt.expectedRevision) throw new ProfileEditorError("retryable");
  return data;
}

export async function saveMyBrandProfile(
  client: SupabaseClient<Database>,
  attempt: BrandProfileSave & { expectedRevision: number; requestId: string },
): Promise<number> {
  if (!uuid.test(attempt.profile_id) || !uuid.test(attempt.requestId)
      || !Number.isSafeInteger(attempt.expectedRevision) || attempt.expectedRevision < 1) {
    throw new ProfileEditorError("invalid");
  }
  const args = {
    p_profile_id: attempt.profile_id,
    p_expected_revision: attempt.expectedRevision,
    p_request_id: attempt.requestId,
    p_handle: attempt.handle,
    p_display_name: attempt.display_name,
    p_avatar_path: attempt.avatar_path,
    p_website: attempt.website,
    p_years_in_business: attempt.years_in_business,
    p_industry: attempt.industry,
    p_about: attempt.about,
    p_campaign_types: attempt.campaign_types,
    p_partnership_goal: attempt.partnership_goal,
  };
  let { data, error } = await editorClient(client).rpc("update_my_brand_profile_web", args);
  if (error?.code === "PGRST202") ({ data, error } = await editorClient(client).rpc("update_my_brand_profile", args));
  if (error) throw mapError(error);
  if (typeof data !== "number" || !Number.isSafeInteger(data)
      || data < attempt.expectedRevision) throw new ProfileEditorError("retryable");
  return data;
}
