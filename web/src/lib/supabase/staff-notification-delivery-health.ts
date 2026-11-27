import type { SupabaseClient } from "@supabase/supabase-js";
import type { Database, Json } from "./database.types";

const states = ["queued", "sending", "delivered", "failed", "suppressed"] as const;
const errors = [
  "provider_rejected", "provider_unavailable", "network_error", "rate_limited",
  "timeout", "invalid_address", "unknown", "preference_disabled", "access_revoked",
  "email_unconfirmed", "attempt_limit",
] as const;

type Counts<T extends readonly string[]> = Record<T[number], number>;
export type StaffDeliveryChannelHealth = {
  states: Counts<typeof states>;
  errors: Counts<typeof errors>;
};
export type StaffNotificationDeliveryHealth = {
  generatedAt: string;
  windowStart: string;
  windowDays: 7;
  channels: { email: StaffDeliveryChannelHealth; push: StaffDeliveryChannelHealth };
  attention: { overdueQueued: number; expiredSendingLeases: number };
};

type DeliveryHealthDatabase = Omit<Database, "public"> & {
  public: Omit<Database["public"], "Functions"> & {
    Functions: Omit<Database["public"]["Functions"], "get_staff_notification_delivery_health"> & {
      get_staff_notification_delivery_health: { Args: Record<string, never>; Returns: Json };
    };
  };
};

function deliveryHealthClient(client: SupabaseClient<Database>): SupabaseClient<DeliveryHealthDatabase> {
  return client as unknown as SupabaseClient<DeliveryHealthDatabase>;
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

function channelHealth(value: unknown): StaffDeliveryChannelHealth | null {
  if (!record(value) || Object.keys(value).length !== 2) return null;
  const stateCounts = counts(value.states, states);
  const errorCounts = counts(value.errors, errors);
  return stateCounts && errorCounts ? { states: stateCounts, errors: errorCounts } : null;
}

function parseHealth(value: unknown): StaffNotificationDeliveryHealth | null {
  if (!record(value) || Object.keys(value).length !== 5
      || !timestamp(value.generated_at) || !timestamp(value.window_start)
      || value.window_days !== 7 || !record(value.channels) || Object.keys(value.channels).length !== 2
      || !record(value.attention) || Object.keys(value.attention).length !== 2) return null;
  const email = channelHealth(value.channels.email);
  const push = channelHealth(value.channels.push);
  if (!email || !push || !count(value.attention.overdue_queued)
      || !count(value.attention.expired_sending_leases)) return null;
  return {
    generatedAt: value.generated_at,
    windowStart: value.window_start,
    windowDays: 7,
    channels: { email, push },
    attention: {
      overdueQueued: value.attention.overdue_queued,
      expiredSendingLeases: value.attention.expired_sending_leases,
    },
  };
}

export class StaffNotificationDeliveryHealthError extends Error {
  readonly operation: "denied" | "retryable";

  constructor(operation: "denied" | "retryable") {
    super("Notification delivery health is unavailable to this staff account.");
    this.name = "StaffNotificationDeliveryHealthError";
    this.operation = operation;
  }
}

export async function getStaffNotificationDeliveryHealth(
  client: SupabaseClient<Database>,
): Promise<StaffNotificationDeliveryHealth> {
  const { data, error } = await deliveryHealthClient(client).rpc("get_staff_notification_delivery_health");
  if (error) {
    throw new StaffNotificationDeliveryHealthError(error.code === "42501" ? "denied" : "retryable");
  }
  const parsed = parseHealth(data);
  if (!parsed) throw new StaffNotificationDeliveryHealthError("retryable");
  return parsed;
}

