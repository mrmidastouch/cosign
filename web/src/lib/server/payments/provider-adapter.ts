import "server-only";

import type {
  ContractDerivedPaymentMoney,
  ServerAuthorizedWithdrawalMoney,
} from "@/lib/payments/policy";

/** Opaque processor references only; never put bank or card details here. */
export type ProviderReference = string & { readonly __providerReference: unique symbol };

export type CreateFundingIntent = Readonly<{
  paymentId: string;
  contractVersionId: string;
  /** Resolve from the accepted, immutable contract version on the server. */
  amount: ContractDerivedPaymentMoney;
  idempotencyKey: string;
}>;

export type RequestWithdrawal = Readonly<{
  withdrawalId: string;
  /** Resolve only after a server-side balance and policy check. */
  amount: ServerAuthorizedWithdrawalMoney;
  payoutDestination: ProviderReference;
  idempotencyKey: string;
}>;

export type ProviderIntentReceipt = Readonly<{
  reference: ProviderReference;
  acceptedAt: string;
}>;

/**
 * Server-only boundary for the future selected processor. An accepted intent
 * is not proof of funding, clearing, or a completed payout; canonical payment
 * states advance only from verified provider events or reconciliation.
 */
export interface PaymentProviderAdapter {
  createFundingIntent(input: CreateFundingIntent): Promise<ProviderIntentReceipt>;
  requestWithdrawal(input: RequestWithdrawal): Promise<ProviderIntentReceipt>;
}
