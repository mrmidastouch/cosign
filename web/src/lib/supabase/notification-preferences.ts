import type { SupabaseClient } from "@supabase/supabase-js";
import type { Database } from "./database.types";

export type NotificationPreferenceRole = "creator" | "brand";
export type NotificationPreferenceCategory =
  | "campaigns" | "deals" | "payments" | "community" | "progression" | "support";
export type NotificationCategoryPreferences = Partial<
  Record<NotificationPreferenceCategory, boolean>
>;
export type NotificationPreferenceSnapshot = {
  role: NotificationPreferenceRole;
  pushEnabled: boolean;
  categories: NotificationCategoryPreferences;
  version: number;
  updatedAt: string | null;
};

export const notificationPreferenceCategories: Record<
  NotificationPreferenceRole,
  Array<{ key: NotificationPreferenceCategory; title: string; description: string }>
> = {
  creator: [
    { key: "campaigns", title: "Campaigns", description: "Brand outreach and application decisions" },
    { key: "deals", title: "Deals", description: "Contracts, messages, and deliverables" },
    { key: "payments", title: "Payments", description: "Funding, balances, and withdrawals" },
    { key: "community", title: "Community", description: "Friend and Circle activity" },
    { key: "progression", title: "Progression", description: "Rank and quest updates" },
    { key: "support", title: "Support", description: "Replies to your support tickets" },
  ],
  brand: [
    { key: "campaigns", title: "Campaigns", description: "Applicants and campaign deadlines" },
    { key: "deals", title: "Deals", description: "Contracts, messages, and deliverables" },
    { key: "payments", title: "Payments", description: "Funding and payment updates" },
    { key: "support", title: "Support", description: "Replies to your support tickets" },
  ],
};

type NotificationPreferencesDatabase = Omit<Database, "public"> & {
  public: Omit<Database["public"], "Functions"> & {
    Functions: Omit<Database["public"]["Functions"],
      "get_my_notification_preferences" | "save_my_notification_preferences"> & {
      get_my_notification_preferences: {
        Args: { p_role: NotificationPreferenceRole };
        Returns: Array<{
          push_enabled: boolean;
          category_preferences: Record<string, boolean>;
          version: number;
          updated_at: string | null;
        }>;
      };
      save_my_notification_preferences: {
        Args: {
          p_role: NotificationPreferenceRole;
          p_push_enabled: boolean;
          p_category_preferences: Record<string, boolean>;
          p_expected_version: number;
          p_request_id: string;
        };
        Returns: Array<{
          push_enabled: boolean;
          category_preferences: Record<string, boolean>;
          version: number;
          updated_at: string | null;
        }>;
      };
    };
  };
};

const uuid = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;

export function isValidNotificationCategoryPreferences(
  role: NotificationPreferenceRole,
  value: unknown,
): value is NotificationCategoryPreferences {
  if (!value || typeof value !== "object" || Array.isArray(value)) return false;
  const entries = Object.entries(value);
  const expected = notificationPreferenceCategories[role].map(({ key }) => key);
  return entries.length === expected.length
    && entries.every(([key, enabled]) => expected.includes(
      key as NotificationPreferenceCategory,
    ) && typeof enabled === "boolean")
    && expected.every((key) => Object.hasOwn(value, key));
}

export function parseNotificationPreferenceRow(
  role: NotificationPreferenceRole,
  row: unknown,
): NotificationPreferenceSnapshot {
  if (!row || typeof row !== "object" || Array.isArray(row)) {
    throw new Error("Notification preferences were not confirmed by the server.");
  }
  const value = row as Record<string, unknown>;
  if (typeof value.push_enabled !== "boolean"
      || !isValidNotificationCategoryPreferences(role, value.category_preferences)
      || !Number.isSafeInteger(value.version) || (value.version as number) < 0
      || !(value.updated_at === null || typeof value.updated_at === "string")) {
    throw new Error("Notification preferences were not confirmed by the server.");
  }
  const version = value.version as number;
  const updatedAt = value.updated_at as string | null;
  if ((version === 0 && updatedAt !== null)
      || (version > 0 && (updatedAt === null || !Number.isFinite(Date.parse(updatedAt))))) {
    throw new Error("Notification preference version was not confirmed by the server.");
  }
  return {
    role,
    pushEnabled: value.push_enabled,
    categories: value.category_preferences,
    version,
    updatedAt,
  };
}

function parseSingleResult(
  role: NotificationPreferenceRole,
  data: unknown,
): NotificationPreferenceSnapshot {
  if (!Array.isArray(data) || data.length !== 1) {
    throw new Error("Notification preferences were not confirmed by the server.");
  }
  return parseNotificationPreferenceRow(role, data[0]);
}

async function requireSignedIn(client: SupabaseClient<Database>): Promise<void> {
  const { data, error } = await client.auth.getUser();
  if (error) throw error;
  if (!data.user) throw new Error("Sign in to manage notification preferences.");
}

export async function loadMyNotificationPreferences(
  client: SupabaseClient<Database>, role: NotificationPreferenceRole,
): Promise<NotificationPreferenceSnapshot> {
  await requireSignedIn(client);
  const scoped = client as unknown as SupabaseClient<NotificationPreferencesDatabase>;
  const { data, error } = await scoped.rpc("get_my_notification_preferences", {
    p_role: role,
  });
  if (error) throw error;
  return parseSingleResult(role, data);
}

export async function saveMyNotificationPreferences(
  client: SupabaseClient<Database>, input: {
    role: NotificationPreferenceRole;
    pushEnabled: boolean;
    categories: NotificationCategoryPreferences;
    expectedVersion: number;
    requestId: string;
  },
): Promise<NotificationPreferenceSnapshot> {
  if (typeof input.pushEnabled !== "boolean"
      || !isValidNotificationCategoryPreferences(input.role, input.categories)
      || !Number.isSafeInteger(input.expectedVersion) || input.expectedVersion < 0
      || !uuid.test(input.requestId)) {
    throw new Error("Invalid notification preference update.");
  }
  await requireSignedIn(client);
  const scoped = client as unknown as SupabaseClient<NotificationPreferencesDatabase>;
  const { data, error } = await scoped.rpc("save_my_notification_preferences", {
    p_role: input.role,
    p_push_enabled: input.pushEnabled,
    p_category_preferences: input.categories as Record<string, boolean>,
    p_expected_version: input.expectedVersion,
    p_request_id: input.requestId.toLowerCase(),
  });
  if (error) throw error;
  return parseSingleResult(input.role, data);
}
