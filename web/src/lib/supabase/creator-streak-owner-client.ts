import { getSupabaseConfig } from "./config.ts";

export type CreatorStreakOwnerRpcName =
  | "resolve_my_creator_time_zone"
  | "set_my_creator_time_zone"
  | "check_in_creator_streak";

export type CreatorStreakOwnerClient = {
  auth: {
    getUser: () => Promise<{
      data: { user: { id: string } | null };
      error: unknown | null;
    }>;
  };
  rpc: (name: CreatorStreakOwnerRpcName, args?: Record<string, string>) => Promise<{
    data: unknown;
    error: unknown | null;
  }>;
};

const allowedRPCs = new Set<CreatorStreakOwnerRpcName>([
  "resolve_my_creator_time_zone",
  "set_my_creator_time_zone",
  "check_in_creator_streak",
]);

export function createCreatorStreakOwnerClient(accessToken: string): CreatorStreakOwnerClient {
  if (typeof accessToken !== "string" || accessToken.trim().length === 0) {
    throw new Error("creator_streak_owner_mismatch");
  }
  const { url, publishableKey } = getSupabaseConfig();
  const baseURL = url.replace(/\/+$/, "");
  const headers = {
    apikey: publishableKey,
    Authorization: `Bearer ${accessToken}`,
    "Content-Type": "application/json",
    "Accept-Profile": "public",
    "Content-Profile": "public",
  };

  return {
    auth: {
      async getUser() {
        try {
          const response = await fetch(`${baseURL}/auth/v1/user`, {
            method: "GET",
            headers: { apikey: publishableKey, Authorization: `Bearer ${accessToken}` },
            cache: "no-store",
          });
          const value: unknown = await response.json().catch(() => null);
          if (!response.ok || typeof value !== "object" || value === null
              || !("id" in value) || typeof value.id !== "string") {
            return { data: { user: null }, error: value ?? { message: "auth_user_unavailable" } };
          }
          return { data: { user: { id: value.id } }, error: null };
        } catch {
          return { data: { user: null }, error: { message: "auth_user_unavailable" } };
        }
      },
    },
    async rpc(name, args = {}) {
      if (!allowedRPCs.has(name)) {
        return { data: null, error: { message: "creator_streak_rpc_unavailable" } };
      }
      try {
        const response = await fetch(`${baseURL}/rest/v1/rpc/${encodeURIComponent(name)}`, {
          method: "POST",
          headers,
          body: JSON.stringify(args),
          cache: "no-store",
        });
        const data: unknown = await response.json().catch(() => null);
        return response.ok
          ? { data, error: null }
          : { data: null, error: data ?? { message: "creator_streak_rpc_unavailable" } };
      } catch {
        return { data: null, error: { message: "creator_streak_rpc_unavailable" } };
      }
    },
  };
}
