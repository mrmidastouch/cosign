import type { SupabaseClient } from "@supabase/supabase-js";
import type { Database } from "./database.types";

export type WalletTotals = {
  currency_code: string; balance_minor: number; reserved_minor: number; available_minor: number;
  lifetime_campaign_minor: number; awaiting_funding_minor: number; clearing_minor: number;
};
const sources = ["referral_claim", "referral_reversal", "creator_payment",
  "creator_payment_reversal", "creator_withdrawal", "adjustment"] as const;
const payoutStates = ["not_started", "processing", "pending", "paid", "failed", "cancelled"] as const;
const payoutErrors = ["provider_rejected", "payout_destination_needs_update", "provider_unavailable"] as const;
const setupStates = ["not_started", "setup_started", "under_review", "action_required", "verified"] as const;
type WalletEntryType = typeof sources[number];
type WalletPayoutState = typeof payoutStates[number];
type WalletPayoutError = typeof payoutErrors[number];
export type WalletPayoutSetup = { state: typeof setupStates[number]; last_checked_at: string | null };
export type WalletHistory = "transactions" | "withdrawals";
export type WalletActivity = {
  entry_id: string; occurred_at: string; currency_code: string; amount_minor: number;
  entry_type: WalletEntryType | null; deal_id: string | null; campaign_title: string | null;
  payout_state: WalletPayoutState | null; payout_amount_minor: number | null;
  cosign_fee_minor: number | null; stripe_fee_minor: number | null;
  provider_error_code: WalletPayoutError | null; status_at: string | null;
};
export type WalletActivityCursor = Pick<WalletActivity, "entry_id" | "occurred_at">;

type RpcDatabase = Omit<Database, "public"> & {
  public: Omit<Database["public"], "Functions"> & { Functions: Database["public"]["Functions"] & {
    get_my_creator_wallet_overview: { Args: Record<PropertyKey, never>; Returns: WalletTotals[] };
    list_my_creator_wallet_activity: {
      Args: { p_history: WalletHistory; p_before_at: string | null; p_before_id: string | null; p_limit: number };
      Returns: WalletActivity[];
    };
    get_my_creator_stripe_test_connect_status: { Args: Record<PropertyKey, never>; Returns: WalletPayoutSetup };
  } };
};
const uuid = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;
const currency = /^[A-Z]{3}$/;
const validTime = (value: string) => Number.isFinite(Date.parse(value));
const nonnegative = (value: unknown): value is number => typeof value === "number" && Number.isSafeInteger(value) && value >= 0;
function api(client: SupabaseClient<Database>) {
  return client as unknown as SupabaseClient<RpcDatabase>;
}

export function formatWalletAmount(minor: number, code: string, locale?: string) {
  const formatter = new Intl.NumberFormat(locale, { style: "currency", currency: code });
  const places = formatter.resolvedOptions().maximumFractionDigits ?? 2;
  if (places === 0) return formatter.format(minor);
  const divisor = BigInt(10 ** places);
  const integer = BigInt(minor);
  const whole = integer / divisor;
  const fraction = (minor < 0 ? -integer : integer) % divisor;
  const digits = new Intl.NumberFormat(locale, { useGrouping: false, minimumIntegerDigits: places }).format(fraction);
  return formatter.formatToParts(minor < 0 && whole === BigInt(0) ? -0 : whole)
    .map((part) => part.type === "fraction" ? digits : part.value).join("");
}

export async function getCreatorWalletOverview(client: SupabaseClient<Database>) {
  const { data, error } = await api(client).rpc("get_my_creator_wallet_overview");
  if (error) throw error;
  if (!Array.isArray(data) || new Set(data.map((entry) => entry.currency_code)).size !== data.length
      || data.some((entry) => !currency.test(entry.currency_code) || !Number.isSafeInteger(entry.balance_minor)
        || ![entry.reserved_minor, entry.available_minor, entry.lifetime_campaign_minor,
          entry.awaiting_funding_minor, entry.clearing_minor].every(nonnegative)
        || (entry.balance_minor <= 0 && entry.available_minor > 0))) {
    throw new Error("Wallet amounts were not confirmed.");
  }
  return data;
}

export async function getCreatorWalletPayoutSetup(client: SupabaseClient<Database>) {
  const { data, error } = await api(client).rpc("get_my_creator_stripe_test_connect_status");
  if (error) throw error;
  if (!data || !setupStates.includes(data.state) || (data.last_checked_at !== null && !validTime(data.last_checked_at))) {
    throw new Error("Payout registration was not confirmed.");
  }
  // Only these coarse fields are needed in the site.
  return { state: data.state, last_checked_at: data.last_checked_at };
}

function validActivity(row: WalletActivity, history: WalletHistory): boolean {
  if (!uuid.test(row.entry_id) || !currency.test(row.currency_code) || !validTime(row.occurred_at)
      || !Number.isSafeInteger(row.amount_minor) || row.amount_minor === 0) return false;
  if (history === "transactions") {
    return row.entry_type !== null && sources.includes(row.entry_type)
      && (row.deal_id === null || uuid.test(row.deal_id))
      && (row.campaign_title === null || (row.deal_id !== null && typeof row.campaign_title === "string"))
      && row.payout_state === null && row.payout_amount_minor === null && row.cosign_fee_minor === null
      && row.stripe_fee_minor === null && row.provider_error_code === null && row.status_at === null;
  }
  return row.entry_type === null && row.deal_id === null && row.campaign_title === null
    && row.amount_minor > 0 && row.payout_state !== null && payoutStates.includes(row.payout_state)
    && nonnegative(row.cosign_fee_minor) && nonnegative(row.stripe_fee_minor)
    && nonnegative(row.payout_amount_minor) && row.payout_amount_minor > 0
    && row.payout_amount_minor === row.amount_minor - row.cosign_fee_minor - row.stripe_fee_minor
    && (row.provider_error_code === null || payoutErrors.includes(row.provider_error_code))
    && (row.status_at === null || validTime(row.status_at));
}

export async function listCreatorWalletActivity(
  client: SupabaseClient<Database>, history: WalletHistory, before?: WalletActivityCursor,
) {
  if (before && (!uuid.test(before.entry_id) || !validTime(before.occurred_at))) throw new Error("Invalid wallet cursor.");
  const limit = 20;
  const { data, error } = await api(client).rpc("list_my_creator_wallet_activity", {
    p_history: history, p_before_at: before?.occurred_at ?? null, p_before_id: before?.entry_id ?? null,
    p_limit: limit + 1,
  });
  if (error) throw error;
  if (!Array.isArray(data) || data.length > limit + 1 || data.some((entry) => !validActivity(entry, history))
      || new Set(data.map((entry) => entry.entry_id)).size !== data.length) throw new Error("Wallet activity was not confirmed.");
  const rows = data.slice(0, limit);
  const last = rows.at(-1);
  return {
    rows,
    next: data.length > limit && last ? { entry_id: last.entry_id, occurred_at: last.occurred_at } : null,
  };
}
