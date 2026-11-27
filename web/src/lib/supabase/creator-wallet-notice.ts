import type { SupabaseClient } from "@supabase/supabase-js";
import type { Database } from "./database.types";

export type WalletNoticeRecord = {
  event_type: "payment_available" | "creator_payout_paid" | "creator_payout_failed";
  currency_code: string;
  amount_minor: number;
  occurred_at: string;
  payout_state: "not_started" | "processing" | "pending" | "paid" | "failed" | "cancelled" | null;
  deal_id: string | null;
};
type WalletNoticeDatabase = Omit<Database, "public"> & {
  public: Omit<Database["public"], "Functions"> & {
    Functions: Database["public"]["Functions"] & {
      get_my_creator_wallet_notice_record: {
        Args: { p_notification_id: string }; Returns: WalletNoticeRecord[];
      };
    };
  };
};
const uuid = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;
const payoutStates = ["not_started", "processing", "pending", "paid", "failed", "cancelled"];

export async function readCreatorWalletNotice(client: SupabaseClient<Database>, noticeId: string) {
  const api = client as unknown as SupabaseClient<WalletNoticeDatabase>;
  const { data, error } = await api.rpc("get_my_creator_wallet_notice_record", { p_notification_id: noticeId });
  if (error) throw error;
  if (Array.isArray(data) && data.length === 0) return null;
  const row = data?.[0];
  if (!row || data.length !== 1 || !/^[A-Z]{3}$/.test(row.currency_code)
    || !Number.isSafeInteger(row.amount_minor) || row.amount_minor <= 0 || !Number.isFinite(Date.parse(row.occurred_at))
    || (row.event_type === "payment_available"
      ? row.payout_state !== null || (row.deal_id !== null && !uuid.test(row.deal_id))
      : !["creator_payout_paid", "creator_payout_failed"].includes(row.event_type)
        || row.deal_id !== null || row.payout_state === null || !payoutStates.includes(row.payout_state))) {
    throw new Error("Wallet activity was not confirmed by the server.");
  }
  return row;
}
