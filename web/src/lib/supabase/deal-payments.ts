import { installmentDate } from "../contract-payment-plan.ts";
import type { SupabaseClient } from "@supabase/supabase-js";
import type { Database } from "./database.types";
import type { CreatorDealStage } from "./creator-deals";

export type DealPaymentFundingStatus =
  | "not_received" | "received" | "cleared" | "returned";
export type DealPaymentSubmissionStatus =
  | "not_reported" | "brand_reported_sent" | "brand_reported_cancelled";
export type DealPaymentHistoryEventType =
  | "obligation_created"
  | "brand_submission_reported"
  | "brand_submission_cancellation_reported"
  | "funds_received"
  | "funds_cleared"
  | "funding_returned_to_brand"
  | "funding_refund_recorded"
  | "funding_chargeback_recorded";
export type DealPaymentHistoryEvent = Readonly<{
  event_id: number;
  deal_id: string;
  event_type: DealPaymentHistoryEventType;
  occurred_at: string;
  recorded_at: string;
  has_more: boolean;
}>;
export type DealPaymentHistoryPage = Readonly<{
  events: DealPaymentHistoryEvent[];
  hasMore: boolean;
  nextBeforeEventId: number | null;
}>;
export type DealCompletionResult = Readonly<{
  deal_id: string;
  resulting_stage: CreatorDealStage;
  current_stage: CreatorDealStage;
  contract_version: number;
  obligation_id: string | null;
  payment_blocker: "unsupported_contract_payment_terms" | null;
}>;

export type DealPaymentPreflight = Readonly<{
  deal_id: string;
  contract_version: number | null;
  amount_minor: number | null;
  currency_code: string | null;
  obligation_id: string | null;
  funding_status: DealPaymentFundingStatus | null;
  submission_status: DealPaymentSubmissionStatus | null;
  payment_version: number | null;
  /** Added by the wallet timestamp migration; absent on older Staging schema. */
  status_at?: string | null;
  can_create_obligation: boolean;
  reason_code: string | null;
}>;

export type DealPaymentCycleState =
  | "scheduled" | "work_in_progress" | "awaiting_approval" | "payment_setup"
  | "payment_due" | "processing" | "paid" | "returned" | "disputed";

export type DealPaymentCycle = Readonly<{
  deal_id: string;
  contract_version: number;
  installment_sequence: number;
  installment_count: number;
  payment_schedule: "on_completion" | "weekly" | "biweekly" | "monthly";
  due_on: string | null;
  amount_minor: number;
  currency_code: string;
  contract_total_amount_minor: number;
  obligation_id: string | null;
  funding_status: DealPaymentFundingStatus | null;
  submission_status: DealPaymentSubmissionStatus | null;
  payment_version: number | null;
  deliverable_count: number;
  approved_deliverable_count: number;
  cycle_state: DealPaymentCycleState;
}>;

export type DealPaymentCycleWork = Readonly<{
  deal_id: string;
  contract_version: number;
  installment_sequence: number;
  amount_minor: number;
  currency_code: string;
  due_on: string | null;
  work_titles: string[];
}>;

export type DealPaymentObligation = Readonly<{
  obligation_id: string;
  deal_id: string;
  contract_version: number;
  amount_minor: number;
  currency_code: string;
  funding_status: DealPaymentFundingStatus;
  submission_status: DealPaymentSubmissionStatus;
  payment_version: number;
}>;

export type BrandPaymentSubmissionResult = Readonly<{
  obligation_id: string;
  deal_id: string;
  funding_status: DealPaymentFundingStatus;
  submission_status: DealPaymentSubmissionStatus;
  payment_version: number;
  brand_submitted_at: string;
}>;

export type BrandPaymentSubmissionCancellationResult = Readonly<{
  obligation_id: string;
  deal_id: string;
  funding_status: DealPaymentFundingStatus;
  submission_status: "brand_reported_cancelled";
  payment_version: number;
  brand_submission_cancelled_at: string;
}>;

export type BrandPaymentObligationSummary = Readonly<{
  currency_code: string;
  awaiting_receipt_count: number;
  awaiting_receipt_amount_minor: string;
  returned_count: number;
  returned_amount_minor: string;
}>;

export type StripeTestPaymentIntentReceipt = Readonly<{
  ok: true;
  mode: "test";
  obligation_id: string;
  payment_intent_id: string;
  quote_id: string;
  status: "requires_payment_method";
  amount_minor: number;
  cosign_fee_minor: number;
  stripe_processing_fee_minor: number;
  brand_total_minor: number;
  fee_schedule_reference: string;
  currency_code: string;
}>;

/** Short-lived Staging Test-mode credentials for one signed payment obligation. */
export type StripeTestPaymentCollectionSession = Readonly<{
  ok: true;
  mode: "test";
  obligation_id: string;
  payment_intent_id: string;
  quote_id: string;
  status: "requires_payment_method" | "requires_action";
  amount_minor: number;
  cosign_fee_minor: number;
  stripe_processing_fee_minor: number;
  brand_total_minor: number;
  fee_schedule_reference: string;
  currency_code: string;
  client_secret: string;
  publishable_key: string;
}>;

export type StripeTestPaymentIntentErrorCode =
  | "unavailable"
  | "not_eligible"
  | "needs_reconciliation"
  | "quote_unavailable"
  | "brand_business_verification_required"
  | "brand_payment_permission_required"
  | "collection_unavailable";

export class StripeTestPaymentIntentError extends Error {
  readonly code: StripeTestPaymentIntentErrorCode;

  constructor(code: StripeTestPaymentIntentErrorCode) {
    super(code);
    this.name = "StripeTestPaymentIntentError";
    this.code = code;
  }
}

function isValidBrandChargeBreakdown(value: Record<string, unknown>, creatorAmountMinor: number): boolean {
  const cosignFee = value.cosign_fee_minor;
  const stripeFee = value.stripe_processing_fee_minor;
  const brandTotal = value.brand_total_minor;
  return Number.isSafeInteger(cosignFee) && (cosignFee as number) >= 0 &&
    Number.isSafeInteger(stripeFee) && (stripeFee as number) >= 0 &&
    Number.isSafeInteger(brandTotal) && (brandTotal as number) <= 99_999_999 &&
    (brandTotal as number) === creatorAmountMinor + (cosignFee as number) + (stripeFee as number) &&
    typeof value.fee_schedule_reference === "string" &&
    value.fee_schedule_reference.trim() === value.fee_schedule_reference &&
    value.fee_schedule_reference.length >= 4 && value.fee_schedule_reference.length <= 200;
}

type PaymentRPCDatabase = Omit<Database, "public"> & {
  public: Omit<Database["public"], "Functions"> & {
    Functions: Omit<Database["public"]["Functions"],
      | "get_deal_payment_preflight"
      | "list_deal_payment_cycles"
      | "list_my_deal_payment_cycle_work"
      | "list_deal_payment_event_history"
      | "create_deal_payment_obligation"
      | "record_brand_payment_submission"
      | "record_brand_payment_submission_cancellation"
      | "get_brand_payment_obligation_summary"
      | "get_my_brand_business_verification_status"
      | "mark_deal_completion"
      | "approve_deal_completion"
    > & {
      get_deal_payment_preflight: {
        Args: { p_deal_id: string };
        Returns: DealPaymentPreflight[];
      };
      list_deal_payment_cycles: {
        Args: { p_deal_id: string };
        Returns: DealPaymentCycle[];
      };
      list_my_deal_payment_cycle_work: {
        Args: { p_deal_id: string; p_contract_version: number };
        Returns: DealPaymentCycleWork[];
      };
      list_deal_payment_event_history: {
        Args: {
          p_deal_id: string;
          p_before_event_id: number | null;
          p_limit: number;
        };
        Returns: DealPaymentHistoryEvent[];
      };
      create_deal_payment_obligation: {
        Args: {
          p_deal_id: string;
          p_expected_contract_version: number;
          p_request_id: string;
        };
        Returns: DealPaymentObligation[];
      };
      record_brand_payment_submission: {
        Args: {
          p_deal_id: string;
          p_expected_version: number;
          p_request_id: string;
        };
        Returns: BrandPaymentSubmissionResult[];
      };
      record_brand_payment_submission_cancellation: {
        Args: {
          p_deal_id: string;
          p_expected_version: number;
          p_request_id: string;
        };
        Returns: BrandPaymentSubmissionCancellationResult[];
      };
      get_brand_payment_obligation_summary: {
        Args: { p_workspace_id: string };
        Returns: BrandPaymentObligationSummary[];
      };
      get_my_brand_business_verification_status: {
        Args: { p_workspace_id: string };
        Returns: Array<{
          status: string;
          provider_code: string | null;
          updated_at: string | null;
        }>;
      };
      mark_deal_completion: {
        Args: { p_deal_id: string; p_expected_stage: "in_progress"; p_request_id: string };
        Returns: Array<Omit<DealCompletionResult, "obligation_id" | "payment_blocker">>;
      };
      approve_deal_completion: {
        Args: { p_deal_id: string; p_expected_stage: "creator_marked_complete"; p_request_id: string };
        Returns: DealCompletionResult[];
      };
    };
  };
};

const uuid = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;
export const MAX_DEAL_PAYMENT_INSTALLMENTS = 52;
const fundingStatuses = new Set<DealPaymentFundingStatus>([
  "not_received", "received", "cleared", "returned",
]);
const submissionStatuses = new Set<DealPaymentSubmissionStatus>([
  "not_reported", "brand_reported_sent", "brand_reported_cancelled",
]);
const paymentCycleSchedules = new Set<DealPaymentCycle["payment_schedule"]>([
  "on_completion", "weekly", "biweekly", "monthly",
]);
const paymentCycleStates = new Set<DealPaymentCycleState>([
  "scheduled", "work_in_progress", "awaiting_approval", "payment_setup",
  "payment_due", "processing", "paid", "returned", "disputed",
]);
const dealStages = new Set<CreatorDealStage>([
  "accepted_or_outreach", "contract_pending", "signed_pre_start", "in_progress",
  "creator_marked_complete", "brand_dispute", "approved", "payment_due",
  "payment_in_progress", "completed", "read_only_archive",
]);
const paymentPreflightReasons = new Set([
  "signed_contract_required",
  "unsupported_contract_payment_terms",
  "deal_not_payment_due",
  "brand_action_required",
  "brand_payment_permission_required",
  "obligation_exists",
]);
const paymentHistoryEventTypes = new Set<DealPaymentHistoryEventType>([
  "obligation_created",
  "brand_submission_reported",
  "brand_submission_cancellation_reported",
  "funds_received",
  "funds_cleared",
  "funding_returned_to_brand",
  "funding_refund_recorded",
  "funding_chargeback_recorded",
]);
const stagingSupabaseURL = "https://uezrfdruqotvwzlzglqi.supabase.co";

/** This preview is limited to the canonical Staging project and is off by default. */
export function stripeTestPaymentIntentPreviewEnabled(): boolean {
  return process.env.NEXT_PUBLIC_COSIGN_ENABLE_STRIPE_TEST_PAYMENT_INTENT_PREVIEW === "true" &&
    process.env.NEXT_PUBLIC_COSIGN_BACKEND_ENV === "staging" &&
    process.env.NEXT_PUBLIC_SUPABASE_URL === stagingSupabaseURL;
}

/** Collection is separately gated and restricted to the exact non-production Staging project. */
export function stripeTestPaymentCollectionPreviewEnabled(): boolean {
  return process.env.NEXT_PUBLIC_COSIGN_ENABLE_STRIPE_TEST_PAYMENT_COLLECTION_PREVIEW === "true" &&
    process.env.NEXT_PUBLIC_COSIGN_BACKEND_ENV === "staging" &&
    process.env.NEXT_PUBLIC_SUPABASE_URL === stagingSupabaseURL;
}

function isPaymentTimestamp(value: unknown): value is string {
  if (typeof value !== "string") return false;
  const match = /^(\d{4})-(\d{2})-(\d{2})T(\d{2}):(\d{2}):(\d{2})(?:\.(\d{1,9}))?(Z|([+-])(\d{2}):(\d{2}))$/i.exec(value);
  if (!match) return false;
  const year = Number(match[1]);
  const month = Number(match[2]);
  const day = Number(match[3]);
  const hour = Number(match[4]);
  const minute = Number(match[5]);
  const second = Number(match[6]);
  const offsetHour = Number(match[10] ?? 0);
  const offsetMinute = Number(match[11] ?? 0);
  if (month < 1 || month > 12 || hour > 23 || minute > 59 || second > 59 ||
      offsetHour > 23 || offsetMinute > 59) return false;
  const leapYear = year % 4 === 0 && (year % 100 !== 0 || year % 400 === 0);
  const daysInMonth = [31, leapYear ? 29 : 28, 31, 30, 31, 30,
    31, 31, 30, 31, 30, 31][month - 1];
  return day >= 1 && day <= daysInMonth && Number.isFinite(Date.parse(value));
}

function isPaymentHistoryEvent(
  value: DealPaymentHistoryEvent,
  dealId: string,
): boolean {
  if (typeof value !== "object" || value === null || Array.isArray(value)) return false;
  const safeFields = new Set([
    "event_id", "deal_id", "event_type", "occurred_at", "recorded_at", "has_more",
  ]);
  return Object.keys(value).length === safeFields.size &&
    Object.keys(value).every((field) => safeFields.has(field)) &&
    Number.isSafeInteger(value.event_id) && value.event_id > 0 &&
    uuid.test(value.deal_id) && value.deal_id.toLowerCase() === dealId.toLowerCase() &&
    paymentHistoryEventTypes.has(value.event_type) &&
    isPaymentTimestamp(value.occurred_at) && isPaymentTimestamp(value.recorded_at) &&
    typeof value.has_more === "boolean";
}

function validateMutationAttempt(attempt: {
  dealId: string;
  expectedVersion: number;
  requestId: string;
}): void {
  if (!uuid.test(attempt.dealId) || !uuid.test(attempt.requestId) ||
      !Number.isSafeInteger(attempt.expectedVersion) || attempt.expectedVersion < 1) {
    throw new Error("Invalid deal payment request.");
  }
}

function isPaymentPreflight(value: DealPaymentPreflight, dealId: string): boolean {
  if (typeof value !== "object" || value === null || Array.isArray(value)) return false;
  const validNullableUuid = value.obligation_id === null || uuid.test(value.obligation_id);
  const validNullableVersion = value.payment_version === null ||
    (Number.isSafeInteger(value.payment_version) && value.payment_version > 0);
  const validNullableAmount = value.amount_minor === null ||
    (Number.isSafeInteger(value.amount_minor) && value.amount_minor > 0 &&
      value.amount_minor <= Number.MAX_SAFE_INTEGER);
  const validContractVersion = value.contract_version === null ||
    (Number.isSafeInteger(value.contract_version) && value.contract_version > 0);
  const validCurrency = value.currency_code === null || /^[A-Z]{3}$/.test(value.currency_code);
  const validStatusTimestamp = value.status_at === undefined || value.status_at === null ||
    (typeof value.status_at === "string" && Number.isFinite(Date.parse(value.status_at)));
  const validReason = value.reason_code === null ||
    (typeof value.reason_code === "string" && paymentPreflightReasons.has(value.reason_code));
  if (!uuid.test(value.deal_id) || value.deal_id.toLowerCase() !== dealId.toLowerCase() ||
      !validContractVersion || !validNullableAmount || !validCurrency ||
      (value.amount_minor === null) !== (value.currency_code === null) ||
      (value.amount_minor !== null && value.contract_version === null) ||
      !validNullableUuid ||
      (value.funding_status !== null && !fundingStatuses.has(value.funding_status)) ||
      (value.submission_status !== null && !submissionStatuses.has(value.submission_status)) ||
      !validNullableVersion || !validStatusTimestamp ||
      typeof value.can_create_obligation !== "boolean" || !validReason) {
    return false;
  }

  if (value.obligation_id !== null) {
    return value.contract_version !== null && value.amount_minor !== null &&
      value.currency_code !== null && value.funding_status !== null &&
      value.submission_status !== null && value.payment_version !== null &&
      !value.can_create_obligation &&
      value.reason_code === (value.funding_status === "not_received" ? "obligation_exists" : null);
  }

  return value.funding_status === null && value.submission_status === null &&
    value.payment_version === null && (value.can_create_obligation
      ? value.contract_version !== null && value.amount_minor !== null && value.reason_code === null
      : value.reason_code !== null);
}

function isDealPaymentObligation(
  value: DealPaymentObligation,
  expectedDealId: string,
): boolean {
  return uuid.test(value.obligation_id) &&
    uuid.test(value.deal_id) && value.deal_id.toLowerCase() === expectedDealId.toLowerCase() &&
    Number.isSafeInteger(value.contract_version) && value.contract_version > 0 &&
    Number.isSafeInteger(value.amount_minor) && value.amount_minor > 0 &&
    value.amount_minor <= Number.MAX_SAFE_INTEGER &&
    /^[A-Z]{3}$/.test(value.currency_code) &&
    fundingStatuses.has(value.funding_status) &&
    submissionStatuses.has(value.submission_status) &&
    Number.isSafeInteger(value.payment_version) && value.payment_version > 0;
}

/** Calls the authenticated payment RPCs. They never accept a client amount. */
export async function getDealPaymentPreflight(
  client: SupabaseClient<Database>,
  dealId: string,
): Promise<DealPaymentPreflight> {
  if (!uuid.test(dealId)) throw new Error("Invalid deal payment request.");
  const pendingClient = client as unknown as SupabaseClient<PaymentRPCDatabase>;
  const { data, error } = await pendingClient.rpc("get_deal_payment_preflight", {
    p_deal_id: dealId.toLowerCase(),
  });
  if (error) throw error;
  if (!Array.isArray(data) || data.length !== 1 || !isPaymentPreflight(data[0], dealId)) {
    throw new Error("The payment preflight was not confirmed by the server.");
  }
  return data[0];
}

function isDealPaymentCycle(value: unknown, expectedDealId: string): value is DealPaymentCycle {
  if (typeof value !== "object" || value === null || Array.isArray(value)) return false;
  const row = value as Partial<DealPaymentCycle>;
  const validDate = row.due_on === null || (typeof row.due_on === "string" &&
    /^\d{4}-\d{2}-\d{2}$/.test(row.due_on) &&
    Number.isFinite(Date.parse(`${row.due_on}T00:00:00Z`)) &&
    new Date(`${row.due_on}T00:00:00Z`).toISOString().slice(0, 10) === row.due_on);
  const validObligation = row.obligation_id === null
    ? row.funding_status === null && row.submission_status === null && row.payment_version === null
    : typeof row.obligation_id === "string" && uuid.test(row.obligation_id) &&
      typeof row.funding_status === "string" && fundingStatuses.has(row.funding_status) &&
      typeof row.submission_status === "string" && submissionStatuses.has(row.submission_status) &&
      Number.isSafeInteger(row.payment_version) && (row.payment_version ?? 0) > 0;
  return typeof row.deal_id === "string" && uuid.test(row.deal_id) &&
    row.deal_id.toLowerCase() === expectedDealId.toLowerCase() &&
    Number.isSafeInteger(row.contract_version) && (row.contract_version ?? 0) > 0 &&
    Number.isSafeInteger(row.installment_sequence) && (row.installment_sequence ?? 0) > 0 &&
    Number.isSafeInteger(row.installment_count) && (row.installment_count ?? 0) > 0 &&
    (row.installment_count ?? 0) <= MAX_DEAL_PAYMENT_INSTALLMENTS &&
    (row.installment_sequence ?? 0) <= (row.installment_count ?? 0) &&
    typeof row.payment_schedule === "string" &&
    paymentCycleSchedules.has(row.payment_schedule as DealPaymentCycle["payment_schedule"]) &&
    validDate && (row.payment_schedule === "on_completion"
      ? (row.installment_count ?? 0) === 1 && row.due_on === null
      : (row.installment_count ?? 0) >= 2 && row.due_on !== null) &&
    Number.isSafeInteger(row.amount_minor) && (row.amount_minor ?? 0) > 0 &&
    (row.amount_minor ?? 0) <= Number.MAX_SAFE_INTEGER &&
    Number.isSafeInteger(row.contract_total_amount_minor) &&
    (row.contract_total_amount_minor ?? 0) >= (row.amount_minor ?? 0) &&
    (row.contract_total_amount_minor ?? 0) <= Number.MAX_SAFE_INTEGER &&
    typeof row.currency_code === "string" && /^[A-Z]{3}$/.test(row.currency_code) &&
    Number.isSafeInteger(row.deliverable_count) && (row.deliverable_count ?? 0) > 0 &&
    Number.isSafeInteger(row.approved_deliverable_count) &&
    (row.approved_deliverable_count ?? -1) >= 0 &&
    (row.approved_deliverable_count ?? Number.MAX_SAFE_INTEGER) <= (row.deliverable_count ?? 0) &&
    typeof row.cycle_state === "string" && paymentCycleStates.has(row.cycle_state as DealPaymentCycleState) &&
    validObligation;
}

/** Reads the signed installment schedule and validates the complete contract total. */
export async function listDealPaymentCycles(
  client: SupabaseClient<Database>,
  dealId: string,
): Promise<DealPaymentCycle[]> {
  if (!uuid.test(dealId)) throw new Error("Invalid deal payment schedule request.");
  const pendingClient = client as unknown as SupabaseClient<PaymentRPCDatabase>;
  const { data, error } = await pendingClient.rpc("list_deal_payment_cycles", {
    p_deal_id: dealId.toLowerCase(),
  });
  if (error) throw error;
  if (!Array.isArray(data) || !data.every((row) => isDealPaymentCycle(row, dealId))) {
    throw new Error("The signed payment schedule could not be confirmed.");
  }
  if (data.length === 0) return [];
  const ordered = [...data].sort((left, right) => left.installment_sequence - right.installment_sequence);
  const first = ordered[0];
  let total = 0;
  const obligationIDs = new Set<string>();
  for (const [index, cycle] of ordered.entries()) {
    if (cycle.installment_sequence !== index + 1 ||
        cycle.installment_count !== ordered.length ||
        cycle.contract_version !== first.contract_version ||
        cycle.payment_schedule !== first.payment_schedule ||
        cycle.currency_code !== first.currency_code ||
        cycle.contract_total_amount_minor !== first.contract_total_amount_minor) {
      throw new Error("The signed payment schedule is inconsistent.");
    }
    const expectedDueOn = first.payment_schedule === "on_completion"
      ? null
      : first.due_on === null ? null
        : installmentDate(first.due_on, cycle.installment_sequence, first.payment_schedule);
    if (cycle.due_on !== expectedDueOn ||
        (cycle.obligation_id !== null && obligationIDs.has(cycle.obligation_id.toLowerCase()))) {
      throw new Error("The signed payment dates or obligations are inconsistent.");
    }
    if (cycle.obligation_id !== null) obligationIDs.add(cycle.obligation_id.toLowerCase());
    total += cycle.amount_minor;
    if (!Number.isSafeInteger(total)) throw new Error("The signed payment total is too large.");
  }
  if (total !== first.contract_total_amount_minor) {
    throw new Error("The signed payment cycles do not equal the contract total.");
  }
  return ordered;
}

/** Match the signed work projection to every validated installment before displaying it. */
export async function listDealPaymentCycleWork(
  client: SupabaseClient<Database>, dealId: string, cycles: DealPaymentCycle[],
): Promise<DealPaymentCycleWork[]> {
  if (!uuid.test(dealId) || cycles.length < 2 || cycles.length > MAX_DEAL_PAYMENT_INSTALLMENTS ||
      cycles.some((cycle) => !isDealPaymentCycle(cycle, dealId))) {
    throw new Error("The signed installment work could not be confirmed.");
  }
  const ordered = [...cycles].sort((a, b) => a.installment_sequence - b.installment_sequence);
  const pendingClient = client as unknown as SupabaseClient<PaymentRPCDatabase>;
  const { data, error } = await pendingClient.rpc("list_my_deal_payment_cycle_work", {
    p_deal_id: dealId.toLowerCase(), p_contract_version: ordered[0].contract_version,
  });
  if (error) throw error;
  if (!Array.isArray(data) || data.length !== ordered.length) {
    throw new Error("The signed installment work could not be confirmed.");
  }
  const rows = [...data].sort((a, b) => a.installment_sequence - b.installment_sequence);
  for (const [index, cycle] of ordered.entries()) {
    const row = rows[index];
    if (!row || typeof row.deal_id !== "string" || row.deal_id.toLowerCase() !== dealId.toLowerCase() ||
        cycle.installment_sequence !== index + 1 || cycle.installment_count !== ordered.length ||
        cycle.contract_version !== ordered[0].contract_version || row.contract_version !== cycle.contract_version ||
        row.installment_sequence !== cycle.installment_sequence || row.amount_minor !== cycle.amount_minor ||
        row.currency_code !== cycle.currency_code || row.due_on !== cycle.due_on ||
        !Array.isArray(row.work_titles) || row.work_titles.length !== cycle.deliverable_count ||
        row.work_titles.some((title) => typeof title !== "string" || title.trim().length === 0 || title.length > 120)) {
      throw new Error("The signed installment work could not be confirmed.");
    }
  }
  return rows;
}

/** A payment action needs a verified schedule and, for installments, verified assigned work. */
export function isPaymentCycleReadyForTestCheckout(
  cycles: DealPaymentCycle[] | null, work: DealPaymentCycleWork[] | null,
  details: DealPaymentPreflight | null,
): boolean {
  if (!cycles?.length || !details?.obligation_id || (cycles.length > 1 && !work)) return false;
  const cycle = cycles.find((item) => item.obligation_id === details.obligation_id);
  return !!cycle && cycle.cycle_state === "payment_due" &&
    cycle.deal_id === details.deal_id && cycle.contract_version === details.contract_version &&
    cycle.amount_minor === details.amount_minor && cycle.currency_code === details.currency_code;
}

function isBrandPaymentObligationSummary(value: unknown): value is BrandPaymentObligationSummary {
  if (typeof value !== "object" || value === null || Array.isArray(value)) return false;
  const row = value as Partial<BrandPaymentObligationSummary>;
  return typeof row.currency_code === "string" && /^[A-Z]{3}$/.test(row.currency_code) &&
    Number.isSafeInteger(row.awaiting_receipt_count) && row.awaiting_receipt_count! >= 0 &&
    typeof row.awaiting_receipt_amount_minor === "string" &&
    /^(0|[1-9][0-9]*)$/.test(row.awaiting_receipt_amount_minor) &&
    Number.isSafeInteger(row.returned_count) && row.returned_count! >= 0 &&
    typeof row.returned_amount_minor === "string" &&
    /^(0|[1-9][0-9]*)$/.test(row.returned_amount_minor);
}

/** Read-only, workspace-authorized totals; this never initiates a transfer. */
export async function getBrandPaymentObligationSummary(
  client: SupabaseClient<Database>,
  workspaceId: string,
): Promise<BrandPaymentObligationSummary[]> {
  if (!uuid.test(workspaceId)) throw new Error("Invalid Brand payment summary request.");
  const pendingClient = client as unknown as SupabaseClient<PaymentRPCDatabase>;
  const { data, error } = await pendingClient.rpc("get_brand_payment_obligation_summary", {
    p_workspace_id: workspaceId.toLowerCase(),
  });
  if (error) throw error;
  if (!Array.isArray(data) || !data.every(isBrandPaymentObligationSummary) ||
      new Set(data.map((row) => row.currency_code)).size !== data.length) {
    throw new Error("Brand payment summary could not be confirmed by the server.");
  }
  return data;
}

async function stripeTestPaymentIntentErrorCode(
  error: unknown,
  fallback: StripeTestPaymentIntentErrorCode = "unavailable",
): Promise<StripeTestPaymentIntentErrorCode> {
  const context = (error as { context?: unknown } | null)?.context;
  if (context instanceof Response) {
    try {
      const payload = await context.clone().json() as { error?: unknown };
      switch (payload?.error) {
        case "payment_intent_needs_reconciliation":
          return "needs_reconciliation";
        case "payment_intent_unavailable":
          return "not_eligible";
        case "brand_business_verification_required":
          return "brand_business_verification_required";
        case "brand_payment_permission_required":
          return "brand_payment_permission_required";
        case "test_payment_quote_unavailable":
          return "quote_unavailable";
        case "test_payment_collection_unavailable":
          return "collection_unavailable";
        default:
          return fallback;
      }
    } catch {
      return fallback;
    }
  }
  return fallback;
}

/**
 * Prepares or returns an unconfirmed Test-mode PaymentIntent for an existing
 * signed obligation. The endpoint never returns a client secret or collects funds.
 */
export async function prepareStripeTestPaymentIntent(
  client: SupabaseClient<Database>,
  input: {
    obligationId: string;
    amountMinor: number;
    currencyCode: string;
  },
): Promise<StripeTestPaymentIntentReceipt> {
  if (!stripeTestPaymentIntentPreviewEnabled()) {
    throw new StripeTestPaymentIntentError("unavailable");
  }
  if (!uuid.test(input.obligationId) || !Number.isSafeInteger(input.amountMinor) ||
      input.amountMinor < 1 || input.amountMinor > 99_999_999 ||
      !/^[A-Z]{3}$/.test(input.currencyCode)) {
    throw new StripeTestPaymentIntentError("not_eligible");
  }

  const { data, error } = await client.functions.invoke<unknown>(
    "stripe-test-payment-intent",
    { body: { obligation_id: input.obligationId.toLowerCase() } },
  );
  if (error) throw new StripeTestPaymentIntentError(await stripeTestPaymentIntentErrorCode(error));

  if (!data || typeof data !== "object" || Array.isArray(data)) {
    throw new StripeTestPaymentIntentError("unavailable");
  }
  const row = data as Record<string, unknown>;
  const expectedFields = new Set([
    "ok", "mode", "obligation_id", "payment_intent_id", "quote_id", "status",
    "amount_minor", "cosign_fee_minor", "stripe_processing_fee_minor", "brand_total_minor",
    "fee_schedule_reference", "currency_code",
  ]);
  if (Object.keys(row).length !== expectedFields.size ||
      Object.keys(row).some((field) => !expectedFields.has(field)) ||
      row.ok !== true || row.mode !== "test" ||
      typeof row.obligation_id !== "string" ||
      row.obligation_id.toLowerCase() !== input.obligationId.toLowerCase() ||
      typeof row.payment_intent_id !== "string" || !/^pi_[A-Za-z0-9]+$/.test(row.payment_intent_id) ||
      typeof row.quote_id !== "string" || !uuid.test(row.quote_id) ||
      row.status !== "requires_payment_method" || row.amount_minor !== input.amountMinor ||
      row.currency_code !== input.currencyCode ||
      !isValidBrandChargeBreakdown(row, input.amountMinor)) {
    throw new StripeTestPaymentIntentError("unavailable");
  }
  return row as StripeTestPaymentIntentReceipt;
}

/**
 * Requests a one-obligation, Staging Test-mode collection session. The short-lived
 * secret is validated against the signed server obligation and returned only to
 * the active caller; callers must not persist or log this value.
 */
export async function collectStripeTestPaymentIntent(
  client: SupabaseClient<Database>,
  input: {
    obligationId: string;
    amountMinor: number;
    currencyCode: string;
  },
): Promise<StripeTestPaymentCollectionSession> {
  if (!stripeTestPaymentCollectionPreviewEnabled()) {
    throw new StripeTestPaymentIntentError("collection_unavailable");
  }
  if (!uuid.test(input.obligationId) || !Number.isSafeInteger(input.amountMinor) ||
      input.amountMinor < 1 || input.amountMinor > 99_999_999 ||
      !/^[A-Z]{3}$/.test(input.currencyCode)) {
    throw new StripeTestPaymentIntentError("not_eligible");
  }

  const { data, error } = await client.functions.invoke<unknown>(
    "stripe-test-payment-intent",
    { body: { obligation_id: input.obligationId.toLowerCase(), action: "collect" } },
  );
  if (error) {
    throw new StripeTestPaymentIntentError(await stripeTestPaymentIntentErrorCode(
      error, "collection_unavailable",
    ));
  }

  if (!data || typeof data !== "object" || Array.isArray(data)) {
    throw new StripeTestPaymentIntentError("collection_unavailable");
  }
  const row = data as Record<string, unknown>;
  const expectedFields = new Set([
    "ok", "mode", "obligation_id", "payment_intent_id", "quote_id", "status", "amount_minor",
    "cosign_fee_minor", "stripe_processing_fee_minor", "brand_total_minor",
    "fee_schedule_reference", "currency_code", "client_secret", "publishable_key",
  ]);
  const paymentIntentID = row.payment_intent_id;
  const clientSecret = row.client_secret;
  if (Object.keys(row).length !== expectedFields.size ||
      Object.keys(row).some((field) => !expectedFields.has(field)) ||
      row.ok !== true || row.mode !== "test" ||
      typeof row.obligation_id !== "string" ||
      row.obligation_id.toLowerCase() !== input.obligationId.toLowerCase() ||
      typeof paymentIntentID !== "string" || !/^pi_[A-Za-z0-9]+$/.test(paymentIntentID) ||
      typeof row.quote_id !== "string" || !uuid.test(row.quote_id) ||
      (row.status !== "requires_payment_method" && row.status !== "requires_action") ||
      row.amount_minor !== input.amountMinor || row.currency_code !== input.currencyCode ||
      !isValidBrandChargeBreakdown(row, input.amountMinor) ||
      typeof clientSecret !== "string" ||
      !new RegExp("^" + paymentIntentID + "_secret_[A-Za-z0-9_]+$").test(clientSecret) ||
      typeof row.publishable_key !== "string" || !/^pk_test_[A-Za-z0-9]+$/.test(row.publishable_key)) {
    throw new StripeTestPaymentIntentError("collection_unavailable");
  }
  return row as StripeTestPaymentCollectionSession;
}

/** Loads a read-only, safe projection of one deal's private payment history. */
export async function listDealPaymentEventHistory(
  client: SupabaseClient<Database>,
  input: { dealId: string; beforeEventId?: number | null; limit?: number },
): Promise<DealPaymentHistoryPage> {
  const beforeEventId = input.beforeEventId ?? null;
  const limit = input.limit ?? 25;
  if (!uuid.test(input.dealId) ||
      (beforeEventId !== null && (!Number.isSafeInteger(beforeEventId) || beforeEventId < 1)) ||
      !Number.isSafeInteger(limit) || limit < 1 || limit > 50) {
    throw new Error("Invalid payment history request.");
  }
  const pendingClient = client as unknown as SupabaseClient<PaymentRPCDatabase>;
  const { data, error } = await pendingClient.rpc("list_deal_payment_event_history", {
    p_deal_id: input.dealId.toLowerCase(),
    p_before_event_id: beforeEventId,
    p_limit: limit,
  });
  if (error) throw error;
  if (!Array.isArray(data) || data.length > limit ||
      !data.every((row: DealPaymentHistoryEvent) => isPaymentHistoryEvent(row, input.dealId))) {
    throw new Error("Payment history could not be confirmed by the server.");
  }
  const ids = data.map((row: DealPaymentHistoryEvent) => row.event_id);
  const flags = data.map((row: DealPaymentHistoryEvent) => row.has_more);
  if (new Set(ids).size !== ids.length ||
      ids.some((id: number, index: number) => index > 0 && ids[index - 1] <= id) ||
      new Set(flags).size > 1 ||
      (beforeEventId !== null && ids.some((id: number) => id >= beforeEventId))) {
    throw new Error("Payment history could not be confirmed by the server.");
  }
  const events = (data as DealPaymentHistoryEvent[]).map((row) => ({
    event_id: row.event_id,
    deal_id: row.deal_id,
    event_type: row.event_type,
    occurred_at: row.occurred_at,
    recorded_at: row.recorded_at,
    has_more: row.has_more,
  }));
  return {
    events,
    hasMore: events[0]?.has_more ?? false,
    nextBeforeEventId: events.at(-1)?.event_id ?? null,
  };
}

export async function createDealPaymentObligation(
  client: SupabaseClient<Database>,
  attempt: {
    dealId: string;
    expectedContractVersion: number;
    requestId: string;
  },
): Promise<DealPaymentObligation> {
  if (!uuid.test(attempt.dealId) || !uuid.test(attempt.requestId) ||
      !Number.isSafeInteger(attempt.expectedContractVersion) ||
      attempt.expectedContractVersion < 1) {
    throw new Error("Invalid deal payment request.");
  }
  const pendingClient = client as unknown as SupabaseClient<PaymentRPCDatabase>;
  const { data, error } = await pendingClient.rpc("create_deal_payment_obligation", {
    p_deal_id: attempt.dealId.toLowerCase(),
    p_expected_contract_version: attempt.expectedContractVersion,
    p_request_id: attempt.requestId.toLowerCase(),
  });
  if (error) throw error;
  if (!Array.isArray(data) || data.length !== 1 ||
      !isDealPaymentObligation(data[0], attempt.dealId)) {
    throw new Error("The payment obligation was not confirmed by the server.");
  }
  return data[0];
}

function isCompletionResult(
  value: DealCompletionResult,
  expectedDealId: string,
  action: "mark" | "approve",
): boolean {
  if (!uuid.test(value.deal_id) || value.deal_id.toLowerCase() !== expectedDealId.toLowerCase() ||
      !dealStages.has(value.resulting_stage) || !dealStages.has(value.current_stage) ||
      !Number.isSafeInteger(value.contract_version) || value.contract_version < 1) return false;
  if (action === "mark") return value.resulting_stage === "creator_marked_complete" &&
    value.obligation_id === null && value.payment_blocker === null;
  if (value.resulting_stage === "payment_due") {
    return typeof value.obligation_id === "string" && uuid.test(value.obligation_id) &&
      value.payment_blocker === null;
  }
  return value.resulting_stage === "approved" && value.obligation_id === null &&
    value.payment_blocker === "unsupported_contract_payment_terms";
}

/** Creator request; the server verifies all pinned deliverables and signed terms. */
export async function markDealCompletion(
  client: SupabaseClient<Database>, attempt: { dealId: string; requestId: string },
): Promise<DealCompletionResult> {
  if (!uuid.test(attempt.dealId) || !uuid.test(attempt.requestId)) {
    throw new Error("Invalid deal completion request.");
  }
  const pendingClient = client as unknown as SupabaseClient<PaymentRPCDatabase>;
  const { data, error } = await pendingClient.rpc("mark_deal_completion", {
    p_deal_id: attempt.dealId.toLowerCase(),
    p_expected_stage: "in_progress",
    p_request_id: attempt.requestId.toLowerCase(),
  });
  if (error) throw error;
  const row = Array.isArray(data) ? data[0] as DealCompletionResult | undefined : undefined;
  if (!Array.isArray(data) || data.length !== 1 || !row ||
      !isCompletionResult({ ...row, obligation_id: null, payment_blocker: null }, attempt.dealId, "mark")) {
    throw new Error("Completion was not confirmed by the server.");
  }
  return { ...row, obligation_id: null, payment_blocker: null };
}

/** Brand approval creates a payment obligation only for supported signed terms. */
export async function approveDealCompletion(
  client: SupabaseClient<Database>, attempt: { dealId: string; requestId: string },
): Promise<DealCompletionResult> {
  if (!uuid.test(attempt.dealId) || !uuid.test(attempt.requestId)) {
    throw new Error("Invalid deal completion request.");
  }
  const pendingClient = client as unknown as SupabaseClient<PaymentRPCDatabase>;
  const { data, error } = await pendingClient.rpc("approve_deal_completion", {
    p_deal_id: attempt.dealId.toLowerCase(),
    p_expected_stage: "creator_marked_complete",
    p_request_id: attempt.requestId.toLowerCase(),
  });
  if (error) throw error;
  if (!Array.isArray(data) || data.length !== 1 ||
      !isCompletionResult(data[0], attempt.dealId, "approve")) {
    throw new Error("Completion approval was not confirmed by the server.");
  }
  return data[0];
}

export async function recordBrandPaymentSubmission(
  client: SupabaseClient<Database>,
  attempt: { dealId: string; expectedVersion: number; requestId: string },
): Promise<BrandPaymentSubmissionResult> {
  validateMutationAttempt(attempt);
  const pendingClient = client as unknown as SupabaseClient<PaymentRPCDatabase>;
  const { data, error } = await pendingClient.rpc("record_brand_payment_submission", {
    p_deal_id: attempt.dealId.toLowerCase(),
    p_expected_version: attempt.expectedVersion,
    p_request_id: attempt.requestId.toLowerCase(),
  });
  if (error) throw error;
  if (!Array.isArray(data) || data.length !== 1) {
    throw new Error("The payment submission report was not confirmed by the server.");
  }
  const row = data[0];
  if (!uuid.test(row.obligation_id) || !uuid.test(row.deal_id) ||
      row.deal_id.toLowerCase() !== attempt.dealId.toLowerCase() ||
      !fundingStatuses.has(row.funding_status) ||
      row.submission_status !== "brand_reported_sent" ||
      !Number.isSafeInteger(row.payment_version) || row.payment_version <= 1 ||
      !isPaymentTimestamp(row.brand_submitted_at)) {
    throw new Error("The payment submission report was not confirmed by the server.");
  }
  return row;
}

/** Cancels only the Brand's report; this cannot cancel an external transfer. */
export async function recordBrandPaymentSubmissionCancellation(
  client: SupabaseClient<Database>,
  attempt: { dealId: string; expectedVersion: number; requestId: string },
): Promise<BrandPaymentSubmissionCancellationResult> {
  validateMutationAttempt(attempt);
  const pendingClient = client as unknown as SupabaseClient<PaymentRPCDatabase>;
  const { data, error } = await pendingClient.rpc(
    "record_brand_payment_submission_cancellation",
    {
      p_deal_id: attempt.dealId.toLowerCase(),
      p_expected_version: attempt.expectedVersion,
      p_request_id: attempt.requestId.toLowerCase(),
    },
  );
  if (error) throw error;
  if (!Array.isArray(data) || data.length !== 1) {
    throw new Error("The payment cancellation report was not confirmed by the server.");
  }
  const row = data[0];
  if (!uuid.test(row.obligation_id) || !uuid.test(row.deal_id) ||
      row.deal_id.toLowerCase() !== attempt.dealId.toLowerCase() ||
      !fundingStatuses.has(row.funding_status) ||
      row.submission_status !== "brand_reported_cancelled" ||
      !Number.isSafeInteger(row.payment_version) || row.payment_version <= 1 ||
      !isPaymentTimestamp(row.brand_submission_cancelled_at)) {
    throw new Error("The payment cancellation report was not confirmed by the server.");
  }
  return row;
}

