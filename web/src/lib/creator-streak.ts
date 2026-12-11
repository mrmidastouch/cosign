import {
  createCreatorStreakOwnerClient,
  type CreatorStreakOwnerClient,
  type CreatorStreakOwnerRpcName,
} from "./supabase/creator-streak-owner-client.ts";

export type CreatorTimeZonePreference = {
  time_zone: string;
  is_initialized: boolean;
};

export type CreatorStreakSnapshot = {
  local_date: string;
  time_zone: string;
  streak_days: number;
  longest_streak_days: number;
  checkins_this_week: number;
  daily_credits_awarded: number;
  weekly_bonus_credits_awarded: number;
};

type CreatorStreakRpcName = CreatorStreakOwnerRpcName;

type CreatorStreakSessionClient = {
  auth: {
    getUser: () => PromiseLike<{
      data: { user: { id: string } | null };
      error: unknown | null;
    }>;
    getSession: () => PromiseLike<{
      data: { session: { access_token: string; user: { id: string } } | null };
      error: unknown | null;
    }>;
  };
};

type CreatorStreakRpcClient = CreatorStreakOwnerClient;

type CreatorStreakFullClient = CreatorStreakSessionClient & {
  auth: CreatorStreakSessionClient["auth"] & CreatorStreakRpcClient["auth"];
  rpc: (name: CreatorStreakRpcName, args?: Record<string, string>) => PromiseLike<{
    data: unknown;
    error: unknown | null;
  }>;
};

function record(value: unknown): Record<string, unknown> | null {
  return typeof value === "object" && value !== null && !Array.isArray(value)
    ? value as Record<string, unknown>
    : null;
}

function count(value: unknown): number | null {
  return typeof value === "number" && Number.isSafeInteger(value) && value >= 0
    ? value
    : null;
}

function validIanaTimeZone(value: unknown): value is string {
  if (typeof value !== "string" || !value || value.trim() !== value) return false;
  try {
    new Intl.DateTimeFormat("en-US", { timeZone: value });
    return true;
  } catch {
    return false;
  }
}

function validDate(value: unknown): value is string {
  if (typeof value !== "string" || !/^\d{4}-\d{2}-\d{2}$/.test(value)) return false;
  const parsed = new Date(`${value}T00:00:00.000Z`);
  return Number.isFinite(parsed.getTime()) && parsed.toISOString().slice(0, 10) === value;
}

export function parseCreatorTimeZonePreference(value: unknown): CreatorTimeZonePreference | null {
  if (!Array.isArray(value) || value.length !== 1) return null;
  const row = record(value[0]);
  if (!row || !validIanaTimeZone(row.time_zone) || typeof row.is_initialized !== "boolean") return null;
  return { time_zone: row.time_zone, is_initialized: row.is_initialized };
}

export function parseCreatorStreakSnapshot(value: unknown): CreatorStreakSnapshot | null {
  if (!Array.isArray(value) || value.length !== 1) return null;
  const row = record(value[0]);
  if (!row || !validDate(row.local_date) || !validIanaTimeZone(row.time_zone)) return null;

  const streakDays = count(row.streak_days);
  const longestStreakDays = count(row.longest_streak_days);
  const checkinsThisWeek = count(row.checkins_this_week);
  const dailyCreditsAwarded = count(row.daily_credits_awarded);
  const weeklyBonusCreditsAwarded = count(row.weekly_bonus_credits_awarded);
  if (streakDays === null || streakDays < 1 || longestStreakDays === null
      || longestStreakDays < streakDays || checkinsThisWeek === null
      || checkinsThisWeek < 1 || checkinsThisWeek > 7
      || dailyCreditsAwarded === null || dailyCreditsAwarded > 10_000
      || weeklyBonusCreditsAwarded === null || weeklyBonusCreditsAwarded > 10_000
      || (weeklyBonusCreditsAwarded > 0 && streakDays % 7 !== 0)) return null;

  return {
    local_date: row.local_date,
    time_zone: row.time_zone,
    streak_days: streakDays,
    longest_streak_days: longestStreakDays,
    checkins_this_week: checkinsThisWeek,
    daily_credits_awarded: dailyCreditsAwarded,
    weekly_bonus_credits_awarded: weeklyBonusCreditsAwarded,
  };
}

function rpcClient(client: unknown): CreatorStreakRpcClient {
  return client as CreatorStreakRpcClient;
}

async function assertExpectedCreator(client: unknown, expectedUserId: string): Promise<void> {
  if (!/^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i.test(expectedUserId)) {
    throw new Error("creator_streak_owner_mismatch");
  }
  const { data, error } = await rpcClient(client).auth.getUser();
  if (error || data.user?.id.toLowerCase() !== expectedUserId.toLowerCase()) {
    throw new Error("creator_streak_owner_mismatch");
  }
}

export async function captureCreatorStreakAccessToken(
  client: unknown, expectedUserId: string,
): Promise<string> {
  if (!/^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i.test(expectedUserId)) {
    throw new Error("creator_streak_owner_mismatch");
  }
  const auth = (client as CreatorStreakFullClient).auth;
  const verified = await auth.getUser();
  if (verified.error || verified.data.user?.id.toLowerCase() !== expectedUserId.toLowerCase()) {
    throw new Error("creator_streak_owner_mismatch");
  }
  if (!auth.getSession) throw new Error("creator_streak_owner_mismatch");
  const { data, error } = await auth.getSession();
  if (error || data.session?.user.id.toLowerCase() !== expectedUserId.toLowerCase()
      || !data.session.access_token) {
    throw new Error("creator_streak_owner_mismatch");
  }
  return data.session.access_token;
}

export function browserIanaTimeZone(): string {
  const timeZone = typeof Intl !== "undefined"
    ? Intl.DateTimeFormat().resolvedOptions().timeZone
    : null;
  if (!validIanaTimeZone(timeZone)) throw new Error("browser_time_zone_unavailable");
  return timeZone;
}

export async function resolveMyCreatorTimeZone(
  client: unknown,
  initialTimeZone = browserIanaTimeZone(),
): Promise<CreatorTimeZonePreference> {
  if (!validIanaTimeZone(initialTimeZone)) throw new Error("creator_time_zone_invalid");
  const { data, error } = await rpcClient(client).rpc("resolve_my_creator_time_zone", {
    p_initial_time_zone: initialTimeZone,
  });
  if (error) throw new Error("creator_time_zone_unavailable");
  const preference = parseCreatorTimeZonePreference(data);
  if (!preference?.is_initialized) throw new Error("creator_time_zone_unavailable");
  return preference;
}

export async function setMyCreatorTimeZone(client: unknown, timeZone: string): Promise<CreatorTimeZonePreference> {
  if (!validIanaTimeZone(timeZone)) throw new Error("creator_time_zone_invalid");
  const { data, error } = await rpcClient(client).rpc("set_my_creator_time_zone", {
    p_time_zone: timeZone,
  });
  if (error) {
    const detail = record(error);
    const code = typeof detail?.message === "string" ? detail.message : detail?.code;
    if (typeof code === "string" && [
      "creator_time_zone_change_wait", "creator_time_zone_change_date_wait",
    ].includes(code)) throw new Error(code);
    throw new Error("creator_time_zone_save_failed");
  }
  const preference = parseCreatorTimeZonePreference(data);
  if (!preference) throw new Error("creator_time_zone_save_failed");
  return preference;
}

export async function claimMyCreatorStreakCheckIn(
  client: unknown,
  expectedUserId: string,
  createOwnerClient: (accessToken: string) => unknown = createCreatorStreakOwnerClient,
): Promise<CreatorStreakSnapshot> {
  const accessToken = await captureCreatorStreakAccessToken(client, expectedUserId);
  const ownerClient = createOwnerClient(accessToken);
  // The same owner-pinned client resolves the zone and claims the check-in.
  // The browser's detected zone is only used to initialize the saved preference.
  await resolveMyCreatorTimeZone(ownerClient);
  await assertExpectedCreator(client, expectedUserId);
  const { data, error } = await rpcClient(ownerClient).rpc("check_in_creator_streak");
  if (error) throw new Error("creator_streak_check_in_failed");
  const snapshot = parseCreatorStreakSnapshot(data);
  if (!snapshot) throw new Error("creator_streak_check_in_failed");
  await assertExpectedCreator(client, expectedUserId);
  return snapshot;
}

export function creatorTimeZoneOptions(current: string, detected: string): string[] {
  let supported: string[] = [];
  try {
    if (typeof Intl.supportedValuesOf === "function") supported = Intl.supportedValuesOf("timeZone");
  } catch { /* Keep the saved and detected zones available in older browsers. */ }
  return [...new Set([...supported, current, detected, "Etc/UTC"])]
    .filter(validIanaTimeZone)
    .sort((left, right) => left.localeCompare(right));
}
