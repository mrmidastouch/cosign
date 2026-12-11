import assert from "node:assert/strict";
import test from "node:test";
import { formatWalletAmount, listCreatorWalletActivity, getCreatorWalletOverview } from "../src/lib/supabase/creator-wallet.ts";

const timestamp = "2026-11-25T19:42:19.512349+00:00";
const id = (n) => `f0100000-0000-4000-8000-${String(n).padStart(12, "0")}`;
const row = {
  entry_id: id(1), occurred_at: timestamp, currency_code: "USD", amount_minor: 1000,
  entry_type: "creator_payment", deal_id: id(2), campaign_title: "Synthetic campaign",
  payout_state: null, payout_amount_minor: null, cosign_fee_minor: null, stripe_fee_minor: null,
  provider_error_code: null, status_at: null,
};

test("wallet amount rendering preserves cents, sign, and currency format", () => {
  assert.equal(formatWalletAmount(-1, "USD", "en-US"), "-$0.01");
  assert.equal(formatWalletAmount(9007199254740991, "USD", "en-US"), "$90,071,992,547,409.91");
  assert.equal(formatWalletAmount(1234, "JPY", "en-US"), "¥1,234");
});

test("Wallet activity uses the exact timestamp and ID of the last visible row", async () => {
  const ledger = Array.from({ length: 21 }, (_, i) => ({ ...row, entry_id: id(30 - i) }));
  const calls = [];
  const client = { rpc: async (name, args) => {
    calls.push([name, args]);
    return { data: calls.length === 1 ? ledger : [ledger[20]], error: null };
  } };
  const first = await listCreatorWalletActivity(client, "transactions");
  assert.equal(first.rows.length, 20);
  assert.deepEqual(first.next, { occurred_at: timestamp, entry_id: id(11) });
  await listCreatorWalletActivity(client, "transactions", first.next);
  assert.deepEqual(calls[1], ["list_my_creator_wallet_activity", {
    p_history: "transactions", p_before_at: timestamp, p_before_id: id(11), p_limit: 21,
  }]);
});

test("balance data and payout history fail closed on mismatched currency and arithmetic", async () => {
  const call = (data) => ({ rpc: async () => ({ data, error: null }) });
  await assert.rejects(getCreatorWalletOverview(call([{
    currency_code: "USD", balance_minor: -10, available_minor: 10, reserved_minor: 0,
    awaiting_funding_minor: 0, lifetime_campaign_minor: 0, clearing_minor: 0,
  }])));
  const payout = { ...row, deal_id: null, campaign_title: null, entry_type: null,
    payout_state: "failed", payout_amount_minor: 980, cosign_fee_minor: 10, stripe_fee_minor: 10 };
  assert.deepEqual((await listCreatorWalletActivity(call([payout]), "withdrawals")).rows, [payout]);
  await assert.rejects(listCreatorWalletActivity(call([{ ...payout, payout_amount_minor: 999 }]), "withdrawals"));
  await assert.rejects(listCreatorWalletActivity(call([payout]), "transactions"));
});
