"use client";

import Link from "next/link";
import { useCallback, useEffect, useRef, useState } from "react";
import type { SupabaseClient } from "@supabase/supabase-js";
import type { Database } from "@/lib/supabase/database.types";
import {
  formatWalletAmount, getCreatorWalletOverview, getCreatorWalletPayoutSetup, listCreatorWalletActivity,
  type WalletActivity, type WalletActivityCursor, type WalletHistory,
} from "@/lib/supabase/creator-wallet";
import { runWithOwnerAccess } from "@/lib/supabase/owner-access";
import { CreatorWalletWithdrawals } from "./creator-wallet-withdrawals";
import layout from "./creator-wallet.module.css";

type Props = { client: SupabaseClient<Database>; ownerId: string };
const setupLabels = {
  not_started: "Setup not started", setup_started: "Setup in progress", under_review: "Under review",
  action_required: "Action required", verified: "Verified in Stripe Test mode",
};
const ledgerLabels = {
  creator_payment: "Campaign payment", creator_payment_reversal: "Campaign payment adjustment",
  referral_claim: "Referral reward", referral_reversal: "Referral reward adjustment",
  creator_withdrawal: "Withdrawal", adjustment: "Balance adjustment",
};
const payoutLabels = {
  not_started: "Requested", processing: "Processing", pending: "Pending",
  paid: "Paid", cancelled: "Cancelled", failed: "Failed",
};
const failureCopy = {
  provider_rejected: "The provider rejected this payout.",
  payout_destination_needs_update: "The provider needs updated payout details.",
  provider_unavailable: "The payout provider was unavailable.",
};
const date = (value: string) => new Date(value).toLocaleString(undefined, { dateStyle: "medium", timeStyle: "short" });

export function CreatorWalletActivity({ client, ownerId, withdrawalPreview }: Props & { withdrawalPreview: boolean }) {
  const [totals, setTotals] = useState<Awaited<ReturnType<typeof getCreatorWalletOverview>> | null>(null);
  const [setup, setSetup] = useState<Awaited<ReturnType<typeof getCreatorWalletPayoutSetup>> | null>(null);
  const [state, setState] = useState<"loading" | "ready" | "error">("loading");
  const [history, setHistory] = useState<WalletHistory>("transactions");
  const [refresh, setRefresh] = useState(0);
  const [historyRevision, setHistoryRevision] = useState(0);
  const [openCancellation, setOpenCancellation] = useState<{ withdrawalId: string } | null>(null);
  const [withdrawalActionsLocked, setWithdrawalActionsLocked] = useState(false);

  useEffect(() => {
    let active = true;
    setState("loading");
    void runWithOwnerAccess(client, ownerId, (owner) => Promise.all([
      getCreatorWalletOverview(owner),
      getCreatorWalletPayoutSetup(owner).catch(() => null),
    ])).then(([nextTotals, nextSetup]) => {
      if (!active) return;
      setTotals(nextTotals);
      setSetup(nextSetup);
      setState("ready");
    }, () => {
      if (!active) return;
      setTotals(null);
      setSetup(null);
      setState("error");
    });
    return () => { active = false; };
  }, [client, ownerId, refresh]);

  return <>
    <section className={layout.balance} aria-labelledby="creator-wallet-balance-title" aria-busy={state === "loading"}>
      <div className={layout.recordsHeading}>
        <h2 id="creator-wallet-balance-title">Balances</h2>
        <button type="button" className={layout.refreshButton} aria-label="Refresh wallet balances"
          disabled={state === "loading"} onClick={() => setRefresh((value) => value + 1)}>Refresh</button>
      </div>
      {state === "loading" && <p className={layout.inlineState} role="status">Loading balances…</p>}
      {state === "error" && <p className={layout.inlineError} role="alert">Wallet balances couldn’t load.</p>}
      {state === "ready" && totals?.length === 0 && <p className={layout.balanceDescription}>No wallet balance yet.</p>}
      {state === "ready" && totals?.map((total) => {
        const money = (minor: number) => formatWalletAmount(minor, total.currency_code);
        return <div className={layout.currencyGroup} key={total.currency_code}>
          <div>
            <span className={layout.moneyLabel}>Available balance · {total.currency_code}</span>
            <strong className={layout.balanceValue}>{money(total.available_minor)}</strong>
          </div>
          <dl className={layout.balanceDetails}>
            <div><dt>Recorded balance</dt><dd>{money(total.balance_minor)}</dd></div>
            <div><dt>Reserved for withdrawals</dt><dd>{money(total.reserved_minor)}</dd></div>
            <div><dt>Lifetime campaign earnings</dt><dd>{money(total.lifetime_campaign_minor)}</dd></div>
            <div><dt>Awaiting funding</dt><dd>{money(total.awaiting_funding_minor)}</dd></div>
            <div><dt>Clearing</dt><dd>{money(total.clearing_minor)}</dd></div>
          </dl>
        </div>;
      })}
      <div className={layout.payoutSetup}>
        <strong>Payout destination</strong>
        {state === "ready" && <span>{setup ? setupLabels[setup.state] : "Couldn’t check payout setup"}</span>}
        {state === "ready" && setup?.last_checked_at && <time dateTime={setup.last_checked_at}>
          {date(setup.last_checked_at)}
        </time>}
        {!withdrawalPreview && <p>New withdrawals are currently unavailable on the website.</p>}
      </div>
    </section>
    {withdrawalPreview && <CreatorWalletWithdrawals client={client} ownerId={ownerId} totals={totals}
      openCancellation={openCancellation} refresh={refresh} onActionLock={setWithdrawalActionsLocked} onChanged={() => {
        setOpenCancellation(null); setHistory("withdrawals");
        setRefresh((value) => value + 1); setHistoryRevision((value) => value + 1);
      }}/>}
    <section className={layout.recordsSection} aria-labelledby="creator-wallet-history-title">
      <div className={layout.recordsHeading}><h2 id="creator-wallet-history-title">Wallet history</h2></div>
      <div className={layout.historySwitch} role="group" aria-label="Wallet history">
        <button className={layout.refreshButton} type="button" aria-pressed={history === "transactions"}
          onClick={() => setHistory("transactions")}>Transactions</button>
        <button className={layout.refreshButton} type="button" aria-pressed={history === "withdrawals"}
          onClick={() => setHistory("withdrawals")}>Withdrawals</button>
      </div>
      <History key={`${history}:${historyRevision}`} client={client} ownerId={ownerId} history={history}
        onCancel={withdrawalPreview ? (withdrawalId) => setOpenCancellation({ withdrawalId }) : undefined}
        actionsLocked={withdrawalActionsLocked}/>
    </section>
  </>;
}

function History({ client, ownerId, history, onCancel, actionsLocked }: Props & {
  history: WalletHistory; onCancel?: (withdrawalId: string) => void; actionsLocked: boolean;
}) {
  const [rows, setRows] = useState<WalletActivity[]>([]);
  const [cursor, setCursor] = useState<WalletActivityCursor | null>(null);
  const [view, setView] = useState<"loading" | "ready" | "error" | "more-error">("loading");
  const request = useRef(0);
  const inFlight = useRef(false);
  const load = useCallback(async (before?: WalletActivityCursor) => {
    if (inFlight.current) return;
    inFlight.current = true;
    const active = ++request.current;
    setView("loading");
    try {
      const page = await runWithOwnerAccess(client, ownerId, (owner) => listCreatorWalletActivity(owner, history, before));
      if (request.current !== active) return;
      setRows((previous) => before
        ? [...previous, ...page.rows.filter((row) => !previous.some((item) => item.entry_id === row.entry_id))]
        : page.rows);
      setCursor(page.next);
      setView("ready");
    } catch {
      if (request.current !== active) return;
      if (!before) { setRows([]); setCursor(null); }
      setView(before ? "more-error" : "error");
    } finally {
      if (request.current === active) inFlight.current = false;
    }
  }, [client, ownerId, history]);
  useEffect(() => {
    void load();
    return () => { request.current += 1; inFlight.current = false; };
  }, [load]);

  const label = history === "transactions" ? "transactions" : "withdrawals";
  return <div aria-busy={view === "loading"}>
    {view === "loading" && <p className={layout.inlineState} role="status">Loading {label}…</p>}
    {view === "ready" && rows.length === 0 && <p className={layout.inlineState}>No {label} yet.</p>}
    {view === "error" && <div className={layout.errorState} role="alert">
      <p>Couldn’t load {label}.</p><button type="button" onClick={() => void load()}>Try again</button>
    </div>}
    {rows.length > 0 && <ul className={layout.activityList} aria-label={history === "transactions" ? "Transactions" : "Withdrawals"}>
      {rows.map((row) => <li key={row.entry_id}><ActivityRow row={row} onCancel={onCancel} actionsLocked={actionsLocked}/></li>)}
    </ul>}
    {view === "more-error" && <p className={layout.inlineError} role="alert">Couldn’t load the next page.</p>}
    {cursor && <button className={layout.loadMore} type="button" disabled={view === "loading"}
      onClick={() => void load(cursor)}>{view === "more-error" ? "Retry earlier records" : `Load earlier ${label}`}</button>}
  </div>;
}

function ActivityRow({ row, onCancel, actionsLocked }: {
  row: WalletActivity; onCancel?: (withdrawalId: string) => void; actionsLocked: boolean;
}) {
  const money = (minor: number) => formatWalletAmount(minor, row.currency_code);
  return <>
    <div>
      <strong>{row.entry_type ? ledgerLabels[row.entry_type] : "Withdrawal"}</strong>
      {row.payout_state && <span className={layout.activityState}>{payoutLabels[row.payout_state]}</span>}
      {row.campaign_title && row.deal_id && <Link className={layout.recordLink} href={`/deals/${row.deal_id}`}>
        {row.campaign_title}
      </Link>}
      <time className={layout.activityDate} dateTime={row.occurred_at}>{date(row.occurred_at)}</time>
      {row.status_at && row.status_at !== row.occurred_at && <time className={layout.activityDate} dateTime={row.status_at}>
        Updated {date(row.status_at)}
      </time>}
      {row.payout_state === "failed" && <p className={layout.recordDetail}>
        {row.provider_error_code ? failureCopy[row.provider_error_code] : "The payout did not complete."}
      </p>}
      {row.payout_state === "not_started" && onCancel && <button className={`${layout.refreshButton} ${layout.withdrawalCancel}`}
        type="button" disabled={actionsLocked} onClick={() => onCancel(row.entry_id)}
        aria-label={`Cancel ${money(row.amount_minor)} withdrawal requested ${date(row.occurred_at)}`}>Cancel request</button>}
    </div>
    <div className={layout.activityMoney}>
      <strong>{money(row.amount_minor)}</strong>
      {row.payout_amount_minor !== null && row.cosign_fee_minor !== null && row.stripe_fee_minor !== null && <>
        <span>Payout amount {money(row.payout_amount_minor)}</span>
        <span>Cosign fee {money(row.cosign_fee_minor)}</span>
        <span>Provider fee {money(row.stripe_fee_minor)}</span>
      </>}
    </div>
  </>;
}
