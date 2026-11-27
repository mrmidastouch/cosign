import { PROFILE_CAMPAIGN_TYPES, type BrandProfileSave, type CampaignType, type CreatorProfileSave } from "./supabase/profile-editor.ts";

export type ProfileSaveAttempt<T> = T & { expectedRevision: number; requestId: string };

type CommonFields = Pick<CreatorProfileSave, "profile_id" | "handle" | "display_name" | "avatar_path" | "campaign_types">;
const uuid = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;

export function profileSaveStorageKey(userId: string, profileId: string, workspaceId?: string): string {
  const scope = workspaceId ? `brand:${workspaceId.toLowerCase()}` : "creator";
  return `cosign:profile-save:v1:${userId.toLowerCase()}:${scope}:${profileId.toLowerCase()}`;
}

function record(value: unknown): value is Record<string, unknown> {
  return value !== null && typeof value === "object" && !Array.isArray(value);
}

function readStoredAttempt(key: string): Record<string, unknown> | null {
  try {
    const raw = window.sessionStorage.getItem(key);
    const stored: unknown = raw ? JSON.parse(raw) : null;
    return record(stored) && stored.scope === key && record(stored.attempt) ? stored.attempt : null;
  } catch { return null; }
}

function nullableText(value: unknown): value is string | null {
  return value === null || typeof value === "string";
}

function textList(value: unknown): value is string[] {
  return Array.isArray(value) && value.every((item) => typeof item === "string");
}

function campaignTypes(value: unknown): value is CampaignType[] {
  return Array.isArray(value) && value.length > 0 && value.length <= PROFILE_CAMPAIGN_TYPES.length
    && value.every((kind) => PROFILE_CAMPAIGN_TYPES.some(({ value: allowed }) => kind === allowed));
}

function commonFields(saved: Record<string, unknown>, profileId: string): ProfileSaveAttempt<CommonFields> | null {
  const { profile_id, handle, display_name, avatar_path, campaign_types, expectedRevision, requestId } = saved;
  if (typeof profile_id !== "string" || !uuid.test(profile_id) || profile_id.toLowerCase() !== profileId.toLowerCase()
      || typeof handle !== "string" || typeof display_name !== "string" || !nullableText(avatar_path)
      || !campaignTypes(campaign_types) || typeof expectedRevision !== "number"
      || !Number.isSafeInteger(expectedRevision) || expectedRevision < 1
      || typeof requestId !== "string" || !uuid.test(requestId)) return null;
  return { profile_id, handle, display_name, avatar_path, campaign_types, expectedRevision, requestId };
}

export function readCreatorProfileSaveAttempt(key: string, profileId: string): ProfileSaveAttempt<CreatorProfileSave> | null {
  const saved = readStoredAttempt(key);
  if (!saved) return null;
  const common = commonFields(saved, profileId);
  const { bio, experience, niches, creative_signature, work_example_urls } = saved;
  if (!common || !nullableText(bio) || typeof experience !== "string"
      || !textList(niches) || !textList(creative_signature) || !textList(work_example_urls)) return null;
  return { ...common, bio, experience, niches, creative_signature, work_example_urls };
}

export function readBrandProfileSaveAttempt(key: string, profileId: string): ProfileSaveAttempt<BrandProfileSave> | null {
  const saved = readStoredAttempt(key);
  if (!saved) return null;
  const common = commonFields(saved, profileId);
  const { website, years_in_business, industry, about, partnership_goal } = saved;
  if (!common || typeof common.avatar_path !== "string" || !nullableText(website)
      || typeof years_in_business !== "number" || !Number.isSafeInteger(years_in_business) || years_in_business < 0
      || typeof industry !== "string" || !nullableText(about) || !nullableText(partnership_goal)) return null;
  return { ...common, avatar_path: common.avatar_path, website, years_in_business, industry, about, partnership_goal };
}

export function storeProfileSaveAttempt(key: string, attempt: ProfileSaveAttempt<CreatorProfileSave | BrandProfileSave>): void {
  try {
    window.sessionStorage.setItem(key, JSON.stringify({ scope: key, attempt }));
  } catch { /* The mounted editor keeps an in-memory retry. */ }
}

export function clearProfileSaveAttempt(key: string, requestId: string): void {
  if (readStoredAttempt(key)?.requestId !== requestId) return;
  try {
    window.sessionStorage.removeItem(key);
  } catch { /* A later retry still uses the exact retained request. */ }
}
