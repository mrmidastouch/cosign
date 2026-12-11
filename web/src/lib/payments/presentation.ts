/**
 * Copy for the provider-neutral payment states in the founder payment contract.
 * Callers must pass a status resolved from canonical server data; this module
 * does not infer or persist a transaction state.
 */

export type PaymentStatus =
  | "scheduled"
  | "payment_due"
  | "overdue"
  | "awaiting_funding"
  | "pending"
  | "available"
  | "withdrawal_requested"
  | "withdrawal_processing"
  | "partially_withdrawn"
  | "withdrawn"
  | "failed_returned_to_brand"
  | "canceled_before_withdrawal"
  | "adjusted"
  | "disputed";

export type PaymentStatusPresentation = Readonly<{
  title: string;
  detail: string;
  tone: "neutral" | "positive" | "attention";
}>;

const statusPresentations = {
  scheduled: {
    title: "Scheduled",
    detail: "This payment is scheduled under the signed contract.",
    tone: "neutral",
  },
  payment_due: {
    title: "Payment due",
    detail: "This payment is due under the signed contract.",
    tone: "attention",
  },
  overdue: {
    title: "Overdue",
    detail: "This payment is past its due date.",
    tone: "attention",
  },
  awaiting_funding: {
    title: "Awaiting funding",
    detail: "The Brand submitted this payment, but receipt of funds has not been confirmed.",
    tone: "neutral",
  },
  pending: {
    title: "Pending",
    detail: "Funds have been received and are clearing. They are not available to withdraw yet.",
    tone: "neutral",
  },
  available: {
    title: "Available",
    detail: "Funds have cleared and count toward your combined available balance.",
    tone: "positive",
  },
  withdrawal_requested: {
    title: "Withdrawal requested",
    detail: "The request is recorded and awaits processor confirmation.",
    tone: "neutral",
  },
  withdrawal_processing: {
    title: "Withdrawal processing",
    detail: "The processor is working on this withdrawal; completion is not yet confirmed.",
    tone: "neutral",
  },
  partially_withdrawn: {
    title: "Partially withdrawn",
    detail: "Part of this payment has been withdrawn; see the remaining available balance.",
    tone: "neutral",
  },
  withdrawn: {
    title: "Withdrawn",
    detail: "The processor confirmed this withdrawal is complete.",
    tone: "positive",
  },
  failed_returned_to_brand: {
    title: "Payment returned",
    detail: "Funds were returned to the Brand after a processor failure.",
    tone: "attention",
  },
  canceled_before_withdrawal: {
    title: "Canceled",
    detail: "The Brand canceled this payment before it was withdrawn.",
    tone: "attention",
  },
  adjusted: {
    title: "Adjusted",
    detail: "A separate adjustment is recorded for this payment.",
    tone: "attention",
  },
  disputed: {
    title: "Under dispute",
    detail: "This payment is under dispute. Details aren’t available here.",
    tone: "attention",
  },
} as const satisfies Record<PaymentStatus, PaymentStatusPresentation>;

export function parsePaymentStatus(value: unknown): PaymentStatus | null {
  return typeof value === "string" &&
    Object.prototype.hasOwnProperty.call(statusPresentations, value)
    ? value as PaymentStatus
    : null;
}

export function presentPaymentStatus(status: PaymentStatus): PaymentStatusPresentation {
  return statusPresentations[status];
}
