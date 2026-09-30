/**
 * Provider-neutral payment rules. This module does not store balances or move
 * money; callers must pass canonical server data and server-configured policy.
 */

export type PaymentMoney = Readonly<{
  amountMinor: number;
  currencyCode: string;
}>;

/** Compile-time markers for values resolved or authorized by trusted server code. */
export type ContractDerivedPaymentMoney = PaymentMoney & {
  readonly __contractDerivedPaymentMoney: unique symbol;
};
export type ServerAuthorizedWithdrawalMoney = PaymentMoney & {
  readonly __serverAuthorizedWithdrawalMoney: unique symbol;
};

export type PaymentFundingEvidence = Readonly<{
  /** Set only after the server confirms that the Brand submitted the obligation. */
  brandSubmittedAt: string | null;
  /** Set only from verified processor evidence that funds were actually received/captured. */
  processorFundsReceivedAt: string | null;
  /** Set only when the server confirms that funds cleared to the Creator. */
  processorClearedAt: string | null;
}>;

export type CreatorPaymentStage =
  | "not_submitted"
  | "awaiting_funding"
  | "pending"
  | "available";

export function creatorPaymentStageFromEvidence(
  evidence: PaymentFundingEvidence,
): CreatorPaymentStage {
  if (typeof evidence !== "object" || evidence === null) {
    throw new TypeError("Payment evidence is unavailable.");
  }
  const submitted = isTimestampOrNull(evidence.brandSubmittedAt);
  const funded = isTimestampOrNull(evidence.processorFundsReceivedAt);
  const cleared = isTimestampOrNull(evidence.processorClearedAt);
  if (!submitted || !funded || !cleared) {
    throw new TypeError("Payment evidence contains an invalid timestamp.");
  }
  if (!evidence.brandSubmittedAt) {
    if (evidence.processorFundsReceivedAt || evidence.processorClearedAt) {
      throw new TypeError("Processor evidence cannot precede Brand submission.");
    }
    return "not_submitted";
  }
  if (!evidence.processorFundsReceivedAt) {
    if (evidence.processorClearedAt) {
      throw new TypeError("Funds cannot clear before the processor confirms receipt.");
    }
    return "awaiting_funding";
  }
  if (Date.parse(evidence.processorFundsReceivedAt) < Date.parse(evidence.brandSubmittedAt)) {
    throw new TypeError("Processor receipt cannot precede Brand submission.");
  }
  if (evidence.processorClearedAt &&
      Date.parse(evidence.processorClearedAt) < Date.parse(evidence.processorFundsReceivedAt)) {
    throw new TypeError("Funds cannot clear before processor receipt.");
  }
  return evidence.processorClearedAt ? "available" : "pending";
}

export type WithdrawalEligibility =
  | Readonly<{
      allowed: true;
      amount: PaymentMoney;
      /** null means the processor fee is unknown, not that the fee is zero. */
      processorFee: PaymentMoney | null;
    }>
  | Readonly<{
      allowed: false;
      reason:
        | "invalid_amount"
        | "invalid_policy"
        | "provider_unavailable"
        | "minimum_not_configured"
        | "currency_mismatch"
        | "below_minimum"
        | "exceeds_available";
    }>;

/** UX preflight only. The server must repeat eligibility and balance checks before a payout. */
export function assessWithdrawalRequest(input: {
  amount: PaymentMoney;
  availableBalance: PaymentMoney;
  minimumWithdrawal: PaymentMoney | null;
  processorFee: PaymentMoney | null;
  providerConfigured: boolean;
}): WithdrawalEligibility {
  if (typeof input !== "object" || input === null) {
    return { allowed: false, reason: "invalid_amount" };
  }
  if (typeof input.providerConfigured !== "boolean") {
    return { allowed: false, reason: "invalid_policy" };
  }
  if (!isValidMoney(input.amount) || input.amount.amountMinor <= 0 ||
      !isValidMoney(input.availableBalance)) {
    return { allowed: false, reason: "invalid_amount" };
  }
  if (input.minimumWithdrawal !== null &&
      (!isValidMoney(input.minimumWithdrawal) || input.minimumWithdrawal.amountMinor <= 0)) {
    return { allowed: false, reason: "invalid_policy" };
  }
  if (input.processorFee !== null && !isValidMoney(input.processorFee)) {
    return { allowed: false, reason: "invalid_policy" };
  }
  if (!input.providerConfigured) {
    return { allowed: false, reason: "provider_unavailable" };
  }
  if (!input.minimumWithdrawal) {
    return { allowed: false, reason: "minimum_not_configured" };
  }
  if (input.amount.currencyCode !== input.availableBalance.currencyCode ||
      input.amount.currencyCode !== input.minimumWithdrawal.currencyCode ||
      (input.processorFee !== null &&
        input.amount.currencyCode !== input.processorFee.currencyCode)) {
    return { allowed: false, reason: "currency_mismatch" };
  }
  if (input.amount.amountMinor < input.minimumWithdrawal.amountMinor) {
    return { allowed: false, reason: "below_minimum" };
  }
  if (input.amount.amountMinor > input.availableBalance.amountMinor) {
    return { allowed: false, reason: "exceeds_available" };
  }
  return {
    allowed: true,
    amount: input.amount,
    processorFee: input.processorFee,
  };
}

function isTimestampOrNull(value: string | null): boolean {
  return value === null || (typeof value === "string" &&
    /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d+)?(?:Z|[+-]\d{2}:\d{2})$/i.test(value) &&
    Number.isFinite(Date.parse(value)));
}

function isValidMoney(value: unknown): value is PaymentMoney {
  if (typeof value !== "object" || value === null) return false;
  const money = value as Partial<PaymentMoney>;
  return typeof money.amountMinor === "number" && Number.isSafeInteger(money.amountMinor) &&
    money.amountMinor >= 0 &&
    typeof money.currencyCode === "string" && /^[A-Z]{3}$/.test(money.currencyCode);
}
