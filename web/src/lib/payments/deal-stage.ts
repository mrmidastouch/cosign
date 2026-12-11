import type { CreatorDealStage } from "@/lib/supabase/creator-deals";

export type DealPaymentStage = Extract<CreatorDealStage, "payment_due" | "payment_in_progress">;

const dealPaymentStages: Record<DealPaymentStage, Readonly<{
  label: string;
  creatorDetail: string;
}>> = {
  payment_due: {
    label: "Payment due",
    creatorDetail: "Cosign checkout isn’t available yet. Don’t arrange payment outside Cosign.",
  },
  payment_in_progress: {
    label: "Payment marked in progress",
    creatorDetail: "This older payment status isn’t verified by Cosign. New payments must use Cosign checkout.",
  },
};

/**
 * These are deal workflow stages, not payment transaction states. A Brand can
 * mark progress, but only a future server-backed provider event can confirm
 * funding, clearing, or withdrawal.
 */
export function presentDealPaymentStage(stage: DealPaymentStage) {
  return dealPaymentStages[stage];
}
