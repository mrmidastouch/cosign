"use client";

import { useEffect, useRef, useState, type FormEvent } from "react";
import type { SupabaseClient } from "@supabase/supabase-js";
import type { Database } from "@/lib/supabase/database.types";
import { formatWalletAmount, type WalletTotals } from "@/lib/supabase/creator-wallet";
import {
  commitWalletWithdrawal, getCancellableWithdrawal, getWalletWithdrawalReadiness, parseWithdrawalAmount,
  quoteWalletWithdrawal, readWithdrawalAttempt, walletWithdrawalMessage,
  type WithdrawalAttempt, type WithdrawalQuote, type WithdrawalReceipt,
} from "@/lib/supabase/creator-wallet-withdrawal";
import { OwnerSessionMismatchError, runWithOwnerAccess } from "@/lib/supabase/owner-access";
import layout from "./creator-wallet.module.css";

type Props = {
  client: SupabaseClient<Database>; ownerId: string; totals: WalletTotals[] | null;
  openCancellation: { withdrawalId: string } | null;
  refresh: number; onActionLock: (locked: boolean) => void; onChanged: () => void;
};

export function CreatorWalletWithdrawals({ client, ownerId, totals, openCancellation, refresh, onActionLock, onChanged }: Props) {
  const key = `cosign:wallet:test-withdrawal:${ownerId.toLowerCase()}`;
  const heading = useRef<HTMLHeadingElement>(null);
  const active = useRef(false);
  const inFlight = useRef(false);
  const pendingRef = useRef<WithdrawalAttempt | null>(null);
  const [readiness, setReadiness] = useState<Awaited<ReturnType<typeof getWalletWithdrawalReadiness>> | null>(null);
  const [readError, setReadError] = useState(false);
  const [availabilityReload, setAvailabilityReload] = useState(0);
  const [currency, setCurrency] = useState("");
  const [amount, setAmount] = useState("");
  const [quote, setQuote] = useState<WithdrawalQuote | null>(null);
  const [cancellation, setCancellation] = useState<WithdrawalReceipt | null>(null);
  const [pending, setPending] = useState<WithdrawalAttempt | null>(null);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const [notice, setNotice] = useState("");

  useEffect(() => { onActionLock(busy || Boolean(pending)); }, [busy, onActionLock, pending]);

  useEffect(() => {
    active.current = true;
    try {
      pendingRef.current = readWithdrawalAttempt(window.sessionStorage.getItem(key));
      setPending(pendingRef.current);
    } catch { /* A blocked storage API leaves recovery in this open tab. */ }
    return () => { active.current = false; };
  }, [key]);

  useEffect(() => {
    let current = true;
    setReadError(false);
    void runWithOwnerAccess(client, ownerId, getWalletWithdrawalReadiness).then((value) => {
      if (current) setReadiness(value);
    }, (cause) => {
      if (!current) return;
      setReadiness(null);
      setReadError(!(cause instanceof OwnerSessionMismatchError));
    });
    return () => { current = false; };
  }, [availabilityReload, client, ownerId, refresh]);

  useEffect(() => {
    if (!openCancellation) return;
    heading.current?.focus();
    if (pendingRef.current || inFlight.current) return;
    inFlight.current = true;
    setBusy(true); setError(""); setNotice(""); setQuote(null); setCancellation(null);
    void runWithOwnerAccess(client, ownerId, (owner) => getCancellableWithdrawal(owner, openCancellation.withdrawalId))
      .then((record) => {
        if (!active.current) return;
        setCancellation(record);
        if (!record) setError("This withdrawal can no longer be cancelled.");
      }, (cause) => {
        if (active.current && !(cause instanceof OwnerSessionMismatchError)) setError("Couldn’t check this withdrawal.");
      }).finally(() => {
        inFlight.current = false;
        if (active.current) setBusy(false);
      });
  }, [client, openCancellation, ownerId]);

  const options = (readiness?.currencies ?? []).flatMap((rule) => {
    const total = totals?.find((entry) => entry.currency_code === rule.currency_code);
    return total && total.available_minor >= rule.minimum_amount_minor ? [{ ...rule, available: total.available_minor }] : [];
  });
  const option = options.find((item) => item.currency_code === currency) ?? options[0];
  const minor = option ? parseWithdrawalAmount(amount, option.currency_code) : null;

  async function review(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (inFlight.current || pendingRef.current || !option) return;
    setError(""); setNotice("");
    if (minor === null || minor < option.minimum_amount_minor || minor > option.available) {
      setError("Enter an amount between the minimum and your available balance.");
      return;
    }
    inFlight.current = true;
    setBusy(true);
    try {
      const fetched = await runWithOwnerAccess(client, ownerId, (owner) => quoteWalletWithdrawal(owner, option.currency_code, minor));
      if (active.current) { setQuote(fetched); heading.current?.focus(); }
    } catch (cause) {
      if (active.current && !(cause instanceof OwnerSessionMismatchError)) {
        setError(walletWithdrawalMessage(cause) ?? "Couldn’t get a quote. Try again.");
      }
    } finally {
      inFlight.current = false;
      if (active.current) setBusy(false);
    }
  }

  function savePending(value: WithdrawalAttempt | null) {
    pendingRef.current = value;
    try {
      if (value) window.sessionStorage.setItem(key, JSON.stringify(value));
      else window.sessionStorage.removeItem(key);
    } catch { /* Keep the request ID in this tab if storage is unavailable. */ }
    if (active.current) setPending(value);
  }

  async function commit(attempt: WithdrawalAttempt, retry = false) {
    if (inFlight.current || (!retry && pendingRef.current)) return;
    inFlight.current = true;
    setBusy(true); setError(""); setNotice("");
    savePending(attempt);
    try {
      const result = await runWithOwnerAccess(client, ownerId, (owner) => commitWalletWithdrawal(owner, attempt, retry));
      if (!active.current || !result) return;
      savePending(null);
      setQuote(null); setCancellation(null); setAmount("");
      if (result.status === "cancelled") setNotice("Withdrawal cancelled. The reservation was released.");
      else if (attempt.operation === "cancel") setError("This withdrawal can no longer be cancelled.");
      else if (result.status === "paid") setNotice("This withdrawal is already paid. See its record below.");
      else setNotice("Test withdrawal requested. The amount is reserved in your Wallet.");
      onChanged();
    } catch (cause) {
      if (!active.current || cause instanceof OwnerSessionMismatchError) return;
      const message = walletWithdrawalMessage(cause);
      if (message) {
        savePending(null);
        setQuote(null); setCancellation(null); setError(message);
        onChanged();
      }
    } finally {
      inFlight.current = false;
      if (active.current) setBusy(false);
    }
  }

  return <section className={`${layout.record} ${layout.withdrawal}`} aria-labelledby="creator-wallet-withdrawal-title" aria-busy={busy}>
    <h2 id="creator-wallet-withdrawal-title" ref={heading} tabIndex={-1}>Test withdrawals</h2>
    <p>Reservations use Stripe Test mode. This preview does not send payouts.</p>
    {notice && <p role="status">{notice}</p>}
    {error && <p role="alert" className={layout.inlineError}>{error}</p>}
    {pending ? <div className={layout.withdrawalReview}>
      <p role="status">{busy ? "Checking the saved request…" : "The result is unconfirmed. Check the same request before continuing."}</p>
      {!busy && <button className={layout.refreshButton} type="button" onClick={() => void commit(pending, true)}>Check and retry request</button>}
    </div> : cancellation ? <div className={layout.withdrawalReview}>
      <h3>Cancel this withdrawal?</h3>
      <p>{formatWalletAmount(cancellation.amount_minor, cancellation.currency_code)} will return to your available balance.</p>
      <div className={layout.withdrawalActions}>
        <button className={layout.refreshButton} type="button" disabled={busy} onClick={() => setCancellation(null)}>Keep request</button>
        <button className={layout.refreshButton} type="button" disabled={busy}
          onClick={() => void commit({ operation: "cancel", record: cancellation })}>Confirm cancellation</button>
      </div>
    </div> : quote ? <div className={layout.withdrawalReview}>
      <h3>Review quote</h3>
      <dl className={layout.balanceDetails}>
        <div><dt>Amount to reserve</dt><dd>{formatWalletAmount(quote.amount_minor, quote.currency_code)}</dd></div>
        <div><dt>Cosign fee</dt><dd>{formatWalletAmount(quote.cosign_fee_minor, quote.currency_code)}</dd></div>
        <div><dt>Provider fee</dt><dd>{formatWalletAmount(quote.stripe_fee_minor, quote.currency_code)}</dd></div>
        <div><dt>Quoted payout</dt><dd>{formatWalletAmount(quote.payout_amount_minor, quote.currency_code)}</dd></div>
      </dl>
      <p>Quote expires <time dateTime={quote.expires_at}>{new Date(quote.expires_at).toLocaleTimeString()}</time>.</p>
      <div className={layout.withdrawalActions}>
        <button className={layout.refreshButton} type="button" disabled={busy} onClick={() => setQuote(null)}>Edit amount</button>
        <button className={layout.refreshButton} type="button" disabled={busy}
          onClick={() => void commit({ operation: "reserve", requestId: crypto.randomUUID(), quote })}>Confirm test withdrawal</button>
      </div>
    </div> : readError ? <div className={layout.withdrawalActions}>
      <p role="alert">Couldn’t check withdrawal availability.</p>
      <button className={layout.refreshButton} type="button" onClick={() => setAvailabilityReload((value) => value + 1)}>Try again</button>
    </div> : option ? <form className={layout.withdrawalForm} onSubmit={(event) => void review(event)}>
      <div className={layout.withdrawalActions}>
        <label>Amount in {option.currency_code}<input type="text" inputMode="decimal" autoComplete="off"
          disabled={busy} maxLength={24} required value={amount} onChange={(event) => setAmount(event.target.value)}/></label>
        {options.length > 1 && <label>Currency<select value={option.currency_code} disabled={busy}
          onChange={(event) => { setCurrency(event.target.value); setAmount(""); }}>
          {options.map((item) => <option key={item.currency_code} value={item.currency_code}>{item.currency_code}</option>)}
        </select></label>}
        <button className={layout.refreshButton} type="submit" disabled={busy}>Get fee quote</button>
      </div>
      <p>Minimum {formatWalletAmount(option.minimum_amount_minor, option.currency_code)} · Available {formatWalletAmount(option.available, option.currency_code)}</p>
    </form> : <p role="status">{readiness
      ? walletWithdrawalMessage(readiness.blocker) ?? (totals ? "No eligible balance meets the minimum." : "Checking available balances…")
      : "Checking withdrawal availability…"}</p>}
  </section>;
}
