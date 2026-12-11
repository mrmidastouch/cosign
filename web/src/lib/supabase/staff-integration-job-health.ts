import type { SupabaseClient } from "@supabase/supabase-js";
import type { Database, Json } from "./database.types";

const oauthStates = ["pending", "processing", "completed", "failed", "cancelled"] as const;
const oauthErrors = [
  "provider_denied", "token_exchange_failed", "identity_verification_failed",
  "identity_unavailable", "scope_unavailable", "connection_store_failed", "unknown",
] as const;
const syncStates = ["never_synced", "syncing", "ready", "unavailable"] as const;
const syncErrors = ["provider_unavailable", "permission_revoked", "token_expired", "provider_error", "unknown"] as const;
const providers = ["tiktok", "instagram", "youtube"] as const;

type Counts<T extends readonly string[]> = Record<T[number], number>;
type OAuthHealth = {
  states: Counts<typeof oauthStates>;
  errors: Counts<typeof oauthErrors>;
  attention: { expiredPending: number; staleProcessing: number };
};
type SyncHealth = {
  states: Counts<typeof syncStates>;
  errors: Counts<typeof syncErrors>;
  staleSyncing: number;
};
export type StaffIntegrationJobHealth = {
  generatedAt: string;
  windowStart: string;
  windowDays: 7;
  providers: Record<(typeof providers)[number], { oauth: OAuthHealth; sync: SyncHealth }>;
};

type IntegrationHealthDatabase = Omit<Database, "public"> & {
  public: Omit<Database["public"], "Functions"> & {
    Functions: Omit<Database["public"]["Functions"], "get_staff_integration_job_health"> & {
      get_staff_integration_job_health: { Args: Record<string, never>; Returns: Json };
    };
  };
};

function integrationHealthClient(client: SupabaseClient<Database>): SupabaseClient<IntegrationHealthDatabase> {
  return client as unknown as SupabaseClient<IntegrationHealthDatabase>;
}

function record(value: unknown): value is Record<string, unknown> {
  return !!value && typeof value === "object" && !Array.isArray(value);
}

function count(value: unknown): value is number {
  return typeof value === "number" && Number.isSafeInteger(value) && value >= 0;
}

function timestamp(value: unknown): value is string {
  return typeof value === "string" && Number.isFinite(Date.parse(value));
}

function counts<const Keys extends readonly string[]>(value: unknown, keys: Keys): Counts<Keys> | null {
  if (!record(value) || Object.keys(value).length !== keys.length) return null;
  const result = {} as Counts<Keys>;
  for (const key of keys) {
    if (!count(value[key])) return null;
    result[key as Keys[number]] = value[key] as number;
  }
  return result;
}

function parseOAuth(value: unknown): OAuthHealth | null {
  if (!record(value) || Object.keys(value).length !== 3 || !record(value.attention)
      || Object.keys(value.attention).length !== 2) return null;
  const states = counts(value.states, oauthStates);
  const errors = counts(value.errors, oauthErrors);
  if (!states || !errors || !count(value.attention.expired_pending)
      || !count(value.attention.stale_processing)) return null;
  return {
    states,
    errors,
    attention: {
      expiredPending: value.attention.expired_pending,
      staleProcessing: value.attention.stale_processing,
    },
  };
}

function parseSync(value: unknown): SyncHealth | null {
  if (!record(value) || Object.keys(value).length !== 3) return null;
  const states = counts(value.states, syncStates);
  const errors = counts(value.errors, syncErrors);
  if (!states || !errors || !count(value.stale_syncing)) return null;
  return { states, errors, staleSyncing: value.stale_syncing };
}

function parseProvider(value: unknown): { oauth: OAuthHealth; sync: SyncHealth } | null {
  if (!record(value) || Object.keys(value).length !== 2) return null;
  const oauth = parseOAuth(value.oauth);
  const sync = parseSync(value.sync);
  return oauth && sync ? { oauth, sync } : null;
}

function parseHealth(value: unknown): StaffIntegrationJobHealth | null {
  if (!record(value) || Object.keys(value).length !== 4
      || !timestamp(value.generated_at) || !timestamp(value.window_start)
      || value.window_days !== 7 || !record(value.providers)
      || Object.keys(value.providers).length !== providers.length) return null;
  const parsedProviders = {} as StaffIntegrationJobHealth["providers"];
  for (const provider of providers) {
    const result = parseProvider(value.providers[provider]);
    if (!result) return null;
    parsedProviders[provider] = result;
  }
  return {
    generatedAt: value.generated_at,
    windowStart: value.window_start,
    windowDays: 7,
    providers: parsedProviders,
  };
}

export class StaffIntegrationJobHealthError extends Error {
  readonly operation: "denied" | "retryable";

  constructor(operation: "denied" | "retryable") {
    super("Integration and job health is unavailable to this staff account.");
    this.name = "StaffIntegrationJobHealthError";
    this.operation = operation;
  }
}

export async function getStaffIntegrationJobHealth(
  client: SupabaseClient<Database>,
): Promise<StaffIntegrationJobHealth> {
  const { data, error } = await integrationHealthClient(client).rpc("get_staff_integration_job_health");
  if (error) {
    throw new StaffIntegrationJobHealthError(error.code === "42501" ? "denied" : "retryable");
  }
  const parsed = parseHealth(data);
  if (!parsed) throw new StaffIntegrationJobHealthError("retryable");
  return parsed;
}
