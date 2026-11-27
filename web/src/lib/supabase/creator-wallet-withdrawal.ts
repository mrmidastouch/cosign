import type { SupabaseClient } from "@supabase/supabase-js";
import type { Database } from "./database.types";

type WalletClient = SupabaseClient<Database>;
type Terms = {
  currency_code: string; amount_minor: number; cosign_fee_minor: number;
  stripe_fee_minor: number; payout_amount_minor: number;
};
export type WithdrawalQuote = Terms & { quote_id: string; expires_at: string };
type WithdrawalStatus = "requested" | "cancelled" | "paid";
type PayoutState = "not_started" | "processing" | "pending" | "failed" | "cancelled" | "paid";
export type WithdrawalReceipt = Terms & {
  withdrawal_id: string; request_id: string; quote_id: string;
  status: WithdrawalStatus; requested_at: string; cancelled_at: string | null;
};
type WithdrawalRead = WithdrawalReceipt & { payout_state: PayoutState };
type ReadinessCurrency = { currency_code: string; minimum_amount_minor: number };
type Readiness = { blocker: string | null; currencies: ReadinessCurrency[] };
export type WithdrawalAttempt =
  | { operation: "reserve"; requestId: string; quote: WithdrawalQuote }
  | { operation: "cancel"; record: WithdrawalReceipt };

type RpcDatabase = Omit<Database, "public"> & {
  public: Omit<Database["public"], "Functions"> & { Functions: {
    get_my_creator_wallet_withdrawal_preview: { Args: Record<string, never>; Returns: Readiness };
    get_my_creator_wallet_withdrawal_receipt: {
      Args: { p_request_id?: string; p_withdrawal_id?: string }; Returns: WithdrawalRead | null;
    };
    quote_my_creator_wallet_withdrawal: {
      Args: { p_currency_code: string; p_amount_minor: number }; Returns: WithdrawalQuote & {
        minimum_amount_minor: number; available_balance_minor: number;
      };
    };
    request_my_creator_wallet_withdrawal: {
      Args: { p_quote_id: string; p_request_id: string }; Returns: WithdrawalReceipt;
    };
    cancel_my_creator_wallet_withdrawal: { Args: { p_request_id: string }; Returns: WithdrawalReceipt };
  } };
};

const uuid = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;
const currencyCode = /^[A-Z]{3}$/;
const blockers = ["wallet_withdrawals_unavailable", "stripe_payout_account_not_verified",
  "verified_social_accounts_required", "account_deletion_in_progress", "processor_fee_schedule_unverified"];
const states = ["not_started", "processing", "pending", "failed", "cancelled", "paid"];
const timestamp = (value: unknown) => typeof value === "string" && Number.isFinite(Date.parse(value));
const safeAmount = (value: number) => Number.isSafeInteger(value) && value >= 0;
const invalid = () => new Error("Wallet withdrawal details were not confirmed.");
const api = (client: WalletClient) => client as unknown as SupabaseClient<RpcDatabase>;

export function parseWithdrawalAmount(value: string, currency: string): number | null {
  if (!currencyCode.test(currency)) return null;
  const match = /^(\d{1,16})(?:[.,](\d+))?$/.exec(value.trim());
  if (!match) return null;
  const places = new Intl.NumberFormat("en", { style: "currency", currency }).resolvedOptions().maximumFractionDigits ?? 2;
  const fraction = match[2] ?? "";
  if (fraction.length > places) return null;
  const amount = Number(match[1] + fraction.padEnd(places, "0"));
  return Number.isSafeInteger(amount) && amount > 0 ? amount : null;
}

function validTerms(terms: Terms) {
  return Boolean(terms && currencyCode.test(terms.currency_code) && terms.amount_minor > 0
    && terms.payout_amount_minor > 0 && [terms.amount_minor, terms.cosign_fee_minor,
      terms.stripe_fee_minor, terms.payout_amount_minor].every(safeAmount)
    && terms.payout_amount_minor === terms.amount_minor - terms.cosign_fee_minor - terms.stripe_fee_minor);
}

function matchTerms(left: Terms, right: Terms) {
  return left.currency_code === right.currency_code && left.amount_minor === right.amount_minor
    && left.cosign_fee_minor === right.cosign_fee_minor && left.stripe_fee_minor === right.stripe_fee_minor
    && left.payout_amount_minor === right.payout_amount_minor;
}

function validQuote(quote: WithdrawalQuote) {
  return validTerms(quote) && uuid.test(quote.quote_id) && timestamp(quote.expires_at);
}

function validReceipt(record: WithdrawalReceipt) {
  return validTerms(record) && [record.withdrawal_id, record.request_id, record.quote_id].every((id) => uuid.test(id))
    && ["requested", "cancelled", "paid"].includes(record.status) && timestamp(record.requested_at)
    && (record.status === "cancelled" ? timestamp(record.cancelled_at) : record.cancelled_at === null);
}

export async function getWalletWithdrawalReadiness(client: WalletClient) {
  const { data, error } = await api(client).rpc("get_my_creator_wallet_withdrawal_preview");
  if (error) throw error;
  if (!data || !Array.isArray(data.currencies) || data.currencies.some((row) =>
    !currencyCode.test(row.currency_code) || !safeAmount(row.minimum_amount_minor) || row.minimum_amount_minor === 0)
    || new Set(data.currencies.map((row) => row.currency_code)).size !== data.currencies.length
    || (data.blocker === null ? data.currencies.length === 0 : !blockers.includes(data.blocker) || data.currencies.length > 0)) throw invalid();
  return data;
}

export async function quoteWalletWithdrawal(client: WalletClient, currency: string, amount: number) {
  const { data, error } = await api(client).rpc("quote_my_creator_wallet_withdrawal", {
    p_currency_code: currency, p_amount_minor: amount,
  });
  if (error) throw error;
  if (!data || !validQuote(data) || data.amount_minor !== amount || data.currency_code !== currency
    || !safeAmount(data.minimum_amount_minor) || data.minimum_amount_minor < 1
    || data.minimum_amount_minor > amount || !Number.isFinite(data.available_balance_minor)
    || data.available_balance_minor < amount) throw invalid();
  return {
    quote_id: data.quote_id, expires_at: data.expires_at, currency_code: data.currency_code,
    amount_minor: data.amount_minor, cosign_fee_minor: data.cosign_fee_minor,
    stripe_fee_minor: data.stripe_fee_minor, payout_amount_minor: data.payout_amount_minor,
  };
}

async function getWalletWithdrawalReceipt(client: WalletClient, target: { requestId: string } | { withdrawalId: string }) {
  const byRequest = "requestId" in target;
  const id = byRequest ? target.requestId : target.withdrawalId;
  if (!uuid.test(id)) throw invalid();
  const { data, error } = await api(client).rpc("get_my_creator_wallet_withdrawal_receipt",
    byRequest ? { p_request_id: id } : { p_withdrawal_id: id });
  if (error) throw error;
  if (data === null) return null;
  if (!validReceipt(data) || (byRequest ? data.request_id : data.withdrawal_id) !== id
    || !states.includes(data.payout_state) || ((data.payout_state === "cancelled") !== (data.status === "cancelled"))
    || ((data.payout_state === "paid") !== (data.status === "paid"))) throw invalid();
  return data;
}

export async function getCancellableWithdrawal(client: WalletClient, withdrawalId: string) {
  const record = await getWalletWithdrawalReceipt(client, { withdrawalId });
  return record?.payout_state === "not_started" && record.status === "requested" ? record : null;
}

const decisions: Record<string, string> = {
  wallet_withdrawals_unavailable: "Test withdrawal requests are paused.",
  stripe_payout_account_not_verified: "A recently verified Stripe Test payout destination is required.",
  verified_social_accounts_required: "Verify ownership of your TikTok and Instagram accounts first.",
  account_deletion_in_progress: "New requests are unavailable during account deletion review.",
  processor_fee_schedule_unverified: "A verified provider fee schedule is required.",
  withdrawal_quote_expired: "The quote expired. Get a new quote before confirming.",
  withdrawal_quote_stale: "Your wallet balance changed. Review a new quote before confirming.",
  withdrawal_quote_unavailable: "That quote is unavailable. Get a new quote.",
  withdrawal_quote_already_used: "That quote has already been used. Check your withdrawal history.",
  withdrawal_exceeds_available_balance: "The amount exceeds your available balance.",
  below_minimum_withdrawal: "The amount is below the current withdrawal minimum.",
  withdrawal_fees_exceed_amount: "The amount must cover the quoted fees.",
  withdrawal_request_id_conflict: "This request could not be matched. Check your withdrawal history.",
  withdrawal_request_unavailable: "This withdrawal request is no longer available.",
  creator_wallet_withdrawal_history_is_immutable: "This withdrawal can no longer be cancelled.",
  creator_profile_required: "Open Wallet from the Creator account that owns the withdrawal.",
  invalid_withdrawal_amount: "Enter a valid amount and currency.",
  authentication_required: "Sign in again to check your Wallet.",
  authenticated_creator_required: "Sign in with your Creator account.",
};

export function walletWithdrawalMessage(cause: unknown): string | null {
  const result = typeof cause === "string" ? cause : cause && typeof cause === "object" && "message" in cause ? cause.message : null;
  return typeof result === "string" && Object.hasOwn(decisions, result) ? decisions[result] : null;
}

export function readWithdrawalAttempt(raw: string | null): WithdrawalAttempt | null {
  if (!raw) return null;
  try {
    const attempt = JSON.parse(raw) as WithdrawalAttempt;
    if (attempt?.operation === "reserve" && uuid.test(attempt.requestId) && validQuote(attempt.quote)) return attempt;
    if (attempt?.operation === "cancel" && validReceipt(attempt.record) && attempt.record.status === "requested") return attempt;
  } catch { /* Ignore an invalid stored attempt. */ }
  return null;
}

export async function commitWalletWithdrawal(client: WalletClient, attempt: WithdrawalAttempt, retry: boolean) {
  const reserving = attempt.operation === "reserve";
  const quote = reserving ? attempt.quote : attempt.record;
  const requestId = reserving ? attempt.requestId : attempt.record.request_id;
  const matches = (record: WithdrawalReceipt) => validReceipt(record) && record.request_id === requestId
    && record.quote_id === quote.quote_id && matchTerms(quote, record)
    && (reserving || record.withdrawal_id === attempt.record.withdrawal_id);

  async function reconcile() {
    const record = await getWalletWithdrawalReceipt(client, { requestId });
    if (record && !matches(record)) throw invalid();
    if (reserving || record?.payout_state !== "not_started") return record;
    return null;
  }

  if (retry) {
    const recorded = await reconcile();
    if (recorded) return recorded;
  }
  try {
    const result = reserving
      ? await api(client).rpc("request_my_creator_wallet_withdrawal", { p_quote_id: quote.quote_id, p_request_id: requestId })
      : await api(client).rpc("cancel_my_creator_wallet_withdrawal", { p_request_id: requestId });
    if (result.error) throw result.error;
    if (!result.data || !matches(result.data) || (!reserving && result.data.status === "requested")) throw invalid();
    return result.data;
  } catch (cause) {
    if (walletWithdrawalMessage(cause)) throw cause;
    return reconcile();
  }
}
