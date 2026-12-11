import type { SupabaseClient } from "@supabase/supabase-js";
import type { Database, Json } from "./database.types";

type ReferralConfigurationDatabase = Omit<Database, "public"> & {
  public: Omit<Database["public"], "Functions"> & {
    Functions: Omit<Database["public"]["Functions"],
      "get_staff_referral_program_configuration" | "set_staff_referral_program_configuration"> & {
      get_staff_referral_program_configuration: { Args: Record<string, never>; Returns: Json };
      set_staff_referral_program_configuration: {
        Args: {
          p_expected_version: number;
          p_program_enabled: boolean;
          p_launch_at: string | null;
          p_refund_dispute_window_days: number | null;
          p_change_note: string;
          p_confirmation: string;
          p_request_id: string;
        };
        Returns: Json;
      };
    };
  };
};

export type StaffReferralProgramConfiguration = {
  configurationVersion: number;
  programEnabled: boolean;
  launchAt: string | null;
  refundDisputeWindowDays: number | null;
  subscriptionRewardsEnabled: false;
  hasEverBeenEnabled: boolean;
  updatedAt: string;
  changed?: boolean;
};

export type StaffReferralProgramChange = {
  expectedVersion: number;
  programEnabled: boolean;
  launchAt: string | null;
  refundDisputeWindowDays: number | null;
  changeNote: string;
  confirmation: string;
  requestId: string;
};

function isRecord(value: unknown): value is Record<string, unknown> {
  return !!value && typeof value === "object" && !Array.isArray(value);
}

function isTimestamp(value: unknown): value is string {
  return typeof value === "string" && Number.isFinite(Date.parse(value));
}

function parseConfiguration(value: unknown): StaffReferralProgramConfiguration | null {
  if (!isRecord(value)) return null;
  const version = value.configuration_version;
  const days = value.refund_dispute_window_days;
  if (!Number.isSafeInteger(version) || (version as number) < 1
      || typeof value.program_enabled !== "boolean"
      || (value.launch_at !== null && !isTimestamp(value.launch_at))
      || (days !== null && (!Number.isSafeInteger(days) || (days as number) < 1 || (days as number) > 365))
      || value.subscription_rewards_enabled !== false
      || typeof value.has_ever_been_enabled !== "boolean"
      || !isTimestamp(value.updated_at)
      || (value.program_enabled && (!value.launch_at || days === null))
      || (value.program_enabled && !value.has_ever_been_enabled)) return null;
  return {
    configurationVersion: version as number,
    programEnabled: value.program_enabled,
    launchAt: value.launch_at as string | null,
    refundDisputeWindowDays: days as number | null,
    subscriptionRewardsEnabled: false,
    hasEverBeenEnabled: value.has_ever_been_enabled,
    updatedAt: value.updated_at,
    ...(typeof value.changed === "boolean" ? { changed: value.changed } : {}),
  };
}

export class StaffReferralProgramConfigurationError extends Error {
  readonly operation: "denied" | "stale" | "retryable";

  constructor(operation: "denied" | "stale" | "retryable") {
    super("Referral program settings could not be loaded or saved.");
    this.name = "StaffReferralProgramConfigurationError";
    this.operation = operation;
  }
}

function referralClient(client: SupabaseClient<Database>): SupabaseClient<ReferralConfigurationDatabase> {
  return client as unknown as SupabaseClient<ReferralConfigurationDatabase>;
}

function operationForError(code: string | undefined): StaffReferralProgramConfigurationError["operation"] {
  if (code === "42501") return "denied";
  if (code === "40001") return "stale";
  return "retryable";
}

export async function getStaffReferralProgramConfiguration(
  client: SupabaseClient<Database>,
): Promise<StaffReferralProgramConfiguration> {
  const { data, error } = await referralClient(client).rpc("get_staff_referral_program_configuration");
  if (error) throw new StaffReferralProgramConfigurationError(operationForError(error.code));
  const configuration = parseConfiguration(data);
  if (!configuration) throw new StaffReferralProgramConfigurationError("retryable");
  return configuration;
}

export async function setStaffReferralProgramConfiguration(
  client: SupabaseClient<Database>,
  change: StaffReferralProgramChange,
): Promise<StaffReferralProgramConfiguration> {
  const { data, error } = await referralClient(client).rpc("set_staff_referral_program_configuration", {
    p_expected_version: change.expectedVersion,
    p_program_enabled: change.programEnabled,
    p_launch_at: change.launchAt,
    p_refund_dispute_window_days: change.refundDisputeWindowDays,
    p_change_note: change.changeNote,
    p_confirmation: change.confirmation,
    p_request_id: change.requestId,
  });
  if (error) throw new StaffReferralProgramConfigurationError(operationForError(error.code));
  const configuration = parseConfiguration(data);
  if (!configuration) throw new StaffReferralProgramConfigurationError("retryable");
  return configuration;
}
