/**
 * Provider-neutral payment lifecycle decisions.
 *
 * These helpers prepare or assess commands; they do not authorize a user,
 * persist a ledger entry, contact a processor, move money, or infer custody.
 * The caller must apply each accepted command transactionally against current
 * server state and preserve its idempotency key.
 */

import type {
  ContractDerivedPaymentMoney,
  PaymentFundingEvidence,
  PaymentMoney,
  ServerAuthorizedWithdrawalMoney,
} from "./policy";
import {
  assessWithdrawalRequest,
  comparePaymentTimestamps,
  creatorPaymentStageFromEvidence,
  isValidPaymentTimestamp,
} from "./policy";
import type { PaymentStatus } from "./presentation";

const UUID_PATTERN = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;

export type PaymentLifecycleSnapshot = Readonly<{
  paymentId: string;
  currencyCode: string;
  status: PaymentStatus;
  version: number;
  /** True once any withdrawal request has been recorded for this obligation. */
  withdrawalEverRequested: boolean;
  fundingEvidence: PaymentFundingEvidence;
}>;

export type PaymentCommandContext = Readonly<{
  expectedVersion: number;
  /** Create once and retain unchanged across an uncertain retry. */
  requestId: string;
}>;

export type PaymentCommandFailure =
  | "invalid_payment"
  | "invalid_command_context"
  | "stale_version"
  | "invalid_state"
  | "invalid_contract_terms"
  | "withdrawal_already_started"
  | "invalid_money"
  | "provider_unavailable"
  | "minimum_not_configured"
  | "below_minimum"
  | "exceeds_available"
  | "currency_mismatch"
  | "invalid_adjustment"
  | "adjustment_requires_withdrawn_payment";

export type PaymentCommandResult<T> =
  | Readonly<{ allowed: true; command: T }>
  | Readonly<{ allowed: false; reason: PaymentCommandFailure }>;

export type SubmitContractPaymentCommand = Readonly<{
  kind: "submit_contract_payment";
  paymentId: string;
  contractVersionId: string;
  /** Immutable amount resolved from the signed contract by trusted server code. */
  amount: ContractDerivedPaymentMoney;
  submittedAt: string;
  fundingEvidence: PaymentFundingEvidence;
  nextStatus: "awaiting_funding";
  actor: "brand";
  expectedVersion: number;
  requestId: string;
}>;

export type SignedContractPaymentTerms = Readonly<{
  status: "signed";
  versionId: string;
  paymentAmount: ContractDerivedPaymentMoney;
}>;

/**
 * Prepare a Brand payment submission using the signed contract's locked amount.
 * The caller must independently authorize the Brand and resolve the marked
 * amount/version from trusted server data.
 */
export function prepareContractPaymentSubmission(input: {
  payment: PaymentLifecycleSnapshot;
  contract: SignedContractPaymentTerms;
  submittedAt: string;
  context: PaymentCommandContext;
}): PaymentCommandResult<SubmitContractPaymentCommand> {
  const precondition = validateSnapshotAndContext(input.payment, input.context);
  if (precondition) return { allowed: false, reason: precondition };
  if ((input.payment.status !== "payment_due" && input.payment.status !== "overdue") ||
      input.payment.fundingEvidence.brandSubmittedAt !== null ||
      input.payment.fundingEvidence.processorFundsReceivedAt !== null ||
      input.payment.fundingEvidence.processorClearedAt !== null) {
    return { allowed: false, reason: "invalid_state" };
  }
  if (input.contract?.status !== "signed" || !isNonEmptyIdentifier(input.contract.versionId) ||
      !isValidMoney(input.contract.paymentAmount) || input.contract.paymentAmount.amountMinor <= 0 ||
      input.contract.paymentAmount.currencyCode !== input.payment.currencyCode ||
      !isValidPaymentTimestamp(input.submittedAt)) {
    return { allowed: false, reason: "invalid_contract_terms" };
  }
  return {
    allowed: true,
    command: {
      kind: "submit_contract_payment",
      paymentId: input.payment.paymentId,
      contractVersionId: input.contract.versionId,
      amount: input.contract.paymentAmount,
      submittedAt: input.submittedAt,
      fundingEvidence: { ...input.payment.fundingEvidence, brandSubmittedAt: input.submittedAt },
      nextStatus: "awaiting_funding",
      actor: "brand",
      ...input.context,
    },
  };
}

export type CancelPreWithdrawalPaymentCommand = Readonly<{
  kind: "cancel_pre_withdrawal_payment";
  paymentId: string;
  expectedVersion: number;
  requestId: string;
}>;

/** A Brand can cancel a submitted payment only before any withdrawal request. */
export function preparePreWithdrawalCancellation(input: {
  payment: PaymentLifecycleSnapshot;
  context: PaymentCommandContext;
}): PaymentCommandResult<CancelPreWithdrawalPaymentCommand> {
  const precondition = validateSnapshotAndContext(input.payment, input.context);
  if (precondition) return { allowed: false, reason: precondition };
  if (input.payment.withdrawalEverRequested) {
    return { allowed: false, reason: "withdrawal_already_started" };
  }
  if (input.payment.status !== "awaiting_funding" && input.payment.status !== "pending" &&
      input.payment.status !== "available") {
    return { allowed: false, reason: "invalid_state" };
  }
  return {
    allowed: true,
    command: {
      kind: "cancel_pre_withdrawal_payment",
      paymentId: input.payment.paymentId,
      ...input.context,
    },
  };
}

export type WalletWithdrawalSnapshot = Readonly<{
  walletId: string;
  version: number;
  availableBalance: PaymentMoney;
}>;

export type RequestWalletWithdrawalCommand = Readonly<{
  kind: "request_wallet_withdrawal";
  walletId: string;
  amount: ServerAuthorizedWithdrawalMoney;
  /** null means the selected processor's fee is unknown. */
  processorFee: PaymentMoney | null;
  nextStatus: "requested";
  expectedVersion: number;
  requestId: string;
}>;

/** UX/domain preflight only; the server must reserve funds and repeat all checks. */
export function prepareWalletWithdrawal(input: {
  wallet: WalletWithdrawalSnapshot;
  amount: ServerAuthorizedWithdrawalMoney;
  minimumWithdrawal: PaymentMoney | null;
  processorFee: PaymentMoney | null;
  providerConfigured: boolean;
  context: PaymentCommandContext;
}): PaymentCommandResult<RequestWalletWithdrawalCommand> {
  if (!isNonEmptyIdentifier(input.wallet?.walletId) ||
      typeof input.wallet.version !== "number" || !Number.isSafeInteger(input.wallet.version) ||
      input.wallet.version <= 0 || !isValidMoney(input.wallet.availableBalance)) {
    return { allowed: false, reason: "invalid_payment" };
  }
  if (!isValidCommandContext(input.context)) {
    return { allowed: false, reason: "invalid_command_context" };
  }
  if (input.context.expectedVersion !== input.wallet.version) {
    return { allowed: false, reason: "stale_version" };
  }

  const eligibility = assessWithdrawalRequest({
    amount: input.amount,
    availableBalance: input.wallet.availableBalance,
    minimumWithdrawal: input.minimumWithdrawal,
    processorFee: input.processorFee,
    providerConfigured: input.providerConfigured,
  });
  if (!eligibility.allowed) {
    switch (eligibility.reason) {
      case "invalid_amount": return { allowed: false, reason: "invalid_money" };
      case "invalid_policy": return { allowed: false, reason: "invalid_money" };
      case "provider_unavailable": return { allowed: false, reason: "provider_unavailable" };
      case "minimum_not_configured": return { allowed: false, reason: "minimum_not_configured" };
      case "currency_mismatch": return { allowed: false, reason: "currency_mismatch" };
      case "below_minimum": return { allowed: false, reason: "below_minimum" };
      case "exceeds_available": return { allowed: false, reason: "exceeds_available" };
    }
  }

  return {
    allowed: true,
    command: {
      kind: "request_wallet_withdrawal",
      walletId: input.wallet.walletId,
      amount: input.amount,
      processorFee: eligibility.processorFee,
      nextStatus: "requested",
      ...input.context,
    },
  };
}

/**
 * Adjustments are new immutable records attached to a successfully withdrawn
 * transaction. A debit here is an accounting correction only; this helper does
 * not initiate a bank debit or alter the original transaction.
 */
export type PaymentAdjustmentCommand = Readonly<{
  kind: "append_payment_adjustment";
  adjustmentId: string;
  originalPaymentId: string;
  direction: "credit" | "debit";
  amount: PaymentMoney;
  reason: string;
  effect: "append_only_record";
  expectedVersion: number;
  requestId: string;
}>;

export function preparePaymentAdjustment(input: {
  originalPayment: PaymentLifecycleSnapshot;
  adjustmentId: string;
  direction: "credit" | "debit";
  amount: PaymentMoney;
  reason: string;
  context: PaymentCommandContext;
}): PaymentCommandResult<PaymentAdjustmentCommand> {
  const precondition = validateSnapshotAndContext(input.originalPayment, input.context);
  if (precondition) return { allowed: false, reason: precondition };
  if (input.originalPayment.status !== "withdrawn" &&
      input.originalPayment.status !== "partially_withdrawn") {
    return { allowed: false, reason: "adjustment_requires_withdrawn_payment" };
  }
  if (!UUID_PATTERN.test(input.adjustmentId) ||
      (input.direction !== "credit" && input.direction !== "debit") ||
      !isValidMoney(input.amount) || input.amount.amountMinor <= 0 ||
      input.amount.currencyCode !== input.originalPayment.currencyCode) {
    return { allowed: false, reason: "invalid_adjustment" };
  }
  const reason = input.reason.trim();
  if (reason.length === 0 || reason.length > 1_000) {
    return { allowed: false, reason: "invalid_adjustment" };
  }
  return {
    allowed: true,
    command: {
      kind: "append_payment_adjustment",
      adjustmentId: input.adjustmentId,
      originalPaymentId: input.originalPayment.paymentId,
      direction: input.direction,
      amount: input.amount,
      reason,
      effect: "append_only_record",
      ...input.context,
    },
  };
}

export type CanonicalPaymentProviderEventKind =
  | "funds_received"
  | "funds_cleared"
  | "funding_returned_to_brand";

declare const verifiedProviderEvidenceBrand: unique symbol;

/** Construct only after a server adapter verifies the selected provider event. */
export type VerifiedPaymentProviderEvidence = Readonly<{
  eventId: string;
  kind: CanonicalPaymentProviderEventKind;
  occurredAt: string;
  readonly [verifiedProviderEvidenceBrand]: true;
}>;

/** A previously committed provider event, used to verify an exact replay. */
export type RecordedPaymentProviderEvidence = Readonly<{
  eventId: string;
  kind: CanonicalPaymentProviderEventKind;
  occurredAt: string;
}>;

export type ApplyPaymentProviderEvidenceResult =
  | Readonly<{
      allowed: true;
      duplicate: true;
      status: PaymentStatus;
      fundingEvidence: PaymentFundingEvidence;
    }>
  | Readonly<{
      allowed: true;
      duplicate: false;
      status: PaymentStatus;
      fundingEvidence: PaymentFundingEvidence;
      expectedVersion: number;
      providerEventId: string;
    }>
  | Readonly<{
      allowed: false;
      reason:
        | "invalid_payment"
        | "invalid_provider_event"
        | "invalid_timestamp"
        | "evidence_out_of_order"
        | "invalid_state"
        | "invalid_existing_evidence";
    }>;

/**
 * Apply one normalized, verified provider event at a time. Receipt cannot be
 * skipped, clearing cannot precede receipt, and a payment cannot be returned
 * to Brand after it became available or a Creator withdrawal was requested.
 * Reusing an event ID with a changed normalized payload fails closed.
 */
export function assessPaymentProviderEvidence(input: {
  payment: PaymentLifecycleSnapshot;
  event: VerifiedPaymentProviderEvidence;
  seenProviderEvents: readonly RecordedPaymentProviderEvidence[];
}): ApplyPaymentProviderEvidenceResult {
  if (!isValidSnapshot(input.payment)) return { allowed: false, reason: "invalid_payment" };
  if (!isValidVerifiedProviderEvent(input.event)) {
    return { allowed: false, reason: "invalid_provider_event" };
  }
  if (!Array.isArray(input.seenProviderEvents) ||
      input.seenProviderEvents.some((record) => !isValidRecordedProviderEvent(record)) ||
      new Set(input.seenProviderEvents.map((record) => record.eventId)).size !== input.seenProviderEvents.length) {
    return { allowed: false, reason: "invalid_provider_event" };
  }

  let currentStage;
  try {
    currentStage = creatorPaymentStageFromEvidence(input.payment.fundingEvidence);
  } catch {
    return { allowed: false, reason: "invalid_existing_evidence" };
  }
  const recordedEvent = input.seenProviderEvents.find((record) => record.eventId === input.event.eventId);
  if (recordedEvent && (recordedEvent.kind !== input.event.kind ||
      recordedEvent.occurredAt !== input.event.occurredAt)) {
    return { allowed: false, reason: "invalid_provider_event" };
  }
  if (recordedEvent) {
    return {
      allowed: true,
      duplicate: true,
      status: input.payment.status,
      fundingEvidence: input.payment.fundingEvidence,
    };
  }

  const eventEvidence = input.payment.fundingEvidence;
  if (input.event.kind === "funds_received") {
    if (input.payment.status !== "awaiting_funding" || currentStage !== "awaiting_funding" ||
        eventEvidence.brandSubmittedAt === null ||
        eventEvidence.processorFundsReceivedAt !== null ||
        eventEvidence.processorClearedAt !== null) {
      return { allowed: false, reason: "invalid_state" };
    }
    if (comparePaymentTimestamps(input.event.occurredAt, eventEvidence.brandSubmittedAt) === null) {
      return { allowed: false, reason: "invalid_timestamp" };
    }
    if (comparePaymentTimestamps(input.event.occurredAt, eventEvidence.brandSubmittedAt) === -1) {
      return { allowed: false, reason: "evidence_out_of_order" };
    }
    return {
      allowed: true,
      duplicate: false,
      status: "pending",
      fundingEvidence: { ...eventEvidence, processorFundsReceivedAt: input.event.occurredAt },
      expectedVersion: input.payment.version,
      providerEventId: input.event.eventId,
    };
  }

  if (input.event.kind === "funds_cleared") {
    if (input.payment.status !== "pending" || currentStage !== "pending" ||
        eventEvidence.processorFundsReceivedAt === null ||
        eventEvidence.processorClearedAt !== null) {
      return { allowed: false, reason: "invalid_state" };
    }
    if (comparePaymentTimestamps(input.event.occurredAt, eventEvidence.processorFundsReceivedAt) === null) {
      return { allowed: false, reason: "invalid_timestamp" };
    }
    if (comparePaymentTimestamps(input.event.occurredAt, eventEvidence.processorFundsReceivedAt) === -1) {
      return { allowed: false, reason: "evidence_out_of_order" };
    }
    return {
      allowed: true,
      duplicate: false,
      status: "available",
      fundingEvidence: { ...eventEvidence, processorClearedAt: input.event.occurredAt },
      expectedVersion: input.payment.version,
      providerEventId: input.event.eventId,
    };
  }

  if ((input.payment.status !== "awaiting_funding" && input.payment.status !== "pending") ||
      input.payment.withdrawalEverRequested || eventEvidence.brandSubmittedAt === null ||
      currentStage === "not_submitted" || currentStage === "available") {
    return { allowed: false, reason: "invalid_state" };
  }
  if (comparePaymentTimestamps(input.event.occurredAt, eventEvidence.brandSubmittedAt) === null) {
    return { allowed: false, reason: "invalid_timestamp" };
  }
  if (comparePaymentTimestamps(input.event.occurredAt, eventEvidence.brandSubmittedAt) === -1 ||
      (eventEvidence.processorFundsReceivedAt !== null &&
        comparePaymentTimestamps(input.event.occurredAt, eventEvidence.processorFundsReceivedAt) === -1)) {
    return { allowed: false, reason: "evidence_out_of_order" };
  }
  return {
    allowed: true,
    duplicate: false,
    status: "failed_returned_to_brand",
    fundingEvidence: eventEvidence,
    expectedVersion: input.payment.version,
    providerEventId: input.event.eventId,
  };
}

/**
 * Allowed non-provider payment transitions. Funding moves use verified events.
 * Processor-specific withdrawal acknowledgement/completion and dispute states
 * stay behind the selected adapter/legal policy; no transition is guessed here.
 */
export type PaymentLifecycleActor = "system" | "brand" | "creator";

export type PaymentStatusTransitionCommand = Readonly<{
  kind: "transition_payment_status";
  paymentId: string;
  from: PaymentStatus;
  to: PaymentStatus;
  actor: PaymentLifecycleActor;
  expectedVersion: number;
  requestId: string;
}>;

export function preparePaymentStatusTransition(input: {
  payment: PaymentLifecycleSnapshot;
  to: PaymentStatus;
  actor: PaymentLifecycleActor;
  context: PaymentCommandContext;
}): PaymentCommandResult<PaymentStatusTransitionCommand> {
  const precondition = validateSnapshotAndContext(input.payment, input.context);
  if (precondition) return { allowed: false, reason: precondition };

  const from = input.payment.status;
  const permitted =
    (from === "scheduled" && input.to === "payment_due" && input.actor === "system") ||
    (from === "payment_due" && input.to === "overdue" && input.actor === "system") ||
    ((from === "awaiting_funding" || from === "pending" || from === "available") &&
      input.to === "canceled_before_withdrawal" && input.actor === "brand" &&
      !input.payment.withdrawalEverRequested);

  if (!permitted) {
    if (input.to === "canceled_before_withdrawal" && input.payment.withdrawalEverRequested) {
      return { allowed: false, reason: "withdrawal_already_started" };
    }
    return { allowed: false, reason: "invalid_state" };
  }

  return {
    allowed: true,
    command: {
      kind: "transition_payment_status",
      paymentId: input.payment.paymentId,
      from,
      to: input.to,
      actor: input.actor,
      ...input.context,
    },
  };
}

function validateSnapshotAndContext(
  payment: PaymentLifecycleSnapshot,
  context: PaymentCommandContext,
): PaymentCommandFailure | null {
  if (!isValidSnapshot(payment)) return "invalid_payment";
  if (!isValidCommandContext(context)) return "invalid_command_context";
  if (context.expectedVersion !== payment.version) return "stale_version";
  return null;
}

function isValidSnapshot(value: unknown): value is PaymentLifecycleSnapshot {
  if (typeof value !== "object" || value === null) return false;
  const snapshot = value as Partial<PaymentLifecycleSnapshot>;
  const basicFieldsValid = isNonEmptyIdentifier(snapshot.paymentId) &&
    typeof snapshot.currencyCode === "string" && /^[A-Z]{3}$/.test(snapshot.currencyCode) &&
    typeof snapshot.status === "string" && PAYMENT_STATUSES.has(snapshot.status) &&
    typeof snapshot.version === "number" && Number.isSafeInteger(snapshot.version) && snapshot.version > 0 &&
    typeof snapshot.withdrawalEverRequested === "boolean" &&
    isPaymentFundingEvidence(snapshot.fundingEvidence);
  if (!basicFieldsValid || !snapshot.fundingEvidence) return false;

  let fundingStage;
  try {
    fundingStage = creatorPaymentStageFromEvidence(snapshot.fundingEvidence);
  } catch {
    return false;
  }
  if ((snapshot.status === "scheduled" || snapshot.status === "payment_due" ||
       snapshot.status === "overdue") &&
      fundingStage !== "not_submitted") return false;
  if (snapshot.status === "awaiting_funding" && fundingStage !== "awaiting_funding") return false;
  if (snapshot.status === "pending" && fundingStage !== "pending") return false;
  if ((snapshot.status === "available" || snapshot.status === "withdrawal_requested" ||
       snapshot.status === "withdrawal_processing" || snapshot.status === "partially_withdrawn" ||
       snapshot.status === "withdrawn") &&
      fundingStage !== "available") return false;
  if ((snapshot.status === "withdrawal_requested" || snapshot.status === "withdrawal_processing" ||
       snapshot.status === "partially_withdrawn" || snapshot.status === "withdrawn") &&
      !snapshot.withdrawalEverRequested) return false;
  if ((snapshot.status === "scheduled" || snapshot.status === "payment_due" ||
       snapshot.status === "overdue" || snapshot.status === "awaiting_funding" ||
       snapshot.status === "pending" ||
       snapshot.status === "failed_returned_to_brand" ||
       snapshot.status === "canceled_before_withdrawal") && snapshot.withdrawalEverRequested) return false;
  if (snapshot.status === "failed_returned_to_brand" &&
      fundingStage !== "awaiting_funding" && fundingStage !== "pending") return false;
  if (snapshot.status === "canceled_before_withdrawal" &&
      fundingStage !== "awaiting_funding" && fundingStage !== "pending" &&
      fundingStage !== "available") return false;
  // Disputes and adjustment records need their own server-backed event model.
  // They are displayable, but are not valid obligation snapshots for mutation.
  if (snapshot.status === "adjusted" || snapshot.status === "disputed") return false;
  return true;
}

function isValidCommandContext(value: unknown): value is PaymentCommandContext {
  if (typeof value !== "object" || value === null) return false;
  const context = value as Partial<PaymentCommandContext>;
  return typeof context.expectedVersion === "number" && Number.isSafeInteger(context.expectedVersion) &&
    context.expectedVersion > 0 && typeof context.requestId === "string" &&
    UUID_PATTERN.test(context.requestId);
}

function isPaymentFundingEvidence(value: unknown): value is PaymentFundingEvidence {
  if (typeof value !== "object" || value === null) return false;
  const evidence = value as Partial<PaymentFundingEvidence>;
  return [evidence.brandSubmittedAt, evidence.processorFundsReceivedAt, evidence.processorClearedAt]
    .every((timestamp) => timestamp === null || isValidPaymentTimestamp(timestamp));
}

function isValidVerifiedProviderEvent(value: unknown): value is VerifiedPaymentProviderEvidence {
  if (typeof value !== "object" || value === null) return false;
  const event = value as Partial<VerifiedPaymentProviderEvidence>;
  return isNonEmptyIdentifier(event.eventId) &&
    (event.kind === "funds_received" || event.kind === "funds_cleared" ||
      event.kind === "funding_returned_to_brand") &&
    isValidPaymentTimestamp(event.occurredAt);
}

function isValidRecordedProviderEvent(value: unknown): value is RecordedPaymentProviderEvidence {
  if (typeof value !== "object" || value === null) return false;
  const event = value as Partial<RecordedPaymentProviderEvidence>;
  return isNonEmptyIdentifier(event.eventId) &&
    (event.kind === "funds_received" || event.kind === "funds_cleared" ||
      event.kind === "funding_returned_to_brand") &&
    isValidPaymentTimestamp(event.occurredAt);
}

function isNonEmptyIdentifier(value: unknown): value is string {
  return typeof value === "string" && value.trim().length > 0;
}

function isValidMoney(value: unknown): value is PaymentMoney {
  if (typeof value !== "object" || value === null) return false;
  const money = value as Partial<PaymentMoney>;
  return typeof money.amountMinor === "number" && Number.isSafeInteger(money.amountMinor) &&
    money.amountMinor >= 0 && typeof money.currencyCode === "string" &&
    /^[A-Z]{3}$/.test(money.currencyCode);
}

const PAYMENT_STATUSES = new Set<PaymentStatus>([
  "scheduled",
  "payment_due",
  "overdue",
  "awaiting_funding",
  "pending",
  "available",
  "withdrawal_requested",
  "withdrawal_processing",
  "partially_withdrawn",
  "withdrawn",
  "failed_returned_to_brand",
  "canceled_before_withdrawal",
  "adjusted",
  "disputed",
]);
