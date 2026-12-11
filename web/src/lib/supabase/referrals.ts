import type { SupabaseClient } from "@supabase/supabase-js";
import type { Database, Json } from "./database.types";
import { OwnerSessionMismatchError, runWithOwnerAccess } from "./owner-access.ts";

export type ReferralSummary = {
  signups: number;
  qualified: number;
  pending: Record<string, number>;
  available: Record<string, number>;
  claimed: Record<string, number>;
  balance: Record<string, number>;
};

export type ReferralInvite = {
  id: string;
  display_name: string;
  role: "creator" | "brand" | null;
  status: "signed_up" | "qualified";
  attributed_at: string;
  qualified_at: string | null;
};

export type ReferralReward = {
  id: string;
  type: string;
  currency: string;
  amount_minor: number;
  reversed_amount_minor?: number;
  net_amount_minor?: number;
  status: "pending" | "available" | "claimed" | "reversed";
  eligible_at: string;
  created_at: string;
};

export type ReferralDashboard = {
  code: string;
  program_enabled: boolean;
  referral_access_enabled: boolean;
  launch_at: string | null;
  refund_dispute_window_days: number | null;
  subscription_rewards_enabled: boolean;
  summary: ReferralSummary;
  rewards: ReferralReward[];
  referrals: ReferralInvite[];
};

export type ReferralClaim = { claim_id: string; amount_minor: number; currency_code: string };

export type ReferralErrorKind = "owner_changed" | "unavailable" | "invalid_response" | "claim_unconfirmed";

export class ReferralServiceError extends Error {
  readonly kind: ReferralErrorKind;
  constructor(kind: ReferralErrorKind) {
    super(kind === "owner_changed"
      ? "Your sign-in changed. Sign in again to view referrals."
      : kind === "claim_unconfirmed"
        ? "The claim could not be confirmed. Try again to check the same claim."
      : kind === "invalid_response"
        ? "The referral dashboard returned information Cosign couldn’t confirm. Try again."
        : "Referrals couldn’t load right now. Check your connection and try again.");
    this.name = "ReferralServiceError";
    this.kind = kind;
  }
}

type ReferralDatabase = Omit<Database, "public"> & {
  public: Omit<Database["public"], "Functions"> & {
    Functions: Omit<Database["public"]["Functions"], "get_referral_dashboard" | "claim_referral_rewards"> & {
      get_referral_dashboard: { Args: never; Returns: Json };
      claim_referral_rewards: {
        Args: { p_request_id: string; p_currency_code: string };
        Returns: ReferralClaim[];
      };
    };
  };
};

const uuidPattern = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;

async function withReferralDeadline<T>(
  request: (isExpired: () => boolean) => Promise<T>, timeoutMs: number, kind: ReferralErrorKind,
): Promise<T> {
  let expired = false;
  let timer: ReturnType<typeof setTimeout> | undefined;
  try {
    return await Promise.race([
      request(() => expired),
      new Promise<never>((_, reject) => {
        timer = setTimeout(() => {
          expired = true;
          reject(new ReferralServiceError(kind));
        }, timeoutMs);
      }),
    ]);
  } finally {
    if (timer !== undefined) clearTimeout(timer);
  }
}
const rewardTypes = new Set([
  "transaction_commission", "creator_earnings_100", "creator_earnings_1000",
  "creator_earnings_5000", "brand_first_paid_campaign", "brand_creator_payouts_10000",
  "creator_subscription_share", "brand_subscription_share", "subscription_month_6", "subscription_month_12",
]);

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

function validTimestamp(value: unknown): value is string {
  return typeof value === "string" && Number.isFinite(Date.parse(value));
}

function validAmountMap(value: unknown, allowNegative = false): value is Record<string, number> {
  return isRecord(value) && Object.entries(value).length <= 20 && Object.entries(value).every(([currency, amount]) =>
    /^[A-Z]{3}$/.test(currency) && typeof amount === "number" && Number.isSafeInteger(amount) &&
    (allowNegative ? Math.abs(amount) <= Number.MAX_SAFE_INTEGER : amount >= 0));
}

function parseDashboard(value: Json): ReferralDashboard | null {
  if (!isRecord(value) || !isRecord(value.summary) || !Array.isArray(value.rewards) || !Array.isArray(value.referrals)) return null;
  const summary = value.summary;
  if (typeof value.code !== "string" || !/^[A-Z0-9]{10}$/.test(value.code) ||
      typeof value.program_enabled !== "boolean" || typeof value.referral_access_enabled !== "boolean" ||
      (value.referral_access_enabled && !value.program_enabled) ||
      !(value.launch_at === null || validTimestamp(value.launch_at)) ||
      !(value.refund_dispute_window_days === null || (Number.isInteger(value.refund_dispute_window_days) && Number(value.refund_dispute_window_days) >= 1 && Number(value.refund_dispute_window_days) <= 365)) ||
      typeof value.subscription_rewards_enabled !== "boolean" ||
      !Number.isSafeInteger(summary.signups) || Number(summary.signups) < 0 ||
      !Number.isSafeInteger(summary.qualified) || Number(summary.qualified) < 0 || Number(summary.qualified) > Number(summary.signups) ||
      !validAmountMap(summary.pending) || !validAmountMap(summary.available) ||
      !validAmountMap(summary.claimed) || !validAmountMap(summary.balance, true) ||
      value.rewards.length > 30 || value.referrals.length > 50) return null;

  const rewards: ReferralReward[] = [];
  for (const row of value.rewards) {
    if (!isRecord(row) || typeof row.id !== "string" || !uuidPattern.test(row.id) ||
        typeof row.type !== "string" || !rewardTypes.has(row.type) ||
        typeof row.currency !== "string" || !/^[A-Z]{3}$/.test(row.currency) ||
        !Number.isSafeInteger(row.amount_minor) || Number(row.amount_minor) <= 0 ||
        !["pending", "available", "claimed", "reversed"].includes(String(row.status)) ||
        !validTimestamp(row.eligible_at) || !validTimestamp(row.created_at) ||
        !(row.reversed_amount_minor === undefined || (Number.isSafeInteger(row.reversed_amount_minor) && Number(row.reversed_amount_minor) >= 0 && Number(row.reversed_amount_minor) <= Number(row.amount_minor))) ||
        !(row.net_amount_minor === undefined || (Number.isSafeInteger(row.net_amount_minor) && Number(row.net_amount_minor) >= 0 && Number(row.net_amount_minor) <= Number(row.amount_minor))) ||
        (row.net_amount_minor !== undefined && row.reversed_amount_minor !== undefined && Number(row.net_amount_minor) !== Number(row.amount_minor) - Number(row.reversed_amount_minor))) return null;
    rewards.push(row as unknown as ReferralReward);
  }

  const referrals: ReferralInvite[] = [];
  for (const row of value.referrals) {
    if (!isRecord(row) || typeof row.id !== "string" || !uuidPattern.test(row.id) ||
        typeof row.display_name !== "string" || !row.display_name.trim() || row.display_name.length > 120 ||
        !(row.role === null || row.role === "creator" || row.role === "brand") ||
        !(row.status === "signed_up" || row.status === "qualified") ||
        !validTimestamp(row.attributed_at) || !(row.qualified_at === null || validTimestamp(row.qualified_at))) return null;
    referrals.push(row as unknown as ReferralInvite);
  }

  return {
    code: value.code,
    program_enabled: value.program_enabled,
    referral_access_enabled: value.referral_access_enabled,
    launch_at: value.launch_at,
    refund_dispute_window_days: value.refund_dispute_window_days as number | null,
    subscription_rewards_enabled: value.subscription_rewards_enabled,
    summary: summary as unknown as ReferralSummary,
    rewards,
    referrals,
  };
}

export async function loadReferralDashboard(
  client: SupabaseClient<Database>, expectedOwnerId: string, timeoutMs = 15000,
): Promise<ReferralDashboard> {
  try {
    const data = await withReferralDeadline((isExpired) => runWithOwnerAccess(client, expectedOwnerId, async (ownerClient) => {
      if (isExpired()) throw new ReferralServiceError("unavailable");
      const referralClient = ownerClient as unknown as SupabaseClient<ReferralDatabase>;
      const response = await referralClient.rpc("get_referral_dashboard");
      if (response.error) throw response.error;
      return response.data;
    }), timeoutMs, "unavailable");
    const dashboard = parseDashboard(data);
    if (!dashboard) throw new ReferralServiceError("invalid_response");
    return dashboard;
  } catch (error) {
    if (error instanceof ReferralServiceError) throw error;
    if (error instanceof OwnerSessionMismatchError) throw new ReferralServiceError("owner_changed");
    throw new ReferralServiceError("unavailable");
  }
}

export async function claimReferralRewards(
  client: SupabaseClient<Database>, expectedOwnerId: string, currencyCode: string, timeoutMs = 15000,
): Promise<ReferralClaim> {
  if (!/^[A-Z]{3}$/.test(currencyCode)) throw new ReferralServiceError("invalid_response");
  try {
    const storageKey = `cosign.referral.claim.${expectedOwnerId.toLowerCase()}.${currencyCode}`;
    let requestId = "";
    const data = await withReferralDeadline((isExpired) => runWithOwnerAccess(client, expectedOwnerId, async (ownerClient) => {
      if (isExpired()) throw new ReferralServiceError("claim_unconfirmed");
      requestId = localStorage.getItem(storageKey) ?? crypto.randomUUID();
      if (!uuidPattern.test(requestId)) throw new ReferralServiceError("invalid_response");
      localStorage.setItem(storageKey, requestId);
      const referralClient = ownerClient as unknown as SupabaseClient<ReferralDatabase>;
      const response = await referralClient.rpc("claim_referral_rewards", {
        p_request_id: requestId,
        p_currency_code: currencyCode,
      });
      if (response.error) throw response.error;
      return response.data;
    }), timeoutMs, "claim_unconfirmed");
    if (!Array.isArray(data) || data.length !== 1 || !data[0] ||
        !uuidPattern.test(data[0].claim_id) || !Number.isSafeInteger(data[0].amount_minor) ||
        data[0].amount_minor <= 0 || data[0].currency_code !== currencyCode) {
      throw new ReferralServiceError("invalid_response");
    }
    if (localStorage.getItem(storageKey) === requestId) localStorage.removeItem(storageKey);
    return data[0];
  } catch (error) {
    if (error instanceof ReferralServiceError) throw error;
    if (error instanceof OwnerSessionMismatchError) throw new ReferralServiceError("owner_changed");
    throw new ReferralServiceError("unavailable");
  }
}

