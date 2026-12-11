"use client";

import { useCallback, useEffect, useRef, useState, type FormEvent } from "react";
import Link from "next/link";
import { createBrowserSupabaseClient } from "@/lib/supabase/browser";
import { OwnerSessionMismatchError, runWithOwnerAccess } from "@/lib/supabase/owner-access";
import {
  commitDisputeAction, disputeOutcomes, disputeReasons, disputeRejection, getPartyDispute,
  listDisputableDeliverables, type DisputableDeliverable, type DisputeAction, type DisputeReason,
  type PartyDispute, type StaffDispute,
} from "@/lib/supabase/deal-completion-disputes";
import styles from "./deal-completion-dispute.module.css";

const labels = {
  open: "Awaiting Creator response",
  creator_responded: "Ready for Cosign review",
  creator_upheld: "Returned to completion review",
  brand_upheld: "Revision requested",
};

export function CompletionDisputeEvidence({ dispute }: { dispute: PartyDispute | StaffDispute }) {
  return <div className={styles.evidence}>
    <div className={styles.caseHeading}>
      <strong>{dispute.deliverable_title} · Version {dispute.deliverable_version}</strong>
      <span>{dispute.status === "open" && Date.now() >= Date.parse(dispute.filed_at) + 7 * 24 * 60 * 60 * 1000
        ? "Response window closed" : labels[dispute.status]}</span>
    </div>
    <dl>
      <dt>Brand reason · {disputeReasons[dispute.reason_code]}</dt>
      <dd>{dispute.brand_statement}</dd>
      {dispute.creator_response && <>
        <dt>Creator response</dt>
        <dd>{dispute.creator_response}</dd>
      </>}
      {dispute.outcome && dispute.resolution_summary && <>
        <dt>Cosign decision · {disputeOutcomes[dispute.outcome]}</dt>
        <dd>{dispute.resolution_summary}</dd>
      </>}
    </dl>
  </div>;
}

function itemKey(item: DisputableDeliverable) {
  return `${item.deliverable_id}:${item.current_version}`;
}

export function DealCompletionDisputePanel({
  dealId, userId, workspaceId, notificationId, stage, disabled, onPendingChange, onSaved,
}: {
  dealId: string; userId: string; workspaceId?: string; notificationId?: string; stage: string;
  disabled: boolean; onPendingChange: (pending: boolean) => void; onSaved: () => Promise<unknown>;
}) {
  const client = createBrowserSupabaseClient();
  const [snapshot, setSnapshot] = useState<{ dispute: PartyDispute | null; items: DisputableDeliverable[] } | null>(null);
  const [reading, setReading] = useState(true);
  const [readFailed, setReadFailed] = useState(false);
  const [filing, setFiling] = useState(false);
  const [selection, setSelection] = useState("");
  const [reason, setReason] = useState<DisputeReason>("scope_mismatch");
  const [narrative, setNarrative] = useState("");
  const [pending, setPending] = useState<DisputeAction | null>(null);
  const [saving, setSaving] = useState(false);
  const [notice, setNotice] = useState("");
  const sequence = useRef(0);
  const inFlight = useRef(false);
  const mounted = useRef(false);

  const load = useCallback(async () => {
    const request = ++sequence.current;
    setReading(true);
    setReadFailed(false);
    try {
      const value = await runWithOwnerAccess(client, userId, async (owner) => {
        const dispute = await getPartyDispute(owner, dealId, notificationId);
        const items = !notificationId && workspaceId && stage === "creator_marked_complete"
          ? await listDisputableDeliverables(owner, dealId, workspaceId) : [];
        return { dispute, items };
      });
      if (request === sequence.current) setSnapshot(value);
    } catch (cause) {
      if (request !== sequence.current) return;
      setSnapshot(null);
      const denied = cause instanceof OwnerSessionMismatchError
        || (typeof cause === "object" && cause !== null && "code" in cause && cause.code === "42501");
      setReadFailed(!denied);
    } finally {
      if (request === sequence.current) setReading(false);
    }
  }, [client, dealId, notificationId, stage, userId, workspaceId]);

  useEffect(() => {
    mounted.current = true;
    return () => {
      mounted.current = false;
      onPendingChange(false);
    };
  }, [onPendingChange]);

  useEffect(() => {
    void load();
    return () => { sequence.current += 1; };
  }, [load]);

  const dispute = snapshot?.dispute ?? null;
  const items = snapshot?.items ?? [];
  const selectedItem = items.find((item) => itemKey(item) === selection) ?? (selection ? null : items[0]);
  const canFile = workspaceId && stage === "creator_marked_complete" && items.length > 0;
  const canRespond = !workspaceId && stage === "brand_dispute" && dispute?.creator_can_respond;
  const text = narrative.trim();

  async function save(action: DisputeAction, retry: boolean) {
    if (inFlight.current || disabled) return;
    inFlight.current = true;
    setSaving(true);
    setPending(action);
    onPendingChange(true);
    setNotice("");
    try {
      const committed = await runWithOwnerAccess(client, userId, (owner) =>
        commitDisputeAction(owner, action, retry));
      if (!mounted.current) return;
      if (!committed) return;
      setNotice(action.operation === "file" ? "Dispute filed." : "Response sent.");
      setNarrative("");
      setFiling(false);
      await Promise.all([load(), onSaved()]);
      if (mounted.current) {
        setPending(null);
        onPendingChange(false);
      }
    } catch (cause) {
      if (!mounted.current) return;
      const message = disputeRejection(cause);
      if (cause instanceof OwnerSessionMismatchError) {
        setSnapshot(null);
        setNarrative("");
        setFiling(false);
        setPending(null);
        onPendingChange(false);
      } else if (message) {
        setNotice(message);
        await Promise.all([load(), onSaved()]);
        if (mounted.current) {
          setPending(null);
          onPendingChange(false);
        }
      }
    } finally {
      inFlight.current = false;
      if (mounted.current) setSaving(false);
    }
  }

  function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (reading || pending || text.length < 20 || text.length > 4000) return;
    const attempt = { dealId, requestId: crypto.randomUUID(), narrative: text };
    if (canFile && filing && selectedItem) void save({
      ...attempt, operation: "file", reason, deliverableId: selectedItem.deliverable_id,
      version: selectedItem.current_version,
    }, false);
    else if (canRespond && dispute) void save({
      ...attempt, operation: "respond", disputeId: dispute.dispute_id, version: dispute.version,
    }, false);
  }

  const showForm = (canFile && filing) || canRespond;
  const showPanel = Boolean(notificationId || readFailed || dispute || canFile || pending || notice || stage === "brand_dispute");
  const anchorReady = showPanel && (Boolean(snapshot) || readFailed);
  useEffect(() => {
    if (!anchorReady || window.location.hash !== "#deal-completion-dispute") return;
    const frame = window.requestAnimationFrame(() => {
      document.getElementById("deal-completion-dispute")?.scrollIntoView({ block: "start" });
      document.getElementById("deal-completion-dispute-heading")?.focus({ preventScroll: true });
    });
    return () => window.cancelAnimationFrame(frame);
  }, [anchorReady]);
  if (!showPanel) return null;
  return <section id="deal-completion-dispute" className={styles.panel} aria-labelledby="deal-completion-dispute-heading">
    <div className={styles.caseHeading}>
      <h3 id="deal-completion-dispute-heading" tabIndex={-1}>Completion dispute</h3>
      {(dispute || stage === "brand_dispute" || readFailed) && <button type="button" className={styles.secondary}
        onClick={() => { void load(); void onSaved(); }} disabled={reading || saving}>Refresh dispute</button>}
    </div>
    {readFailed && <p role="alert">Couldn’t load the dispute. Refresh to try again.</p>}
    {notificationId && !reading && !readFailed && !dispute && <p>This dispute notice is unavailable.</p>}
    {dispute && <CompletionDisputeEvidence dispute={dispute}/>}
    {dispute?.status === "open" && <p>
      Response deadline <time dateTime={dispute.creator_response_deadline_at}>
        {new Date(dispute.creator_response_deadline_at).toLocaleString([], { dateStyle: "medium", timeStyle: "short" })}
      </time>
    </p>}
    {canFile && !filing && !pending && <div>
      <button type="button" className={styles.secondary} disabled={disabled || reading}
        onClick={() => { setSelection(itemKey(items[0])); setFiling(true); }}>Dispute completion</button>
    </div>}
    {showForm && !pending && <form className={styles.form} onSubmit={submit}>
      {canFile && filing && <>
        <label>Approved deliverable
          <select value={selectedItem ? itemKey(selectedItem) : ""} required onChange={(event) => setSelection(event.target.value)}>
            {!selectedItem && <option value="">Choose a deliverable</option>}
            {items.map((item) => <option key={itemKey(item)} value={itemKey(item)}>{item.title} · Version {item.current_version}</option>)}
          </select>
        </label>
        <label>Reason
          <select value={reason} onChange={(event) => setReason(event.target.value as DisputeReason)}>
            {Object.entries(disputeReasons).map(([value, label]) => <option key={value} value={value}>{label}</option>)}
          </select>
        </label>
        <p>Filing pauses completion review. The Creator has seven days to respond.</p>
      </>}
      <label>{canRespond ? "Your response" : "What needs review?"}
        <textarea value={narrative} onChange={(event) => setNarrative(event.target.value)}
          required minLength={20} maxLength={4000} rows={4}/>
      </label>
      <p className={styles.hint}>20–4,000 characters. Both parties and the Cosign reviewer can read it.</p>
      <div className={styles.actions}>
        <button type="submit" disabled={disabled || reading || text.length < 20 || (Boolean(canFile) && !selectedItem)}>
          {canRespond ? "Send response" : "File dispute"}
        </button>
        {canFile && <button type="button" className={styles.secondary} onClick={() => setFiling(false)}>Cancel</button>}
      </div>
    </form>}
    {pending && <div className={styles.actions}>
      <p role="status">{saving ? "Checking the saved update…" : "The update is unconfirmed."}</p>
      {!saving && <button type="button" disabled={disabled} onClick={() => void save(pending, true)}>Check and retry</button>}
    </div>}
    {notice && <p role="status">{notice}</p>}
    {notificationId && !pending && <Link href={workspaceId
      ? `/brand/inbox/${dealId}?workspace=${workspaceId}#deal-payment`
      : `/deals/${dealId}#deal-payment`}>Back to current deal status</Link>}
  </section>;
}
