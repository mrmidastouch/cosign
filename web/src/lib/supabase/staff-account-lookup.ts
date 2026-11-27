import type { SupabaseClient } from "@supabase/supabase-js";
import type { Database } from "./database.types";

export type StaffAccountProfile = {
  profile_id: string;
  kind: "creator" | "brand";
  handle: string;
  display_name: string;
  published: boolean;
  created_at: string;
};

export type StaffAccountSearchPage = {
  profiles: StaffAccountProfile[];
  hasMore: boolean;
  nextCursor: { name: string; id: string } | null;
};

type LookupDatabase = Omit<Database, "public"> & {
  public: Omit<Database["public"], "Functions"> & {
    Functions: Omit<Database["public"]["Functions"], "search_staff_account_profiles"> & {
      search_staff_account_profiles: {
        Args: {
          p_query: string;
          p_kind: string | null;
          p_after_name: string | null;
          p_after_id: string | null;
          p_limit: number;
        };
        Returns: StaffAccountProfile[];
      };
    };
  };
};

function lookupClient(client: SupabaseClient<Database>): SupabaseClient<LookupDatabase> {
  return client as unknown as SupabaseClient<LookupDatabase>;
}

export class StaffAccountLookupError extends Error {
  readonly operation: "denied" | "invalid" | "retryable";

  constructor(operation: "denied" | "invalid" | "retryable") {
    super(operation === "invalid"
      ? "Search needs at least three characters and a valid profile filter or cursor."
      : "Account lookup is unavailable to this staff account.");
    this.name = "StaffAccountLookupError";
    this.operation = operation;
  }
}

const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

function parseProfile(value: unknown): StaffAccountProfile | null {
  if (!value || typeof value !== "object" || Array.isArray(value)) return null;
  const row = value as Record<string, unknown>;
  if (!(typeof row.profile_id === "string" && uuid.test(row.profile_id)
    && (row.kind === "creator" || row.kind === "brand")
    && typeof row.handle === "string" && row.handle.length > 0 && row.handle.length <= 80
    && typeof row.display_name === "string" && row.display_name.length > 0 && row.display_name.length <= 120
    && typeof row.published === "boolean"
    && typeof row.created_at === "string" && Number.isFinite(Date.parse(row.created_at)))) return null;
  return {
    profile_id: row.profile_id,
    kind: row.kind,
    handle: row.handle,
    display_name: row.display_name,
    published: row.published,
    created_at: row.created_at,
  };
}

export async function searchStaffAccountProfiles(
  client: SupabaseClient<Database>,
  input: {
    query: string;
    kind: "creator" | "brand" | null;
    afterName: string | null;
    afterId: string | null;
  },
): Promise<StaffAccountSearchPage> {
  const query = input.query.trim();
  const cursorValid = (input.afterName === null && input.afterId === null)
    || (typeof input.afterName === "string" && input.afterName.length >= 1
      && input.afterName.length <= 120 && typeof input.afterId === "string" && uuid.test(input.afterId));
  if (query.length < 3 || query.length > 80
      || (input.kind !== null && input.kind !== "creator" && input.kind !== "brand")
      || !cursorValid) {
    throw new StaffAccountLookupError("invalid");
  }

  const { data, error } = await lookupClient(client).rpc("search_staff_account_profiles", {
    p_query: query,
    p_kind: input.kind,
    p_after_name: input.afterName,
    p_after_id: input.afterId,
    p_limit: 21,
  });
  if (error) {
    throw new StaffAccountLookupError(error.code === "42501"
      ? "denied"
      : error.code === "22023" ? "invalid" : "retryable");
  }
  if (!Array.isArray(data) || data.length > 21) {
    throw new StaffAccountLookupError("retryable");
  }
  const parsed = data.map(parseProfile);
  if (parsed.some((profile) => profile === null)) throw new StaffAccountLookupError("retryable");
  const profilesFromServer = parsed as StaffAccountProfile[];
  if (new Set(profilesFromServer.map((profile) => profile.profile_id)).size !== profilesFromServer.length) {
    throw new StaffAccountLookupError("retryable");
  }

  const profiles = profilesFromServer.slice(0, 20);
  const last = profiles.at(-1);
  return {
    profiles,
    hasMore: profilesFromServer.length > 20,
    nextCursor: profilesFromServer.length > 20 && last
      ? { name: last.display_name, id: last.profile_id }
      : null,
  };
}
