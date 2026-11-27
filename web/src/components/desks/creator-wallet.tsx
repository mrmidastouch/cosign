"use client";

import Link from "next/link";
import { useCallback, useEffect, useMemo, useRef, useState } from "react";
import { DeskNavigation } from "@/components/desks/desk-navigation";
import { WorkspacePageHeading } from "@/components/desks/workspace-page-heading";
import type { CreatorDealCard, CreatorDealCursor, CreatorDealStage } from "@/lib/supabase/creator-deals";
import { listCreatorDealPage } from "@/lib/supabase/creator-deals";
import { createBrowserSupabaseClient } from "@/lib/supabase/browser";
import { CreatorWalletOwnerFence } from "@/lib/creator-wallet-owner-fence";
import { CreatorWalletActivity } from "./creator-wallet-activity";
import { formatWalletAmount as amount } from "@/lib/supabase/creator-wallet";
import { readCreatorWalletNotice, type WalletNoticeRecord } from "@/lib/supabase/creator-wallet-notice";
import { runWithOwnerAccess } from "@/lib/supabase/owner-access";
import {
  getDealPaymentPreflight,
  type DealPaymentPreflight,
} from "@/lib/supabase/deal-payments";
import layout from "./creator-wallet.module.css";

type WalletRecord = Readonly<{
  deal: CreatorDealCard;
  payment: DealPaymentPreflight;
}>;
type WalletPage = Readonly<{
  records: WalletRecord[];
  nextCursor: CreatorDealCursor | null;
}>;
type LoadState = "loading" | "ready" | "error" | "loading_more" | "more_error" | "auth_required";

const paymentStages = new Set<CreatorDealStage>([
  "signed_pre_start", "in_progress", "creator_marked_complete", "brand_dispute",
  "approved", "payment_due", "payment_in_progress", "completed", "read_only_archive",
]);

function paymentStatus(payment: DealPaymentPreflight): { label: string; detail: string } {
  if (!payment.obligation_id) return {
    label: "Not recorded",
    detail: "A signed payment obligation hasn’t been recorded for this deal.",
  };
  if (payment.funding_status === "received") return {
    label: "Received",
    detail: "A provider confirmed receipt. Funds are not marked cleared yet.",
  };
  if (payment.funding_status === "cleared") return {
    label: "Cleared",
    detail: "The provider confirmed that this payment cleared.",
  };
  if (payment.funding_status === "returned") return {
    label: "Returned",
    detail: "The provider reported that the payment was returned to the Brand.",
  };
  if (payment.submission_status === "brand_reported_sent") return {
    label: "Brand reports sent",
    detail: "The Brand reported sending payment. Cosign has not confirmed receipt.",
  };
  if (payment.submission_status === "brand_reported_cancelled") return {
    label: "Report withdrawn",
    detail: "The Brand withdrew its report. This does not cancel an external transfer.",
  };
  return {
    label: "Awaiting transfer",
    detail: "The signed obligation is recorded; Cosign has no receipt confirmation.",
  };
}

function recordTitle(deal: CreatorDealCard): string {
  return deal.title?.trim() || "Campaign title unavailable";
}

function formatStatusDate(statusAt: string | null | undefined): { iso: string; label: string } | null {
  if (!statusAt) return null;
  const date = new Date(statusAt);
  if (!Number.isFinite(date.valueOf())) return null;
  return {
    iso: date.toISOString(),
    label: new Intl.DateTimeFormat(undefined, { dateStyle: "medium", timeStyle: "short" }).format(date),
  };
}

function WalletRecordCard({ record }: { record: WalletRecord }) {
  const { deal, payment } = record;
  const state = paymentStatus(payment);
  const statusDate = formatStatusDate(payment.status_at);
  const amountLabel = payment.amount_minor !== null && payment.currency_code
    ? amount(payment.amount_minor, payment.currency_code)
    : "Amount unavailable";
  return <article className={layout.record} aria-labelledby={`wallet-record-${deal.deal_id}`}>
    <div className={layout.recordTopline}>
      <p className={layout.brand}>{deal.brand_display_name || "Brand"}</p>
      <span className={layout.status} data-status={payment.funding_status ?? "unavailable"}>
        {state.label}
      </span>
    </div>
    <h3 id={`wallet-record-${deal.deal_id}`}>{recordTitle(deal)}</h3>
    <p className={layout.amount}>{amountLabel}</p>
    <p className={layout.recordDetail}>{state.detail}</p>
    {statusDate && <p className={layout.statusDate}>
      <time dateTime={statusDate.iso} aria-label={`Payment status updated ${statusDate.label}`}>
        Updated {statusDate.label}
      </time>
    </p>}
    {payment.contract_version !== null && <p className={layout.contractVersion}>
      Signed contract v{payment.contract_version}
    </p>}
    <Link className={layout.recordLink} href={`/deals/${encodeURIComponent(deal.deal_id)}`}>
      Open deal <span aria-hidden="true">→</span>
    </Link>
  </article>;
}

const noticeTitles = {
  payment_available: "Campaign payment credited",
  creator_payout_paid: "Payout completed",
  creator_payout_failed: "Payout needs attention",
};
const payoutStatusLabels = {
  not_started: "Requested", processing: "Processing", pending: "Pending",
  paid: "Paid", failed: "Failed", cancelled: "Cancelled",
};

function WalletNotice({ client, ownerId, noticeId }: {
  client: ReturnType<typeof createBrowserSupabaseClient>; ownerId: string; noticeId: string;
}) {
  const [record, setRecord] = useState<WalletNoticeRecord | null>(null);
  const [state, setState] = useState<"loading" | "ready" | "error">("loading");
  const [retry, setRetry] = useState(0);
  const heading = useRef<HTMLHeadingElement>(null);
  useEffect(() => {
    let active = true;
    setRecord(null);
    setState("loading");
    void runWithOwnerAccess(client, ownerId, (owner) => readCreatorWalletNotice(owner, noticeId))
      .then((next) => {
        if (!active) return;
        setRecord(next);
        setState("ready");
      }, () => { if (active) setState("error"); });
    return () => { active = false; };
  }, [client, noticeId, ownerId, retry]);

  useEffect(() => {
    if (state !== "ready") return;
    const frame = window.requestAnimationFrame(() => {
      heading.current?.scrollIntoView({ block: "center" });
      heading.current?.focus({ preventScroll: true });
    });
    return () => window.cancelAnimationFrame(frame);
  }, [state]);

  return <section className={`${layout.record} ${layout.notice}`} aria-labelledby="wallet-notice-heading">
    <h2 id="wallet-notice-heading" ref={heading} tabIndex={-1}>Wallet activity</h2>
    {state === "loading" && <p role="status">Loading wallet activity…</p>}
    {state === "error" && <div role="alert" className={layout.errorState}>
      <p>Wallet activity couldn’t load.</p><button onClick={() => setRetry((current) => current + 1)}>Try again</button>
    </div>}
    {state === "ready" && !record && <p role="status">This Wallet notice is unavailable.</p>}
    {record && <>
      <h3>{noticeTitles[record.event_type]}</h3>
      <p className={layout.amount}>{amount(record.amount_minor, record.currency_code)}</p>
      <p className={layout.recordDetail}>
        <time dateTime={record.occurred_at}>{new Date(record.occurred_at).toLocaleDateString()}</time>
        {record.payout_state && ` · Current payout status ${payoutStatusLabels[record.payout_state]}`}
      </p>
      {record.deal_id && <Link className={layout.recordLink} href={`/deals/${record.deal_id}`}>Open deal</Link>}
    </>}
  </section>;
}

export function CreatorWallet({ ownerId, identityName, appearance, ready, noticeId, withdrawalPreview }: {
  ownerId: string;
  noticeId?: string;
  withdrawalPreview: boolean;
  identityName: string;
  appearance: "light" | "dark" | "system";
  ready: { desk: boolean; board: boolean; community: boolean; deals: boolean };
}) {
  const client = useMemo(() => createBrowserSupabaseClient(), []);
  const [loaded, setLoaded] = useState<WalletPage | null>(null);
  const [state, setState] = useState<LoadState>("loading");
  const [authenticatedOwnerId, setAuthenticatedOwnerId] = useState<string | null | undefined>(undefined);
  const requestVersion = useRef(0);
  const ownerFence = useRef<CreatorWalletOwnerFence | null>(null);
  if (!ownerFence.current) ownerFence.current = new CreatorWalletOwnerFence();

  useEffect(() => {
    let active = true;
    let authEventVersion = 0;
    const applyOwner = (nextOwnerId: string | null) => {
      if (!active) return;
      const normalizedOwnerId = nextOwnerId?.trim().toLowerCase() || null;
      if (ownerFence.current?.setOwner(normalizedOwnerId)) {
        requestVersion.current += 1;
        setLoaded(null);
        setState(normalizedOwnerId === ownerId.trim().toLowerCase() ? "loading" : "auth_required");
      }
      setAuthenticatedOwnerId(normalizedOwnerId);
    };
    const { data: { subscription } } = client.auth.onAuthStateChange((_event, session) => {
      authEventVersion += 1;
      applyOwner(session?.user.id ?? null);
    });
    const versionAtRead = authEventVersion;
    void client.auth.getUser().then(({ data, error }) => {
      if (active && authEventVersion === versionAtRead) applyOwner(error ? null : data.user?.id ?? null);
    }).catch(() => {
      if (active && authEventVersion === versionAtRead) applyOwner(null);
    });
    return () => {
      active = false;
      subscription.unsubscribe();
      requestVersion.current += 1;
    };
  }, [client, ownerId]);

  const fetchPage = useCallback(async (before: CreatorDealCursor | null, append: boolean) => {
    const read = ownerFence.current?.begin(ownerId);
    if (!read) return;
    const request = ++requestVersion.current;
    setState(append ? "loading_more" : "loading");
    try {
      const page = await listCreatorDealPage(client, { before, limit: 20 });
      const relevantDeals = page.deals.filter((deal) => paymentStages.has(deal.deal_stage));
      const paymentRows = await Promise.all(relevantDeals.map(async (deal) => ({
        deal,
        payment: await getDealPaymentPreflight(client, deal.deal_id),
      })));
      const records = paymentRows.filter((record) => record.payment.obligation_id !== null);
      if (request !== requestVersion.current || !ownerFence.current?.isCurrent(read, ownerId)) return;
      setLoaded((previous) => ({
        records: append ? [ ...(previous?.records ?? []), ...records ] : records,
        nextCursor: page.nextCursor,
      }));
      setState("ready");
    } catch {
      if (request !== requestVersion.current || !ownerFence.current?.isCurrent(read, ownerId)) return;
      setState(append ? "more_error" : "error");
    }
  }, [client, ownerId]);

  useEffect(() => {
    if (authenticatedOwnerId === undefined) return;
    if (authenticatedOwnerId !== ownerId.trim().toLowerCase()) {
      requestVersion.current += 1;
      setLoaded(null);
      setState("auth_required");
      return;
    }
    void fetchPage(null, false);
  }, [authenticatedOwnerId, fetchPage, ownerId]);

  const ownerMatches = authenticatedOwnerId === ownerId.trim().toLowerCase();
  const records = ownerMatches ? loaded?.records ?? [] : [];
  const nextCursor = ownerMatches ? loaded?.nextCursor ?? null : null;
  const busy = state === "loading" || state === "loading_more";

  return <div className={`role-desk role-desk--creator role-desk--${appearance} creator-wallet creator-wallet--${appearance} ${layout.shell}`}>
    <header className={`${layout.topbar} role-desk__header role-desk__header--workspace`}>
      <Link href="/" aria-label="Cosign home"><img src="/cosign-wordmark-aligned.png" alt="Cosign"/></Link>
      <span className="role-desk__role">Creator Office</span>
      <Link className={layout.back} href="/app/creator/office"><span aria-hidden="true">←</span> Back to Office</Link>
    </header>

    <main className={`role-desk__main ${layout.main}`} aria-labelledby="creator-wallet-title">
      <WorkspacePageHeading id="creator-wallet-title" className={layout.pageHeading} title="Wallet"/>
      {ownerMatches && noticeId && <WalletNotice key={`${ownerId}:${noticeId}`}
        client={client} ownerId={ownerId} noticeId={noticeId}/>}
      {ownerMatches && <CreatorWalletActivity key={ownerId} client={client} ownerId={ownerId} withdrawalPreview={withdrawalPreview}/>}

      <section className={layout.recordsSection} aria-labelledby="creator-wallet-records-title">
        <div className={layout.recordsHeading}>
          <div>
            <h2 id="creator-wallet-records-title">Payment obligations</h2>
          </div>
          <button type="button" className={layout.refreshButton}
            onClick={() => { void fetchPage(null, false); }} disabled={busy || !ownerMatches}
            aria-label="Refresh payment obligations">
            {state === "loading" && loaded ? "Refreshing…" : "Refresh"}
          </button>
        </div>
        <p className={layout.recordsNote}>
          A Brand’s transfer report doesn’t confirm receipt. Only verified provider updates do.
        </p>
        {authenticatedOwnerId === undefined && <p className={layout.inlineState} role="status">Checking account access…</p>}
        {authenticatedOwnerId !== undefined && !ownerMatches && <div className={layout.errorState} role="alert">
          <p>{authenticatedOwnerId === null
            ? "Sign in to view your payment records."
            : "This Wallet belongs to a different signed-in Creator account."}</p>
          <Link className={layout.recordLink} href="/auth?mode=signin">Sign in to the correct account</Link>
        </div>}
        {ownerMatches && state === "loading" && !loaded && <p className={layout.inlineState} role="status">Loading payment records…</p>}
        {ownerMatches && state === "error" && <div className={layout.errorState} role="alert">
          <p>Payment records couldn’t load.</p>
          <button type="button" onClick={() => { void fetchPage(null, false); }}>Try again</button>
        </div>}
        {ownerMatches && state === "ready" && records.length === 0 && <div className={layout.emptyState}>
          <strong>No payment obligations yet</strong>
          <p>A signed contract payment appears here after a deal is approved for payment.</p>
        </div>}
        {ownerMatches && records.length > 0 && <div className={layout.recordList}>
          {records.map((record) => <WalletRecordCard key={record.deal.deal_id} record={record}/>)}
        </div>}
        {ownerMatches && state === "loading_more" && <p className={layout.inlineState} role="status">Loading older payment records…</p>}
        {ownerMatches && state === "more_error" && <p className={layout.inlineError} role="alert">
          Older payment records couldn’t load.
        </p>}
        {ownerMatches && nextCursor && state !== "loading_more" && <button type="button" className={layout.loadMore}
          onClick={() => { void fetchPage(nextCursor, true); }} disabled={busy}>
          {state === "more_error" ? "Retry older records" : "Load earlier records"}
        </button>}
      </section>

      <p className={layout.creditsNote}>
        Credits and rank progress are in <Link className={layout.creditsLink} href="/app/creator/office">Creator Office</Link>.
      </p>
    </main>

    <DeskNavigation role="creator" current="Office" ready={{
      Desk: ready.desk, Board: ready.board, Community: ready.community,
      Deals: ready.deals, Office: true,
    }} identityName={identityName}/>
  </div>;
}
