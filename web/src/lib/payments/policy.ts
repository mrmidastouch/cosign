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
  const { brandSubmittedAt, processorFundsReceivedAt, processorClearedAt } = evidence;
  const submitted = parseTimestampOrNull(brandSubmittedAt);
  const funded = parseTimestampOrNull(processorFundsReceivedAt);
  const cleared = parseTimestampOrNull(processorClearedAt);
  if (submitted === undefined || funded === undefined || cleared === undefined) {
    throw new TypeError("Payment evidence contains an invalid timestamp.");
  }
  if (submitted === null) {
    if (funded !== null || cleared !== null) {
      throw new TypeError("Processor evidence cannot precede Brand submission.");
    }
    return "not_submitted";
  }
  if (funded === null) {
    if (cleared !== null) {
      throw new TypeError("Funds cannot clear before the processor confirms receipt.");
    }
    return "awaiting_funding";
  }
  if (isEarlierTimestamp(funded, submitted)) {
    throw new TypeError("Processor receipt cannot precede Brand submission.");
  }
  if (cleared !== null && isEarlierTimestamp(cleared, funded)) {
    throw new TypeError("Funds cannot clear before processor receipt.");
  }
  return cleared !== null ? "available" : "pending";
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

type ParsedTimestamp = Readonly<{
  epochSeconds: number;
  fractionalNanoseconds: string;
}>;

/** Return undefined for malformed input and null only for an explicit null. */
function parseTimestampOrNull(value: unknown): ParsedTimestamp | null | undefined {
  if (value === null) return null;
  if (typeof value !== "string") return undefined;
  const match = /^(\d{4})-(\d{2})-(\d{2})T(\d{2}):(\d{2}):(\d{2})(?:\.(\d{1,9}))?(Z|([+-])(\d{2}):(\d{2}))$/i.exec(value);
  if (!match) return undefined;

  const year = Number(match[1]);
  const month = Number(match[2]);
  const day = Number(match[3]);
  const hour = Number(match[4]);
  const minute = Number(match[5]);
  const second = Number(match[6]);
  const fraction = match[7] ?? "";
  const zone = match[8];
  const offsetHour = match[10] ? Number(match[10]) : 0;
  const offsetMinute = match[11] ? Number(match[11]) : 0;

  if (month < 1 || month > 12 || day < 1 || hour > 23 || minute > 59 || second > 59 ||
      offsetHour > 23 || offsetMinute > 59) {
    return undefined;
  }
  const leapYear = year % 4 === 0 && (year % 100 !== 0 || year % 400 === 0);
  const daysInMonth = [31, leapYear ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31][month - 1];
  if (day > daysInMonth) return undefined;

  const date = new Date(0);
  date.setUTCFullYear(year, month - 1, day);
  date.setUTCHours(hour, minute, second, 0);
  const milliseconds = date.getTime();
  if (!Number.isFinite(milliseconds)) return undefined;

  const offsetDirection = zone.toUpperCase() === "Z" ? 0 : match[9] === "+" ? 1 : -1;
  const offsetSeconds = offsetDirection * (offsetHour * 60 + offsetMinute) * 60;
  const epochSeconds = milliseconds / 1_000 - offsetSeconds;
  if (!Number.isSafeInteger(epochSeconds)) return undefined;

  return {
    epochSeconds,
    fractionalNanoseconds: fraction.padEnd(9, "0"),
  };
}

function isEarlierTimestamp(first: ParsedTimestamp, second: ParsedTimestamp): boolean {
  return first.epochSeconds < second.epochSeconds ||
    (first.epochSeconds === second.epochSeconds &&
      first.fractionalNanoseconds < second.fractionalNanoseconds);
}

/** Compare two strict ISO timestamps without losing sub-millisecond precision. */
export function comparePaymentTimestamps(first: string, second: string): -1 | 0 | 1 | null {
  const parsedFirst = parseTimestampOrNull(first);
  const parsedSecond = parseTimestampOrNull(second);
  if (!parsedFirst || !parsedSecond) return null;
  if (isEarlierTimestamp(parsedFirst, parsedSecond)) return -1;
  if (isEarlierTimestamp(parsedSecond, parsedFirst)) return 1;
  return 0;
}

export function isValidPaymentTimestamp(value: unknown): value is string {
  return typeof value === "string" && parseTimestampOrNull(value) !== undefined;
}

function isValidMoney(value: unknown): value is PaymentMoney {
  if (typeof value !== "object" || value === null) return false;
  const money = value as Partial<PaymentMoney>;
  return typeof money.amountMinor === "number" && Number.isSafeInteger(money.amountMinor) &&
    money.amountMinor >= 0 &&
    typeof money.currencyCode === "string" && /^[A-Z]{3}$/.test(money.currencyCode);
}
