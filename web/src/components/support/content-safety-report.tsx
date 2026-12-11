"use client";

import { useEffect, useId, useRef, useState } from "react";
import Link from "next/link";
import {
  getContentReportReceipt, reportCategories, submitContentSafetyReport,
  type ContentReportTarget, type ReportCategory,
} from "@/lib/supabase/content-safety-reports";
import { createBrowserSupabaseClient } from "@/lib/supabase/browser";
import { validDealId } from "@/lib/supabase/deal-messages";
import { OwnerSessionMismatchError, runWithOwnerAccess } from "@/lib/supabase/owner-access";
import styles from "./content-safety-report.module.css";

type Attempt = { requestId: string; category: ReportCategory; details: string };

export function ContentSafetyReport({ target, userId, returnHref }: {
  target: ContentReportTarget; userId: string | null; returnHref?: string;
}) {
  const [open, setOpen] = useState(false);
  const label = target.kind === "profile" ? "Report profile"
    : target.kind === "campaign" ? "Report campaign" : "Report message";
  if (!userId) return returnHref ? <Link className={styles.trigger}
    href={`/auth?mode=signin&next=${encodeURIComponent(returnHref)}`}>{label}</Link> : null;
  return <>
    <button className={styles.trigger} type="button" onClick={() => setOpen(true)}>{label}</button>
    {open && <ReportDialog label={label} target={target} userId={userId} onClose={() => setOpen(false)} />}
  </>;
}

function ReportDialog({ label, target, userId, onClose }: {
  label: string; target: ContentReportTarget; userId: string; onClose: () => void;
}) {
  const [client] = useState(createBrowserSupabaseClient);
  const heading = useId();
  const dialog = useRef<HTMLDialogElement>(null);
  const busyRef = useRef(false);
  const mounted = useRef(false);
  const scope = "contextId" in target ? target.contextId : "version" in target ? target.version : "";
  const storageKey = `cosign:safety-report:${userId}:${target.kind}:${target.id}:${scope}`;
  const request = useRef<string | null>(null);
  const [attempt, setAttempt] = useState<Attempt | null>(null);
  const [category, setCategory] = useState<ReportCategory>("unsafe_content");
  const [details, setDetails] = useState("");
  const [receipt, setReceipt] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");

  function saveRequest(id: string | null) {
    request.current = id;
    try {
      if (id) window.sessionStorage.setItem(storageKey, id);
      else window.sessionStorage.removeItem(storageKey);
    } catch { /* The current dialog can still resolve the request. */ }
  }

  function presentReceipt(id: string) {
    setReceipt(id);
    setDetails("");
    setAttempt(null);
  }

  useEffect(() => {
    let active = true;
    mounted.current = true;
    const element = dialog.current;
    element?.showModal();
    try {
      const id = window.sessionStorage.getItem(storageKey);
      if (id && validDealId(id)) request.current = id;
    } catch { /* A new report can still be submitted. */ }

    if (request.current) {
      const id = request.current;
      busyRef.current = true;
      setBusy(true);
      void runWithOwnerAccess(client, userId, (owner) => getContentReportReceipt(owner, id)).then((value) => {
        if (active && value) presentReceipt(value);
      }).catch(() => {
        if (active) setError("Couldn’t check the previous report. Try again when connected.");
      }).finally(() => {
        if (active) {
          busyRef.current = false;
          setBusy(false);
        }
      });
    }
    const { data: { subscription } } = client.auth.onAuthStateChange((_event, session) => {
      if (session?.user.id !== userId) element?.close();
    });
    return () => {
      active = false;
      mounted.current = false;
      subscription.unsubscribe();
    };
  }, [client, storageKey, userId]);

  async function send() {
    const trimmed = details.trim();
    if (busyRef.current || !trimmed || Array.from(trimmed).length > 1200) return;
    const retry = request.current !== null;
    const input = attempt ?? { requestId: request.current ?? crypto.randomUUID(), category, details: trimmed };
    busyRef.current = true;
    setBusy(true);
    setError("");
    try {
      if (retry) {
        const confirmed = await runWithOwnerAccess(client, userId,
          (owner) => getContentReportReceipt(owner, input.requestId));
        if (!mounted.current) return;
        if (confirmed) { presentReceipt(confirmed); return; }
      }
      saveRequest(input.requestId);
      setAttempt(input);
      const id = await runWithOwnerAccess(client, userId,
        (owner) => submitContentSafetyReport(owner, target, input));
      if (mounted.current) presentReceipt(id);
    } catch (cause) {
      if (!mounted.current) return;
      const code = cause && typeof cause === "object" && "code" in cause ? cause.code : null;
      const stale = code === "40001" || (code === "P0001" && typeof cause === "object"
        && cause !== null && "message" in cause && cause.message === "content_report_campaign_changed");
      if (cause instanceof OwnerSessionMismatchError) { dialog.current?.close(); return; }
      if (stale || code === "42501" || code === "54000" || code === "22023"
          || code === "23505" || code === "PGRST202") {
        saveRequest(null);
        setAttempt(null);
        setError(stale ? "This campaign brief changed. Reload it before submitting a report."
          : code === "54000" ? "You’ve reached the daily report limit. Try again tomorrow."
          : code === "42501" ? "This item is unavailable for reporting."
          : code === "PGRST202" ? "Reporting is temporarily unavailable." : "Check the report and try again.");
      } else setError("Couldn’t confirm the report. Retrying will check whether it was received.");
    } finally {
      busyRef.current = false;
      if (mounted.current) setBusy(false);
    }
  }

  return <dialog className={styles.dialog} ref={dialog} aria-labelledby={heading} onClose={onClose}
    onCancel={(event) => { if (busy) event.preventDefault(); }}>
    <h2 id={heading}>{label}</h2>
    {receipt ? <p role="status">Report received. Reference <code>{receipt}</code></p> : <form
      onSubmit={(event) => { event.preventDefault(); void send(); }}>
      <label>Reason
        <select value={category} onChange={(event) => setCategory(event.target.value as ReportCategory)}
          disabled={busy || !!attempt}>
          {Object.entries(reportCategories).map(([id, text]) => <option key={id} value={id}>{text}</option>)}
        </select>
      </label>
      <label>What happened?
        <textarea rows={4} value={details} required maxLength={1200} disabled={busy || !!attempt}
          onChange={(event) => setDetails(event.target.value)} />
      </label>
      <p>Only authorized safety reviewers can read your report.</p>
      {error && <p role="alert">{error}</p>}
      <button type="submit" disabled={busy || !details.trim()}>
        {busy ? "Checking report…" : attempt ? "Retry report" : "Submit private report"}
      </button>
    </form>}
    <button className={styles.close} type="button" disabled={busy}
      onClick={() => dialog.current?.close()}>{receipt ? "Done" : "Cancel"}</button>
  </dialog>;
}
