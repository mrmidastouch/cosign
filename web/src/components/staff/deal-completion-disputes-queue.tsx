"use client";

import Link from "next/link";
import { useRef, useState, type FormEvent } from "react";
import { CompletionDisputeEvidence } from "@/components/deals/deal-completion-dispute-panel";
import caseStyles from "@/components/deals/deal-completion-dispute.module.css";
import { createBrowserSupabaseClient } from "@/lib/supabase/browser";
import {
  commitDisputeAction, disputeOutcomes, disputeRejection, listStaffDisputes,
  type DisputeAction, type DisputeOutcome, type StaffDispute, type StaffDisputeFilter,
} from "@/lib/supabase/deal-completion-disputes";
import { OwnerSessionMismatchError } from "@/lib/supabase/owner-access";
import { runWithStaffSession, type StaffSession } from "@/lib/supabase/staff-session";
import styles from "./staff-workspace.module.css";

const filters: Record<StaffDisputeFilter, string> = {
  all: "All cases",
  open: "Open",
  creator_responded: "Creator responded",
  resolved: "Resolved",
};

function isDenied(cause: unknown) {
  return cause instanceof OwnerSessionMismatchError
    || (typeof cause === "object" && cause !== null && "code" in cause
      && (cause.code === "42501" || cause.code === "28000"));
}

export function DealCompletionDisputesQueue({ initial, session, appearance }: {
  initial: Awaited<ReturnType<typeof listStaffDisputes>>;
  session: StaffSession;
  appearance: "light" | "dark" | "system";
}) {
  const client = createBrowserSupabaseClient();
  const [page, setPage] = useState(initial);
  const [filter, setFilter] = useState<StaffDisputeFilter>("all");
  const [selectedId, setSelectedId] = useState<string | null>(null);
  const [outcome, setOutcome] = useState<DisputeOutcome>("creator_upheld");
  const [summary, setSummary] = useState("");
  const [pending, setPending] = useState<DisputeAction | null>(null);
  const [busy, setBusy] = useState(false);
  const [failed, setFailed] = useState(false);
  const [denied, setDenied] = useState(false);
  const [notice, setNotice] = useState("");
  const inFlight = useRef(false);

  function clearDenied() {
    setDenied(true);
    setPage({ rows: [], next: null });
    setSelectedId(null);
    setPending(null);
    setSummary("");
    setNotice("");
  }

  async function read(nextFilter: StaffDisputeFilter, append: boolean) {
    setFailed(false);
    try {
      const loaded = await runWithStaffSession(client, session, (owner) =>
        listStaffDisputes(owner, nextFilter, append ? page.next ?? undefined : undefined));
      setFilter(nextFilter);
      setPage((current) => ({
        rows: append ? [...current.rows, ...loaded.rows.filter((row) =>
          !current.rows.some((existing) => existing.dispute_id === row.dispute_id))] : loaded.rows,
        next: loaded.next,
      }));
    } catch (cause) {
      if (isDenied(cause)) clearDenied();
      else setFailed(true);
    }
  }

  async function browse(nextFilter: StaffDisputeFilter, append = false) {
    if (inFlight.current || pending || denied) return;
    inFlight.current = true;
    setBusy(true);
    try {
      if (nextFilter !== filter) {
        setSelectedId(null);
        setSummary("");
      }
      await read(nextFilter, append);
    } finally {
      inFlight.current = false;
      setBusy(false);
    }
  }

  async function resolve(action: DisputeAction, retry: boolean) {
    if (inFlight.current || denied) return;
    inFlight.current = true;
    setBusy(true);
    setPending(action);
    setNotice("");
    try {
      const committed = await runWithStaffSession(client, session, (owner) =>
        commitDisputeAction(owner, action, retry));
      if (!committed) return;
      setNotice("Decision recorded.");
      setSummary("");
      await read(filter, false);
      setPending(null);
    } catch (cause) {
      if (isDenied(cause)) clearDenied();
      else {
        const message = disputeRejection(cause);
        if (message) {
          setNotice(message);
          await read(filter, false);
          setPending(null);
        }
      }
    } finally {
      inFlight.current = false;
      setBusy(false);
    }
  }

  function submit(event: FormEvent<HTMLFormElement>, dispute: StaffDispute) {
    event.preventDefault();
    const narrative = summary.trim();
    if (pending || failed || narrative.length < 20 || narrative.length > 2000) return;
    void resolve({
      operation: "resolve", disputeId: dispute.dispute_id, dealId: dispute.deal_id,
      version: dispute.version, requestId: crypto.randomUUID(), outcome, narrative,
    }, false);
  }

  return <div className={`role-desk role-desk--${appearance} staff-workspace staff-console ${styles.console} ${styles.disputes}`}>
    <main className="role-desk__main staff-console__main">
      <Link href="/staff">Staff console</Link>
      <h1>Completion disputes</h1>
      {denied ? <p role="alert">Completion disputes are unavailable for your current Staff session.</p> : <>
        <div className={caseStyles.actions} aria-label="Filter disputes" role="group">
          {Object.entries(filters).map(([value, label]) => <button
            type="button" key={value} className={filter === value ? undefined : caseStyles.secondary}
            aria-pressed={filter === value} disabled={busy || Boolean(pending)}
            onClick={() => void browse(value as StaffDisputeFilter)}>{label}</button>)}
          <button type="button" className={caseStyles.secondary}
            disabled={busy || Boolean(pending)} onClick={() => void browse(filter)}>Refresh queue</button>
        </div>
        {failed && <p role="alert">Couldn’t refresh the queue. Try again before recording a decision.</p>}
        {notice && <p role="status">{notice}</p>}
        {pending && <div className={caseStyles.actions}>
          <p role="status">{busy ? "Checking the saved decision…" : "The decision is unconfirmed."}</p>
          {!busy && <button type="button" onClick={() => void resolve(pending, true)}>Check and retry decision</button>}
        </div>}
        <div className={caseStyles.queue} aria-busy={busy}>
          {page.rows.length === 0 && !failed && <p>No cases in this view.</p>}
          {page.rows.map((dispute) => {
            const selected = dispute.dispute_id === selectedId;
            const responseDeadline = Date.parse(dispute.filed_at) + 7 * 24 * 60 * 60 * 1000;
            const canResolve = dispute.status === "creator_responded"
              || (dispute.status === "open" && Date.now() >= responseDeadline);
            return <article className={caseStyles.caseCard} key={dispute.dispute_id}>
              <div className={caseStyles.caseHeading}>
                <div>
                  <h2>{dispute.campaign_title}</h2>
                  <p>{dispute.brand_name}{dispute.creator_handle && ` · @${dispute.creator_handle}`}</p>
                </div>
                <button type="button" className={caseStyles.secondary} aria-expanded={selected}
                  aria-controls={`case-${dispute.dispute_id}`} disabled={busy || Boolean(pending)}
                  onClick={() => { setSelectedId(selected ? null : dispute.dispute_id); setSummary(""); setOutcome("creator_upheld"); }}>
                  {selected ? "Close case" : "Review case"}
                </button>
              </div>
              {selected && <div id={`case-${dispute.dispute_id}`} className={caseStyles.panel}>
                <CompletionDisputeEvidence dispute={dispute}/>
                {dispute.status === "open" && !canResolve && <p>Response deadline {new Date(responseDeadline)
                  .toLocaleString([], { dateStyle: "medium", timeStyle: "short" })}</p>}
                {canResolve && !pending && <form className={caseStyles.form} onSubmit={(event) => submit(event, dispute)}>
                  <label>Decision
                    <select value={outcome} onChange={(event) => setOutcome(event.target.value as DisputeOutcome)}>
                      {Object.entries(disputeOutcomes).map(([value, label]) => <option key={value} value={value}>{label}</option>)}
                    </select>
                  </label>
                  <label>Summary for both parties
                    <textarea required rows={4} minLength={20} maxLength={2000} value={summary}
                      onChange={(event) => setSummary(event.target.value)}/>
                  </label>
                  <p className={caseStyles.hint}>20–2,000 characters.</p>
                  <div className={caseStyles.actions}>
                    <button type="submit" disabled={busy || failed || summary.trim().length < 20}>Record decision</button>
                  </div>
                </form>}
              </div>}
            </article>;
          })}
        </div>
        {page.next && <button type="button" className={caseStyles.secondary}
          disabled={busy || Boolean(pending)} onClick={() => void browse(filter, true)}>Load more cases</button>}
      </>}
    </main>
  </div>;
}
