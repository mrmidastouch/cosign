import { createClient, type SupabaseClient } from "@supabase/supabase-js";
import type { Database } from "./database.types";
import { getSupabaseConfig } from "./config";
import { listPublicCreatorFeaturedAccounts, type PublicFeaturedAccount } from "./creator-profile-accounts";

type ProfileRow = Database["public"]["Tables"]["profiles"]["Row"];
type CreatorDetails = Database["public"]["Tables"]["creator_profile_details"]["Row"];
type BrandDetails = Database["public"]["Tables"]["brand_profile_details"]["Row"];
const uuidSegment = "[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}";
const profileMediaObjectName = new RegExp(
  `^${uuidSegment}/${uuidSegment}\\.(?:jpg|jpeg|png|webp)$`, "i",
);

type PublicIdentity = Pick<ProfileRow,
  "id" | "handle" | "display_name" | "avatar_path" | "bio" | "published_at"
>;

export type PublishedProfile =
  | (PublicIdentity & { kind: "creator"; details: Pick<CreatorDetails,
    "experience" | "campaign_types" | "niches" | "creative_signature" | "work_example_urls"
  > & { featured_accounts: PublicFeaturedAccount[] } })
  | (PublicIdentity & { kind: "brand"; details: Pick<BrandDetails,
    "website" | "years_in_business" | "industry" | "about" | "campaign_types" | "partnership_goal"
  > });

// Public routes must never inherit a viewer's cookies: owner RLS also permits
// unpublished profiles, while the public URL must only show published data.
export function createAnonymousSupabaseClient(): SupabaseClient<Database> {
  const { url, publishableKey } = getSupabaseConfig();
  return createClient<Database>(url, publishableKey, {
    auth: { persistSession: false, autoRefreshToken: false, detectSessionInUrl: false },
  });
}

export async function getPublishedProfile(
  client: SupabaseClient<Database>,
  handle: string,
): Promise<PublishedProfile | null> {
  if (!handle || handle.length > 80 || handle !== handle.trim()) return null;

  const { data: identity, error } = await client.from("profiles")
    .select("id,kind,handle,display_name,avatar_path,bio,published_at")
    .eq("handle", handle)
    .not("published_at", "is", null)
    .maybeSingle();
  if (error) throw error;
  if (!identity?.published_at) return null;

  const publicIdentity: PublicIdentity = {
    id: identity.id,
    handle: identity.handle,
    display_name: identity.display_name,
    avatar_path: identity.avatar_path,
    bio: identity.bio,
    published_at: identity.published_at,
  };

  if (identity.kind === "creator") {
    const { data: details, error: detailError } = await client.from("creator_profile_details")
      .select("experience,campaign_types,niches,creative_signature,work_example_urls")
      .eq("profile_id", identity.id)
      .maybeSingle();
    if (detailError) throw detailError;
    if (!details) throw new Error("Published Creator profile is missing its finalized details.");
    const featured_accounts = await listPublicCreatorFeaturedAccounts(client, handle);
    return { ...publicIdentity, kind: "creator", details: { ...details, featured_accounts } };
  }

  const { data: details, error: detailError } = await client.from("brand_profile_details")
    .select("website,years_in_business,industry,about,campaign_types,partnership_goal")
    .eq("profile_id", identity.id)
    .maybeSingle();
  if (detailError) throw detailError;
  if (!details) throw new Error("Published Brand profile is missing its finalized details.");
  return { ...publicIdentity, kind: "brand", details };
}

export async function getPublishedAvatarUrl(
  client: SupabaseClient<Database>,
  profile: PublishedProfile,
): Promise<string | null> {
  const path = profile.avatar_path;
  if (!path) return null;
  const bucket = profile.kind === "creator" ? "public-profile-media" : "brand-public-media";
  const prefix = `${bucket}/${profile.id}/`;
  if (!path.startsWith(prefix)) return null;
  const name = path.slice(bucket.length + 1);
  // Match the object-name validation in register_profile_media exactly.
  if (!profileMediaObjectName.test(name)) return null;
  const { data, error } = await client.storage.from(bucket).createSignedUrl(name, 300);
  if (error) return null;
  return data.signedUrl;
}
