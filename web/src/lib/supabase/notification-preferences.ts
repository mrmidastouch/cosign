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
  emailEnabled: boolean;
  categories: NotificationCategoryPreferences;
  version: number;
  updatedAt: string | null;
};
export type NotificationPreferenceSave = {
  role: NotificationPreferenceRole;
  pushEnabled: boolean;
  emailEnabled: boolean;
  categories: NotificationCategoryPreferences;
  expectedVersion: number;
  requestId: string;
  legacyChange: "email" | "other" | "both";
};

export class CombinedNotificationSaveUnavailable extends Error {
  constructor() {
    super("Save email and the other preferences separately until this environment is updated.");
    this.name = "CombinedNotificationSaveUnavailable";
  }
}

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
      | "get_my_notification_preferences"
      | "save_my_notification_preferences"
      | "save_my_notification_email_preference"
      | "save_my_notification_preferences_for_owner"
      | "save_my_notification_email_preference_for_owner"
      | "get_my_notification_settings"
      | "save_my_notification_settings_for_owner"> & {
      get_my_notification_settings: {
        Args: { p_role: NotificationPreferenceRole };
        Returns: NotificationSettingsRow[];
      };
      save_my_notification_settings_for_owner: {
        Args: {
          p_expected_user_id: string;
          p_role: NotificationPreferenceRole;
          p_push_enabled: boolean;
          p_email_enabled: boolean;
          p_category_preferences: Record<string, boolean>;
          p_expected_version: number;
          p_request_id: string;
        };
        Returns: NotificationSettingsRow[];
      };
      get_my_notification_preferences: {
        Args: { p_role: NotificationPreferenceRole };
        Returns: Array<{
          push_enabled: boolean;
          category_preferences: Record<string, boolean>;
          version: number;
          updated_at: string | null;
        }>;
      };
      save_my_notification_preferences_for_owner: {
        Args: {
          p_expected_user_id: string;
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
      get_my_notification_email_preference: {
        Args: { p_role: NotificationPreferenceRole };
        Returns: Array<{
          email_enabled: boolean;
          version: number;
          updated_at: string | null;
        }>;
      };
      save_my_notification_email_preference_for_owner: {
        Args: {
          p_expected_user_id: string;
          p_role: NotificationPreferenceRole;
          p_email_enabled: boolean;
          p_expected_version: number;
          p_request_id: string;
        };
        Returns: Array<{
          email_enabled: boolean;
          version: number;
          updated_at: string | null;
        }>;
      };
    };
  };
};

type NotificationSettingsRow = {
  push_enabled: boolean;
  email_enabled: boolean;
  category_preferences: Record<string, boolean>;
  version: number;
  updated_at: string | null;
};

const uuid = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;

export function isValidNotificationCategoryPreferences(
  role: NotificationPreferenceRole,
  value: unknown,
): value is NotificationCategoryPreferences {
  if (!value || typeof value !== "object" || Array.isArray(value)) return false;
  const entries = Object.entries(value);
  const expected = notificationPreferenceCategories[role]?.map(({ key }) => key);
  return !!expected && entries.length === expected.length
    && entries.every(([key, enabled]) => expected.includes(
      key as NotificationPreferenceCategory,
    ) && typeof enabled === "boolean")
    && expected.every((key) => Object.hasOwn(value, key));
}

export function parseNotificationPreferenceRow(
  role: NotificationPreferenceRole,
  row: unknown,
  emailEnabled = false,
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
    emailEnabled,
    categories: value.category_preferences,
    version,
    updatedAt,
  };
}

function parseEmailPreferenceRow(data: unknown): {
  emailEnabled: boolean;
  version: number;
  updatedAt: string | null;
} {
  if (!Array.isArray(data) || data.length !== 1 || !data[0]
      || typeof data[0] !== "object" || Array.isArray(data[0])) {
    throw new Error("Email notification preferences were not confirmed by the server.");
  }
  const row = data[0] as Record<string, unknown>;
  if (typeof row.email_enabled !== "boolean"
      || !Number.isSafeInteger(row.version) || (row.version as number) < 0
      || !(row.updated_at === null || typeof row.updated_at === "string")) {
    throw new Error("Email notification preferences were not confirmed by the server.");
  }
  const version = row.version as number;
  const updatedAt = row.updated_at as string | null;
  if ((version === 0 && updatedAt !== null)
      || (version > 0 && (updatedAt === null || !Number.isFinite(Date.parse(updatedAt))))) {
    throw new Error("Email notification preference version was not confirmed by the server.");
  }
  return { emailEnabled: row.email_enabled, version, updatedAt };
}

function parseSettingsResult(role: NotificationPreferenceRole, data: unknown): NotificationPreferenceSnapshot {
  if (!Array.isArray(data) || data.length !== 1 || typeof data[0]?.email_enabled !== "boolean") {
    throw new Error("Notification preferences were not confirmed by the server.");
  }
  return parseNotificationPreferenceRow(role, data[0], data[0].email_enabled);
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

async function requireSignedIn(client: SupabaseClient<Database>): Promise<string> {
  const { data, error } = await client.auth.getUser();
  if (error) throw error;
  if (!data.user) throw new Error("Sign in to manage notification preferences.");
  return data.user.id;
}

function requireOwnerId(userId: string): string {
  if (!uuid.test(userId)) throw new Error("Notification preference session owner changed.");
  return userId;
}

export async function loadMyNotificationPreferences(
  client: SupabaseClient<Database>, role: NotificationPreferenceRole,
): Promise<NotificationPreferenceSnapshot> {
  const expectedUserID = await requireSignedIn(client);
  return loadNotificationPreferencesForOwner(client, role, expectedUserID);
}

export async function loadNotificationPreferencesForOwner(
  client: SupabaseClient<Database>, role: NotificationPreferenceRole, expectedUserID: string,
): Promise<NotificationPreferenceSnapshot> {
  requireOwnerId(expectedUserID);
  const scoped = client as unknown as SupabaseClient<NotificationPreferencesDatabase>;
  const combined = await scoped.rpc("get_my_notification_settings", { p_role: role });
  if (!combined.error) return parseSettingsResult(role, combined.data);
  if (combined.error.code !== "PGRST202") throw combined.error;

  const [pushResult, emailResult] = await Promise.all([
    scoped.rpc("get_my_notification_preferences", { p_role: role }),
    scoped.rpc("get_my_notification_email_preference", { p_role: role }),
  ]);
  if (pushResult.error) throw pushResult.error;
  if (emailResult.error) throw emailResult.error;
  const push = parseSingleResult(role, pushResult.data);
  const email = parseEmailPreferenceRow(emailResult.data);
  if (push.version !== email.version || push.updatedAt !== email.updatedAt) {
    throw new Error("Notification preference channels returned inconsistent versions.");
  }
  return { ...push, emailEnabled: email.emailEnabled };
}

export async function saveMyNotificationPreferences(
  client: SupabaseClient<Database>, input: NotificationPreferenceSave,
): Promise<NotificationPreferenceSnapshot> {
  const expectedUserID = await requireSignedIn(client);
  return saveNotificationPreferencesForOwner(client, input, expectedUserID);
}

export async function saveNotificationPreferencesForOwner(
  client: SupabaseClient<Database>, input: NotificationPreferenceSave, expectedUserID: string,
): Promise<NotificationPreferenceSnapshot> {
  if (typeof input.pushEnabled !== "boolean" || typeof input.emailEnabled !== "boolean"
      || !isValidNotificationCategoryPreferences(input.role, input.categories)
      || !Number.isSafeInteger(input.expectedVersion) || input.expectedVersion < 0
      || !uuid.test(input.requestId) || !["email", "other", "both"].includes(input.legacyChange)) {
    throw new Error("Invalid notification preference update.");
  }
  requireOwnerId(expectedUserID);
  const scoped = client as unknown as SupabaseClient<NotificationPreferencesDatabase>;
  const request = {
    p_expected_user_id: expectedUserID,
    p_role: input.role,
    p_expected_version: input.expectedVersion,
    p_request_id: input.requestId.toLowerCase(),
  };
  const otherFields = {
    p_push_enabled: input.pushEnabled,
    p_category_preferences: input.categories as Record<string, boolean>,
  };
  const combined = await scoped.rpc("save_my_notification_settings_for_owner", {
    ...request, ...otherFields, p_email_enabled: input.emailEnabled,
  });
  if (!combined.error) return parseSettingsResult(input.role, combined.data);
  if (combined.error.code !== "PGRST202") throw combined.error;

  // Each legacy operation is atomic by itself. A combined intent needs the
  // transactional RPC so losing a request cannot save only one channel.
  if (input.legacyChange === "both") throw new CombinedNotificationSaveUnavailable();
  if (input.legacyChange === "email") {
    const result = await scoped.rpc("save_my_notification_email_preference_for_owner", {
      ...request, p_email_enabled: input.emailEnabled,
    });
    if (result.error) throw result.error;
    parseEmailPreferenceRow(result.data);
  } else {
    const result = await scoped.rpc("save_my_notification_preferences_for_owner", { ...request, ...otherFields });
    if (result.error) throw result.error;
    parseSingleResult(input.role, result.data);
  }
  return loadNotificationPreferencesForOwner(client, input.role, expectedUserID);
}
