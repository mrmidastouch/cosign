import type { SupabaseClient } from "@supabase/supabase-js";
import type { Database } from "./database.types";
import type { CampaignType } from "./campaigns";

export type DiscoverableCreator = {
  creator_profile_id: string;
  creator_handle: string;
  creator_display_name: string;
  creator_avatar_path: string | null;
  creator_bio: string | null;
  creator_experience: string;
  creator_campaign_types: CampaignType[];
  creator_niches: string[];
  creator_signature: string[];
  published_at: string;
};

export type CreatorDiscoveryCursor = { publishedAt: string; profileId: string };
export type CreatorDiscoveryPage = {
  creators: DiscoverableCreator[];
  nextCursor: CreatorDiscoveryCursor | null;
};

type PendingDatabase = Omit<Database, "public"> & {
  public: Omit<Database["public"], "Functions"> & {
    Functions: Omit<Database["public"]["Functions"], "list_brand_discoverable_creators"> & {
      list_brand_discoverable_creators: {
        Args: {
          p_workspace_id: string;
          p_search?: string | null;
          p_campaign_type?: string | null;
          p_before_at?: string | null;
          p_before_id?: string | null;
          p_limit?: number;
        };
        Returns: DiscoverableCreator[];
      };
    };
  };
};

const uuidPattern = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;
const kinds: CampaignType[] = ["tiktok_shop", "ugc", "meta_ads"];

// This hosted RPC enforces current Brand membership before reading public
// Creator rows. It never includes connected accounts or verified metrics.
export async function listDiscoverableCreators(
  client: SupabaseClient<Database>,
  workspaceId: string,
  options: {
    search?: string;
    campaignType?: CampaignType | null;
    before?: CreatorDiscoveryCursor | null;
    limit?: number;
  } = {},
): Promise<CreatorDiscoveryPage> {
  const search = options.search?.trim() || null;
  const kind = options.campaignType ?? null;
  const before = options.before ?? null;
  const limit = options.limit ?? 20;
  if (!uuidPattern.test(workspaceId) || !Number.isInteger(limit)
      || limit < 1 || limit > 49
      || (search !== null && (search.length > 80 || /[\x00-\x1f\x7f]/.test(search)))
      || (kind !== null && !kinds.includes(kind))
      || (before !== null && (!uuidPattern.test(before.profileId)
        || !Number.isFinite(Date.parse(before.publishedAt))))) {
    throw new Error("Invalid Creator discovery request.");
  }
  const pendingClient = client as unknown as SupabaseClient<PendingDatabase>;
  const { data, error } = await pendingClient.rpc("list_brand_discoverable_creators", {
    p_workspace_id: workspaceId.toLowerCase(),
    p_search: search,
    p_campaign_type: kind,
    p_before_at: before?.publishedAt ?? null,
    p_before_id: before?.profileId.toLowerCase() ?? null,
    p_limit: limit + 1,
  });
  if (error) throw error;
  if (!Array.isArray(data) || data.length > limit + 1 || data.some((row) =>
    !uuidPattern.test(row.creator_profile_id)
    || !row.creator_handle || !row.creator_display_name
    || !Number.isFinite(Date.parse(row.published_at))
    || !Array.isArray(row.creator_campaign_types)
    || row.creator_campaign_types.some((value) => !kinds.includes(value))
    || !Array.isArray(row.creator_niches)
    || !Array.isArray(row.creator_signature))) {
    throw new Error("Creator discovery was not confirmed by the server.");
  }
  const creators = data.slice(0, limit);
  const last = creators.at(-1);
  return {
    creators,
    nextCursor: data.length > limit && last
      ? { publishedAt: last.published_at, profileId: last.creator_profile_id }
      : null,
  };
}

export async function signedCreatorPortraitUrl(
  client: SupabaseClient<Database>, creator: DiscoverableCreator,
): Promise<string | null> {
  const path = creator.creator_avatar_path;
  if (!path) return null;
  const prefix = `public-profile-media/${creator.creator_profile_id}/`;
  if (!path.startsWith(prefix)) return null;
  const objectName = path.slice("public-profile-media/".length);
  if (!/^[0-9a-f-]{36}\/[0-9a-f-]{36}\.(?:jpg|jpeg|png|webp)$/i.test(objectName)) return null;
  const { data, error } = await client.storage.from("public-profile-media")
    .createSignedUrl(objectName, 300);
  return error ? null : data.signedUrl;
}

export type BrandCreatorPreview = {
  creators: DiscoverableCreator[];
  portraits: Record<string, string>;
  loadFailed: boolean;
};

// The Desk preview uses the same membership-checked discovery read as the
// full directory. Portrait failures must not hide otherwise valid profiles.
export async function loadBrandCreatorPreview(
  client: SupabaseClient<Database>, workspaceId: string,
): Promise<BrandCreatorPreview> {
  try {
    const { creators } = await listDiscoverableCreators(client, workspaceId, { limit: 4 });
    const signed = await Promise.all(creators.map(async (creator) => {
      const url = await signedCreatorPortraitUrl(client, creator).catch(() => null);
      return [creator.creator_profile_id, url] as const;
    }));
    return {
      creators,
      portraits: Object.fromEntries(signed.filter(([, url]) => Boolean(url))) as Record<string, string>,
      loadFailed: false,
    };
  } catch {
    return { creators: [], portraits: {}, loadFailed: true };
  }
}
