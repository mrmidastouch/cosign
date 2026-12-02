import type { SupabaseClient } from "@supabase/supabase-js";
import type { Database } from "./database.types";

export const SOCIAL_PLATFORMS = ["tiktok", "tiktok_shop", "instagram", "facebook", "youtube"] as const;
export type SocialPlatform = typeof SOCIAL_PLATFORMS[number];

export const SOCIAL_CONNECTION_STATES = [
  "authorization_pending", "connected", "sync_pending", "healthy",
  "permission_limited", "disconnected", "revoked", "provider_unavailable",
] as const;
export type SocialConnectionState = typeof SOCIAL_CONNECTION_STATES[number];

export type CreatorSocialAccount = {
  connection_id: string;
  platform: SocialPlatform;
  display_handle: string | null;
  provider_display_name: string | null;
  state: SocialConnectionState;
  ownership_verified_at: string | null;
  last_synced_at: string | null;
  is_featured: boolean;
};

export type CreatorProfileAccounts = {
  profile_revision: number;
  connections: CreatorSocialAccount[];
};

export type FeaturedAccountsAttempt = {
  profileId: string;
  expectedRevision: number;
  requestId: string;
  connectionIds: string[];
};

export type PublicFeaturedAccount = Pick<CreatorSocialAccount,
  "platform" | "display_handle" | "provider_display_name"
>;
export type AccountSettingsOperation = "invalid" | "conflict" | "unavailable" | "retryable";

export class CreatorProfileAccountsError extends Error {
  readonly operation: AccountSettingsOperation;

  constructor(operation: AccountSettingsOperation) {
    super(operation === "conflict"
      ? "Your profile changed in another session. Reload the latest account settings."
      : operation === "unavailable"
        ? "These account settings are unavailable to this account."
        : operation === "invalid"
          ? "Only your current provider-verified accounts can be featured."
          : "Cosign could not confirm the change. Retry the same save to check its status.");
    this.name = "CreatorProfileAccountsError";
    this.operation = operation;
  }
}

type MyAccountsRow = {
  connection_id: string;
  platform: string;
  display_handle: string | null;
  provider_display_name?: string | null;
  state: string;
  ownership_verified_at: string | null;
  last_synced_at: string | null;
  is_featured: boolean;
};

type AccountsDatabase = Omit<Database, "public"> & {
  public: Omit<Database["public"], "Functions"> & {
    Functions: Omit<Database["public"]["Functions"],
      "get_my_creator_account_settings" | "set_my_creator_featured_accounts"
      | "list_public_creator_featured_accounts"> & {
      get_my_creator_account_settings: {
        Args: { p_profile_id: string };
        Returns: { profile_revision: number; connections: MyAccountsRow[] };
      };
      set_my_creator_featured_accounts: {
        Args: {
          p_profile_id: string; p_expected_revision: number; p_request_id: string;
          p_connection_ids: string[];
        };
        Returns: number;
      };
      set_my_creator_featured_accounts_web: {
        Args: {
          p_profile_id: string; p_expected_revision: number; p_request_id: string;
          p_connection_ids: string[];
        };
        Returns: number;
      };
      list_public_creator_featured_accounts: {
        Args: { p_handle: string };
        Returns: Array<Pick<MyAccountsRow,
          "platform" | "display_handle" | "provider_display_name"
        >>;
      };
    };
  };
};

function accountsClient(client: SupabaseClient<Database>): SupabaseClient<AccountsDatabase> {
  return client as unknown as SupabaseClient<AccountsDatabase>;
}

const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const activeStates = new Set<SocialConnectionState>([
  "connected", "sync_pending", "healthy", "permission_limited",
]);

function isPlatform(value: string): value is SocialPlatform {
  return (SOCIAL_PLATFORMS as readonly string[]).includes(value);
}

function isConnectionState(value: string): value is SocialConnectionState {
  return (SOCIAL_CONNECTION_STATES as readonly string[]).includes(value);
}

function parseAccountsSnapshot(data: unknown): CreatorProfileAccounts {
  if (!data || typeof data !== "object" || Array.isArray(data)) {
    throw new CreatorProfileAccountsError("unavailable");
  }
  const row = data as Record<string, unknown>;
  const revision = row.profile_revision;
  if (!Number.isSafeInteger(revision) || (revision as number) < 1
      || !Array.isArray(row.connections)) {
    throw new CreatorProfileAccountsError("unavailable");
  }

  const connections: CreatorSocialAccount[] = row.connections.map((value) => {
    if (!value || typeof value !== "object" || Array.isArray(value)) {
      throw new CreatorProfileAccountsError("unavailable");
    }
    const item = value as Record<string, unknown>;
    if (typeof item.connection_id !== "string" || !uuid.test(item.connection_id)
        || typeof item.platform !== "string" || !isPlatform(item.platform)
        || typeof item.state !== "string" || !isConnectionState(item.state)
        || typeof item.is_featured !== "boolean"
        || (item.display_handle !== null && typeof item.display_handle !== "string")
        || (item.provider_display_name !== undefined && item.provider_display_name !== null
          && typeof item.provider_display_name !== "string")
        || (item.ownership_verified_at !== null && typeof item.ownership_verified_at !== "string")
        || (item.last_synced_at !== null && typeof item.last_synced_at !== "string")) {
      throw new CreatorProfileAccountsError("unavailable");
    }
    return {
      connection_id: item.connection_id,
      platform: item.platform,
      display_handle: item.display_handle as string | null,
      provider_display_name: typeof item.provider_display_name === "string"
        ? item.provider_display_name : null,
      state: item.state,
      ownership_verified_at: item.ownership_verified_at as string | null,
      last_synced_at: item.last_synced_at as string | null,
      is_featured: item.is_featured,
    };
  });
  if (new Set(connections.map(({ connection_id }) => connection_id)).size !== connections.length) {
    throw new CreatorProfileAccountsError("unavailable");
  }
  return { profile_revision: revision as number, connections };
}

function mapOperation(code: string | undefined, message?: string): AccountSettingsOperation {
  if (code === "22023") return "invalid";
  if (code === "40001" || (code === "P0001" && message === "profile_changed")) return "conflict";
  if (code === "42501") return "unavailable";
  return "retryable";
}

export async function loadMyCreatorAccountSettings(
  client: SupabaseClient<Database>, profileId: string,
): Promise<CreatorProfileAccounts> {
  if (!uuid.test(profileId)) throw new CreatorProfileAccountsError("invalid");
  const { data, error } = await accountsClient(client).rpc("get_my_creator_account_settings", {
    p_profile_id: profileId,
  });
  if (error) throw new CreatorProfileAccountsError(mapOperation(error.code));
  return parseAccountsSnapshot(data);
}

export async function saveMyFeaturedCreatorAccounts(
  client: SupabaseClient<Database>, attempt: FeaturedAccountsAttempt,
): Promise<number> {
  if (!uuid.test(attempt.profileId) || !uuid.test(attempt.requestId)
      || !Number.isSafeInteger(attempt.expectedRevision) || attempt.expectedRevision < 1
      || !Array.isArray(attempt.connectionIds)
      || attempt.connectionIds.some((id) => !uuid.test(id))
      || new Set(attempt.connectionIds).size !== attempt.connectionIds.length) {
    throw new CreatorProfileAccountsError("invalid");
  }
  // Do not fall back to the legacy RPC: stale revisions can retry indefinitely.
  const { data, error } = await accountsClient(client).rpc("set_my_creator_featured_accounts_web", {
    p_profile_id: attempt.profileId,
    p_expected_revision: attempt.expectedRevision,
    p_request_id: attempt.requestId,
    p_connection_ids: [...attempt.connectionIds].sort(),
  });
  if (error) throw new CreatorProfileAccountsError(mapOperation(error.code, error.message));
  if (!Number.isSafeInteger(data) || data < attempt.expectedRevision) {
    throw new CreatorProfileAccountsError("retryable");
  }
  return data;
}

export async function listPublicCreatorFeaturedAccounts(
  client: SupabaseClient<Database>, handle: string,
): Promise<PublicFeaturedAccount[]> {
  if (!handle || handle.length > 80 || handle !== handle.trim()) return [];
  const { data, error } = await accountsClient(client).rpc("list_public_creator_featured_accounts", {
    p_handle: handle,
  });
  // Older hosts may not have the additive feature migration during rollout.
  if (error?.code === "PGRST202") return [];
  if (error || !Array.isArray(data)) throw new CreatorProfileAccountsError("retryable");
  return data.flatMap((value) => {
    if (!value || typeof value.platform !== "string" || !isPlatform(value.platform)
        || (value.display_handle !== null && typeof value.display_handle !== "string")
        || (value.provider_display_name !== undefined && value.provider_display_name !== null
          && typeof value.provider_display_name !== "string")) return [];
    return [{
      platform: value.platform,
      display_handle: value.display_handle,
      provider_display_name: typeof value.provider_display_name === "string"
        ? value.provider_display_name : null,
    }];
  });
}

export function canFeatureCreatorAccount(account: CreatorSocialAccount): boolean {
  return account.ownership_verified_at !== null && activeStates.has(account.state);
}
