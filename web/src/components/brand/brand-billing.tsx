"use client";

import Link from "next/link";
import { WorkspacePageHeading } from "@/components/desks/workspace-page-heading";
import { DeskNavigation } from "@/components/desks/desk-navigation";
import { useCallback, useEffect, useId, useMemo, useRef, useState, type ReactNode } from "react";
import { createBrowserSupabaseClient } from "@/lib/supabase/browser";
import { AuthenticatedOwnerFence } from "@/lib/authenticated-owner-fence";
import { isBrandInboxAccessError } from "@/lib/brand-inbox-refresh";
import { refreshBrandBillingPages } from "@/lib/brand-billing-page-refresh";
import { startVisibleOnlineRefreshPoll } from "@/lib/visible-online-refresh-poll";
import { captureOwnerAccessToken, createOwnerAccessClient } from "@/lib/supabase/owner-access";
import {
  getBrandPaymentObligationSummary,
  getDealPaymentPreflight,
  type BrandPaymentObligationSummary,
  type DealPaymentPreflight,
} from "@/lib/supabase/deal-payments";
import { listBrandBillingDeals, type BrandBillingCursor, type BrandBillingDeal } from "@/lib/supabase/brand-billing";
import styles from "./brand-billing.module.css";

function BillingIcon({ kind }: { kind: "subscription" | "payments" }) {
  return <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.7"
    strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
    {kind === "subscription"
      ? <><rect x="3" y="5" width="18" height="14" rx="2"/><path d="M3 9h18M7 15h4"/></>
      : <><path d="M3 9h18M4 9v9m4-9v9m4-9v9m4-9v9m4-9v9M2 21h20M12 3 2 8h20l-10-5Z"/></>}
  </svg>;
}

function BillingInformation({ prefix, headingLevel, actions }: {
  prefix: string;
  headingLevel: "h1" | "h2";
  actions?: ReactNode;
}) {
  const Heading = headingLevel;
  return <>
    {headingLevel === "h1" ? <WorkspacePageHeading id={`${prefix}-title`}
      title="Billing & plan"
      actions={actions}/> : <>
      <Heading id={`${prefix}-title`}>Billing &amp; plan</Heading>
      <p className={styles.intro}>Plan status and campaign payment setup.</p>
    </>}
    <section className={`brand-billing__card ${styles.card} ${styles.summary}`} aria-labelledby={`${prefix}-summary`}>
      <h2 id={`${prefix}-summary`} className={styles.summaryTitle}>Billing summary</h2>
      <div className={styles.summaryRow}>
        <span className={styles.summaryIcon}><BillingIcon kind="subscription"/></span>
        <div className={styles.summaryDetails}>
          <div className={styles.summaryLine}>
            <p className={styles.sectionLabel}>Subscription</p>
            <span className={styles.inactive}>No active plan</span>
          </div>
          <h3 id={`${prefix}-subscription`}>No active subscription</h3>
          <p>Paid plans are unavailable.</p>
        </div>
      </div>
      <div className={styles.summaryRow}>
        <span className={styles.summaryIcon}><BillingIcon kind="payments"/></span>
        <div className={styles.summaryDetails}>
          <div className={styles.summaryLine}>
            <p className={styles.sectionLabel}>Payments</p>
            <span className={styles.unavailable}>Pending</span>
          </div>
          <h3>Cosign checkout</h3>
          <p id={`${prefix}-funding-status`} role="status">
            Campaign payments aren’t available yet. When enabled, Brands will pay Creators through Cosign.
          </p>
        </div>
      </div>
    </section>
  </>;
}

type BillingDealPayment = Readonly<{
  deal: BrandBillingDeal;
  payment: DealPaymentPreflight | null;
  paymentError: boolean;
  statusMessage?: string;
}>;

type BillingDealPage = Readonly<{
  workspaceId: string;
  rows: BillingDealPayment[];
  nextCursor: BrandBillingCursor | null;
  loadedPages: number;
  summary: BrandPaymentObligationSummary[] | null;
  summaryError: boolean;
}>;

type BillingLoadState = "loading" | "ready" | "error" | "refreshing" |
  "refresh_error" | "more" | "more_error" | "checking_owner" | "owner_mismatch" | "access_denied";

function emptyBillingPage(workspaceId: string, loadedPages = 0): BillingDealPage {
  return { workspaceId, rows: [], nextCursor: null, loadedPages, summary: null, summaryError: false };
}

function formatAmount(amountMinor: number, currencyCode: string): string {
  const fractionDigits = new Intl.NumberFormat("en", {
    style: "currency",
    currency: currencyCode,
  }).resolvedOptions().maximumFractionDigits ?? 2;
  return new Intl.NumberFormat(undefined, {
    style: "currency",
    currency: currencyCode,
  }).format(amountMinor / (10 ** fractionDigits));
}

function formatMinorAmount(amountMinor: string, currencyCode: string): string {
  try {
    const formatter = new Intl.NumberFormat(undefined, { style: "currency", currency: currencyCode });
    const fractionDigits = formatter.resolvedOptions().maximumFractionDigits ?? 2;
    const numericMinor = Number(amountMinor);
    const scale = 10 ** fractionDigits;
    if (Number.isSafeInteger(numericMinor) && Number.isFinite(numericMinor / scale)) {
      return formatter.format(numericMinor / scale);
    }
    const padded = amountMinor.padStart(fractionDigits + 1, "0");
    const major = fractionDigits > 0 ? padded.slice(0, -fractionDigits) : padded;
    const fraction = fractionDigits > 0 ? `.${padded.slice(-fractionDigits)}` : "";
    return `${currencyCode} ${major}${fraction}`;
  } catch {
    return "Amount unavailable";
  }
}

function PaymentObligationSummary({ rows, error, prefix }: {
  rows: BrandPaymentObligationSummary[] | null;
  error: boolean;
  prefix: string;
}) {
  if (error) return <p className={styles.summaryError} role="status">
    Workspace totals couldn’t be loaded. The individual deal records are still available below.
  </p>;

  const unsettled = rows ?? [];
  return <section className={styles.obligationSummary} aria-labelledby={`${prefix}-obligation-summary-title`}>
    <div className={styles.obligationSummaryHeading}>
      <h3 id={`${prefix}-obligation-summary-title`}>Signed obligations awaiting confirmation</h3>
      <p>These recorded contract amounts have no provider-confirmed receipt or were returned.</p>
    </div>
    {unsettled.length === 0 ? <p className={styles.summaryEmpty} role="status">
      No signed obligations are currently awaiting receipt confirmation.
    </p> : <ul className={styles.summaryCurrencies}>
      {unsettled.map((row) => <li key={row.currency_code}>
        <strong>{row.currency_code}</strong>
        <span>{formatMinorAmount(row.awaiting_receipt_amount_minor, row.currency_code)}</span>
        <small>{row.awaiting_receipt_count} awaiting receipt</small>
        {row.returned_count > 0 && <small>
          {formatMinorAmount(row.returned_amount_minor, row.currency_code)} returned · {row.returned_count} {row.returned_count === 1 ? "obligation" : "obligations"}
        </small>}
      </li>)}
    </ul>}
    <p className={styles.summaryFootnote}>
      This overview is read-only. Older transfer reports remain unverified; don’t arrange payment outside Cosign.
    </p>
  </section>;
}

function obligationValue(payment: DealPaymentPreflight): string {
  if (payment.obligation_id) {
    return "Recorded";
  }
  switch (payment.reason_code) {
    case "signed_contract_required": return "Not recorded · signed contract required";
    case "unsupported_contract_payment_terms": return "Not recorded · schedule unsupported";
    case "deal_not_payment_due": return "Not due yet";
    case "brand_action_required": return "Not recorded";
    default: return payment.can_create_obligation ? "Not recorded" : "Unavailable";
  }
}

function signedTermsValue(payment: DealPaymentPreflight, amount: string | null): string {
  if (amount) {
    return `${amount}${payment.contract_version ? ` · Contract v${payment.contract_version}` : ""}`;
  }
  switch (payment.reason_code) {
    case "signed_contract_required": return "Signed contract required";
    case "unsupported_contract_payment_terms": return "Signed · unsupported schedule";
    case "deal_not_payment_due":
    case "brand_action_required": return "Amount unavailable";
    default: return "Unavailable";
  }
}

function brandReportValue(payment: DealPaymentPreflight): string {
  if (!payment.obligation_id) return "No obligation recorded";
  switch (payment.submission_status) {
    case "brand_reported_sent": return "Historical report · unverified";
    case "brand_reported_cancelled": return "Historical report withdrawn";
    case "not_reported": return "No Cosign payment receipt";
    default: return "Unavailable";
  }
}

function providerConfirmationValue(payment: DealPaymentPreflight): string {
  if (!payment.obligation_id) return "No obligation recorded";
  switch (payment.funding_status) {
    case "not_received": return "No receipt confirmed";
    case "received": return "Receipt confirmed · not cleared";
    case "cleared": return "Funds cleared";
    case "returned": return "Funds returned";
    default: return "Unavailable";
  }
}

function DealPaymentRecord({ row, prefix, retryingDealId, loading, onRetry }: {
  row: BillingDealPayment;
  prefix: string;
  retryingDealId: string | null;
  loading: boolean;
  onRetry: (dealId: string) => void;
}) {
  const { deal, payment } = row;
  const title = deal.campaign_title?.trim() || "Campaign title unavailable";
  const creator = deal.creator_display_name.trim() || "Creator name unavailable";
  const handle = deal.creator_handle.trim();
  const recordId = `${prefix}-deal-${deal.deal_id}`;
  const amount = payment?.amount_minor !== null && payment?.amount_minor !== undefined &&
    payment.currency_code ? formatAmount(payment.amount_minor, payment.currency_code) : null;

  return <article className={`brand-billing__card ${styles.card} ${styles.paymentRecord}`}
    aria-labelledby={`${recordId}-title`}>
    <div className={styles.funding}>
      <div className={styles.fundingHeading}>
        <div>
          <h3 id={`${recordId}-title`}>{title}</h3>
          <p>{creator}{handle ? ` · @${handle.replace(/^@/, "")}` : ""}</p>
        </div>
      </div>
      {row.paymentError || !payment ? <div className={styles.recordError}>
        <p role="alert">Payment status couldn’t be loaded for this deal.</p>
        <button type="button" className={styles.recordButton}
          onClick={() => onRetry(deal.deal_id)} disabled={loading || retryingDealId !== null}
          aria-label={`Retry payment status for ${creator}`}>
          {retryingDealId === deal.deal_id ? "Checking…" : "Retry status"}
        </button>
      </div> : <dl className={styles.paymentStages}>
        <div>
          <dt>Signed terms</dt>
          <dd>{signedTermsValue(payment, amount)}</dd>
        </div>
        <div>
          <dt>Obligation</dt>
          <dd>{obligationValue(payment)}</dd>
        </div>
        <div>
          <dt>Brand report</dt>
          <dd>{brandReportValue(payment)}</dd>
        </div>
        <div>
          <dt>Provider status</dt>
          <dd>{providerConfirmationValue(payment)}</dd>
        </div>
      </dl>}
      {row.statusMessage && <p className={styles.recordStatus} role="status">{row.statusMessage}</p>}
    </div>
  </article>;
}

function DealPaymentRecords({ workspaceId, ownerId, prefix }: {
  workspaceId: string;
  ownerId: string;
  prefix: string;
}) {
  const client = useMemo(() => createBrowserSupabaseClient(), []);
  const [loaded, setLoaded] = useState(() => emptyBillingPage(workspaceId));
  const loadedRef = useRef(loaded);
  const [state, setState] = useState<BillingLoadState>("loading");
  const [retryingDealId, setRetryingDealId] = useState<string | null>(null);
  const requestGeneration = useRef(0);
  const ownerFence = useRef(new AuthenticatedOwnerFence());
  const [authenticatedOwnerId, setAuthenticatedOwnerId] = useState<string | null | undefined>(undefined);
  const normalizedOwnerId = ownerId.trim().toLowerCase();
  const ownerMatches = authenticatedOwnerId?.toLowerCase() === normalizedOwnerId;
  const current = ownerMatches && loaded.workspaceId === workspaceId ? loaded : null;
  const rows = current?.rows ?? [];
  const cursor = current?.nextCursor ?? null;
  const visibleState = authenticatedOwnerId === undefined ? "checking_owner"
    : !ownerMatches ? "owner_mismatch" : current === null ? "loading" : state;
  const loading = visibleState === "loading" || visibleState === "refreshing" || visibleState === "more";

  useEffect(() => {
    let active = true;
    let authEventVersion = 0;
    const applyOwner = (nextOwnerId: string | null) => {
      if (!active) return;
      const normalized = nextOwnerId?.trim().toLowerCase() || null;
      if (ownerFence.current.setOwner(normalized)) {
        requestGeneration.current += 1;
        const empty = emptyBillingPage(workspaceId);
        loadedRef.current = empty;
        setLoaded(empty);
        setRetryingDealId(null);
        setState("loading");
      }
      setAuthenticatedOwnerId(normalized);
    };
    const { data: { subscription } } = client.auth.onAuthStateChange((_event, session) => {
      authEventVersion += 1;
      applyOwner(session?.user.id ?? null);
    });
    const versionAtRead = authEventVersion;
    void client.auth.getUser().then(({ data, error }) => {
      if (active && authEventVersion === versionAtRead) {
        applyOwner(error ? null : data.user?.id ?? null);
      }
    }).catch(() => {
      if (active && authEventVersion === versionAtRead) applyOwner(null);
    });
    return () => {
      active = false;
      subscription.unsubscribe();
      requestGeneration.current += 1;
    };
  }, [client, ownerId, workspaceId]);

  const fetchPage = useCallback(async (before: BrandBillingCursor | null, append: boolean) => {
    const ownerRead = ownerFence.current.begin(ownerId);
    if (!ownerRead) return;
    const request = ++requestGeneration.current;
    const isCurrent = () => request === requestGeneration.current && ownerFence.current.isCurrent(ownerRead, ownerId);
    const previous = loadedRef.current.workspaceId === workspaceId ? loadedRef.current : null;
    const hasRows = Boolean(previous?.rows.length);
    const pageCount = Math.max(previous?.loadedPages ?? 0, 1);
    setState(append ? "more" : hasRows ? "refreshing" : "loading");
    try {
      const accessToken = await captureOwnerAccessToken(client, ownerId);
      if (!isCurrent()) return;
      const ownerClient = createOwnerAccessClient(accessToken);
      const previousSummary = append && previous?.workspaceId === workspaceId
        ? Promise.resolve({ summary: previous.summary, summaryError: previous.summaryError })
        : getBrandPaymentObligationSummary(ownerClient, workspaceId)
          .then((summary) => ({ summary, summaryError: false }))
          .catch((error) => {
            if (isBrandInboxAccessError(error)) throw error;
            return { summary: null, summaryError: true };
          });
      const read = (cursor: BrandBillingCursor | null) => listBrandBillingDeals(ownerClient, workspaceId, cursor);
      const [page, summaryState] = await Promise.all([
        append ? read(before) : refreshBrandBillingPages(pageCount,
          previous?.rows.map((row) => row.deal.deal_id) ?? [], read, isCurrent),
        previousSummary,
      ]);
      if (!page || !isCurrent()) return;
      const pageRows = await Promise.all(page.items.map(async (deal) => {
        try {
          const payment = await getDealPaymentPreflight(ownerClient, deal.deal_id);
          return { deal, payment, paymentError: false } satisfies BillingDealPayment;
        } catch (error) {
          if (isBrandInboxAccessError(error)) return null;
          return { deal, payment: null, paymentError: true } satisfies BillingDealPayment;
        }
      }));
      if (!isCurrent()) return;
      const existingRows = append && previous ? previous.rows : [];
      const rowsById = new Map(existingRows.map((row) => [row.deal.deal_id, row]));
      for (const [index, row] of pageRows.entries()) {
        if (row) rowsById.set(row.deal.deal_id, row);
        else rowsById.delete(page.items[index].deal_id);
      }
      const lostDealAccess = pageRows.includes(null);
      const next = {
        workspaceId,
        rows: [...rowsById.values()],
        nextCursor: page.nextCursor,
        loadedPages: append ? pageCount + 1 : pageCount,
        summary: lostDealAccess ? null : summaryState.summary,
        summaryError: lostDealAccess || summaryState.summaryError,
      };
      loadedRef.current = next;
      setLoaded(next);
      setState("ready");
    } catch (error) {
      if (!isCurrent()) return;
      if (isBrandInboxAccessError(error)) {
        const empty = emptyBillingPage(workspaceId);
        loadedRef.current = empty;
        setLoaded(empty);
        setState("access_denied");
        return;
      }
      setState(append ? "more_error" : hasRows ? "refresh_error" : "error");
    }
  }, [client, ownerId, workspaceId]);

  useEffect(() => {
    if (!ownerMatches) return;
    void fetchPage(null, false);
    return () => { requestGeneration.current += 1; };
  }, [authenticatedOwnerId, fetchPage, ownerMatches]);

  useEffect(() => {
    if (!ownerMatches || loading || retryingDealId !== null) return;
    let running = false;
    const recheck = () => {
      if (running || document.visibilityState !== "visible" || navigator.onLine === false) return;
      running = true;
      void fetchPage(null, false).finally(() => { running = false; });
    };
    const stop = startVisibleOnlineRefreshPoll(recheck);
    window.addEventListener("focus", recheck);
    window.addEventListener("pageshow", recheck);
    window.addEventListener("online", recheck);
    document.addEventListener("visibilitychange", recheck);
    return () => {
      stop();
      window.removeEventListener("focus", recheck);
      window.removeEventListener("pageshow", recheck);
      window.removeEventListener("online", recheck);
      document.removeEventListener("visibilitychange", recheck);
    };
  }, [fetchPage, loading, ownerMatches, retryingDealId]);

  async function retryDealPayment(dealId: string) {
    const ownerRead = ownerFence.current.begin(ownerId);
    if (!ownerRead || loading || retryingDealId !== null) return;
    const request = requestGeneration.current;
    const isCurrent = () => request === requestGeneration.current
      && ownerFence.current.isCurrent(ownerRead, ownerId) && loadedRef.current.workspaceId === workspaceId;
    setRetryingDealId(dealId);
    try {
      const accessToken = await captureOwnerAccessToken(client, ownerId);
      if (!isCurrent()) return;
      const payment = await getDealPaymentPreflight(createOwnerAccessClient(accessToken), dealId);
      if (!isCurrent()) return;
      const next = {
        ...loadedRef.current,
        rows: loadedRef.current.rows.map((row) => row.deal.deal_id === dealId
          ? { deal: row.deal, payment, paymentError: false, statusMessage: "Payment status refreshed." }
          : row),
      };
      loadedRef.current = next;
      setLoaded(next);
    } catch (error) {
      if (isCurrent() && isBrandInboxAccessError(error)) {
        const empty = emptyBillingPage(workspaceId, loadedRef.current.loadedPages);
        loadedRef.current = empty;
        setLoaded(empty);
        await fetchPage(null, false);
      }
    } finally {
      if (ownerFence.current.isCurrent(ownerRead, ownerId)) setRetryingDealId(null);
    }
  }

  return <section className={styles.records} aria-labelledby={`${prefix}-records-title`}>
    <div className={styles.recordsPanel}>
      <div className={styles.recordsHeading}>
        <div>
          <h2 id={`${prefix}-records-title`}>Deal payment records</h2>
          <p className={styles.recordsNote}>
            Brand reports aren’t payment confirmation; provider status needs verification.
          </p>
        </div>
        <button type="button" className={styles.recordButton}
          onClick={() => { void fetchPage(null, false); }} disabled={loading || retryingDealId !== null || !ownerMatches}
          aria-label="Refresh deal payment records">
          {visibleState === "refreshing" ? "Refreshing…" : "Refresh"}
        </button>
      </div>
    {ownerMatches && current && (current.summary !== null || current.summaryError) && <PaymentObligationSummary
      rows={current.summary} error={current.summaryError} prefix={prefix} />}
    {visibleState === "checking_owner" && <p className={styles.recordState} role="status">Checking account access…</p>}
    {visibleState === "owner_mismatch" && <div className={styles.recordError} role="alert">
      <p>{authenticatedOwnerId === null
        ? "Sign in to view this Brand’s billing records."
        : "This billing screen belongs to a different signed-in Brand account."}</p>
      <Link className={styles.recordButton} href="/auth?mode=signin">Sign in to the correct account</Link>
    </div>}
    {visibleState === "access_denied" && <p className={styles.recordError} role="alert">
      You don’t have access to this workspace’s billing records.
    </p>}
    {visibleState === "loading" && <p className={styles.recordState} role="status">Loading deal payment records…</p>}
    {visibleState === "refreshing" && <p className={styles.recordState} role="status">Refreshing deal payment records…</p>}
    {visibleState === "error" && <div className={styles.recordError} role="alert">
      <p>Couldn’t load deal payment records.</p>
      <button type="button" className={styles.recordButton} onClick={() => { void fetchPage(null, false) }}>
        Try again
      </button>
    </div>}
    {visibleState === "refresh_error" && <div className={styles.recordError} role="alert">
      <p>Couldn’t refresh. Loaded values may be out of date.</p>
      <button type="button" className={styles.recordButton} onClick={() => { void fetchPage(null, false) }}>
        Try again
      </button>
    </div>}
    {visibleState === "ready" && rows.length === 0 &&
      <p className={styles.recordState}>No accepted deals yet.</p>}
    {rows.length > 0 && <div className={styles.recordList}>
      {rows.map((row) => <DealPaymentRecord key={row.deal.deal_id} row={row}
        prefix={prefix} retryingDealId={retryingDealId} loading={loading}
        onRetry={(dealId) => { void retryDealPayment(dealId); }}/>) }
    </div>}
    {visibleState === "more" && <p className={styles.recordState} role="status">Loading more deals…</p>}
    {(visibleState === "more" || visibleState === "more_error") && cursor && <button type="button"
      className={styles.recordButton} onClick={() => { void fetchPage(cursor, true); }}
      disabled={visibleState === "more" || retryingDealId !== null}>
      {visibleState === "more" ? "Loading…" : "Retry loading more"}
    </button>}
    {visibleState === "ready" && cursor && <button type="button" className={styles.recordButton}
      onClick={() => { void fetchPage(cursor, true); }} disabled={retryingDealId !== null}>
      Load more
    </button>}
    </div>
  </section>;
}

export function BrandBillingTrigger({ label = "Billing & plan", appearance = "system" }: {
  label?: string;
  appearance?: "light" | "dark" | "system";
}) {
  const dialog = useRef<HTMLDialogElement>(null);
  const prefix = useId();
  return <>
    <button type="button" className={`brand-billing__trigger brand-billing__trigger--${appearance}`}
      aria-haspopup="dialog" onClick={() => dialog.current?.showModal()}>
      {label}
    </button>
    <dialog ref={dialog} className={`brand-billing__sheet brand-billing__sheet--${appearance} ${styles.sheet}`}
      aria-labelledby={`${prefix}-title`}
      onClick={(event) => {
        if (event.target === event.currentTarget) dialog.current?.close();
      }}>
      <form method="dialog">
        <button className="brand-billing__close" aria-label="Close billing and plan">×</button>
      </form>
      <BillingInformation prefix={prefix} headingLevel="h2"/>
    </dialog>
  </>;
}

export function BrandBillingPage({ workspaceId, ownerId, brandName, navigationReady, appearance = "system" }: {
  workspaceId: string;
  ownerId: string;
  brandName: string;
  navigationReady: Record<string, boolean>;
  appearance?: "light" | "dark" | "system";
}) {
  const prefix = useId();
  const settingsHref = `/app/brand/profile/edit?workspace=${encodeURIComponent(workspaceId)}`;
  return <div className={`role-desk role-desk--brand role-desk--${appearance} brand-billing ${styles.theme}`}>
    <header className="brand-campaigns__header">
      <Link href="/" aria-label="Cosign home"><img src="/cosign-wordmark-aligned.png" alt="Cosign"/></Link>
      <span>{brandName}</span>
    </header>
    <main className="brand-billing__main" aria-labelledby={`${prefix}-title`}>
      <BillingInformation prefix={prefix} headingLevel="h1"
        actions={<Link className="brand-billing__back" href={settingsHref}>Back to Brand settings</Link>}/>
      <DealPaymentRecords workspaceId={workspaceId} ownerId={ownerId} prefix={prefix}/>
    </main>
    <DeskNavigation role="brand" current="" workspaceId={workspaceId}
      identityName={brandName} ready={navigationReady}/>
  </div>;
}
