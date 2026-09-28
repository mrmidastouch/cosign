"use client";

import { useEffect, useMemo, useState } from "react";
import {
  approveDealDeliverable, beginDealDeliverableReview, listDealDeliverables,
  normalizeHttpsLink, requestDealDeliverableRevision, submitDealDeliverableLink,
  type DealDeliverable,
} from "@/lib/supabase/deal-deliverables";
import { createBrowserSupabaseClient } from "@/lib/supabase/browser";

type Role = "creator" | "brand";
type PendingSubmit = {
  dealId: string; deliverableId: string; expectedVersion: number;
  requestId: string; url: string;
};
const uuid = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;
const canSubmit = new Set(["not_started", "submitted", "replaced_pre_review", "revision_requested", "resubmitted"]);
const canReview = new Set(["submitted", "replaced_pre_review", "resubmitted"]);

function label(item: DealDeliverable): string {
  switch (item.state) {
    case "not_started": return "Not submitted";
    case "submitted": return "Submitted · awaiting Brand";
    case "replaced_pre_review": return "Link replaced · awaiting Brand";
    case "in_review": return "Brand reviewing version " + item.reviewed_version;
    case "revision_requested": return "Revision requested";
    case "resubmitted": return "Revised · awaiting Brand";
    case "approved": return "Approved";
  }
}
function actionError(cause: unknown): string {
  const code = typeof cause === "object" && cause !== null && "code" in cause
    ? String(cause.code) : "";
  if (code === "40001") return "This deliverable changed. Refresh it before trying again.";
  if (code === "42501" || code === "28000") return "You no longer have access to this deliverable.";
  if (code === "55000") return "This action is no longer available for the current state.";
  if (code === "22023") return "Check the link or feedback and try again.";
  if (code === "23505") return "This action conflicts with an earlier request.";
  return "The result is not confirmed. The latest saved state has been checked.";
}
function rejected(cause: unknown): boolean {
  return typeof cause === "object" && cause !== null && "code" in cause
    && ["40001", "42501", "28000", "55000", "22023", "23505"].includes(String(cause.code));
}

export function DealDeliverablesPanel({ dealId, userId, role, appearance = "system" }: {
  dealId: string; userId: string; role: Role; appearance?: "light" | "dark" | "system";
}) {
  const client = useMemo(() => createBrowserSupabaseClient(), []);
  const storageKey = "cosign:deliverable-submit:" + role + ":" + userId + ":" + dealId;
  const [items, setItems] = useState<DealDeliverable[]>([]);
  const [drafts, setDrafts] = useState<Record<string, string>>({});
  const [feedback, setFeedback] = useState<Record<string, string>>({});
  const [pending, setPending] = useState<PendingSubmit | null>(null);
  const [loadState, setLoadState] = useState<"loading" | "ready" | "error">("loading");
  const [notice, setNotice] = useState("");
  const [busyId, setBusyId] = useState<string | null>(null);
  const [retry, setRetry] = useState(0);

  async function refresh() {
    const result = await listDealDeliverables(client, dealId);
    setItems(result);
    return result;
  }
  function storePending(attempt: PendingSubmit | null) {
    setPending(attempt);
    try {
      if (attempt) window.sessionStorage.setItem(storageKey, JSON.stringify(attempt));
      else window.sessionStorage.removeItem(storageKey);
    } catch { /* The server still enforces idempotency for an in-memory retry. */ }
  }

  useEffect(() => {
    let active = true;
    setLoadState("loading");
    try {
      const saved = window.sessionStorage.getItem(storageKey);
      if (saved) {
        const attempt = JSON.parse(saved) as PendingSubmit;
        if (attempt.dealId !== dealId || !uuid.test(attempt.deliverableId)
            || !uuid.test(attempt.requestId) || !Number.isInteger(attempt.expectedVersion)
            || normalizeHttpsLink(attempt.url) !== attempt.url) throw new Error("Invalid retry.");
        setPending(attempt);
        setDrafts((current) => ({ ...current, [attempt.deliverableId]: attempt.url }));
      }
    } catch {
      try { window.sessionStorage.removeItem(storageKey); } catch { /* Storage unavailable. */ }
    }
    refresh().then(() => { if (active) setLoadState("ready"); },
      () => { if (active) setLoadState("error"); });
    return () => { active = false; };
  }, [client, dealId, retry, storageKey]);

  useEffect(() => {
    if (!items.length || !window.location.hash.startsWith("#deliverable-")) return;
    const frame = window.requestAnimationFrame(() => {
      const target = document.getElementById(window.location.hash.slice(1));
      if (!target) return;
      const reduceMotion = window.matchMedia("(prefers-reduced-motion: reduce)").matches;
      target.scrollIntoView({ block: "start", behavior: reduceMotion ? "auto" : "smooth" });
      target.querySelector<HTMLElement>("h3")?.focus({ preventScroll: true });
    });
    return () => window.cancelAnimationFrame(frame);
  }, [items]);

  async function submit(item: DealDeliverable, retrySaved: boolean) {
    if (busyId) return;
    const url = normalizeHttpsLink(retrySaved && pending?.deliverableId === item.deliverable_id
      ? pending.url : drafts[item.deliverable_id] ?? "");
    if (!url) { setNotice("Enter a valid HTTPS link for " + item.title + "."); return; }
    const attempt = retrySaved && pending?.deliverableId === item.deliverable_id
      ? pending : {
        dealId, deliverableId: item.deliverable_id, expectedVersion: item.current_version,
        requestId: crypto.randomUUID(), url,
      };
    setBusyId(item.deliverable_id);
    setNotice("");
    if (!retrySaved) storePending(attempt);
    try {
      await submitDealDeliverableLink(client, attempt);
      storePending(null);
      setDrafts((current) => ({ ...current, [item.deliverable_id]: "" }));
      setNotice("Your link submission was confirmed.");
      await refresh();
      setLoadState("ready");
    } catch (cause) {
      if (rejected(cause)) {
        storePending(null);
        setNotice(actionError(cause));
      } else {
        try {
          const latest = await refresh();
          const current = latest.find((row) => row.deliverable_id === item.deliverable_id);
          const confirmed = current?.submission_history.some((row) =>
            row.request_id === attempt.requestId) || current?.current_request_id === attempt.requestId;
          if (confirmed) {
            storePending(null);
            setNotice("Your link submission was confirmed in saved history.");
          } else {
            setNotice("The result is uncertain. Retry the same link to confirm it.");
          }
          setLoadState("ready");
        } catch {
          setNotice("The result is uncertain. Retry the same link to confirm it.");
        }
      }
    } finally { setBusyId(null); }
  }

  async function reviewAction(item: DealDeliverable, action: "begin" | "revision" | "approve") {
    if (busyId) return;
    setBusyId(item.deliverable_id);
    setNotice("");
    const requestId = crypto.randomUUID();
    try {
      if (action === "begin") await beginDealDeliverableReview(client, {
        dealId, deliverableId: item.deliverable_id,
        expectedVersion: item.current_version, requestId,
      });
      else if (action === "revision") await requestDealDeliverableRevision(client, {
        dealId, deliverableId: item.deliverable_id,
        expectedVersion: item.reviewed_version ?? item.current_version,
        requestId, feedback: feedback[item.deliverable_id] ?? "",
      });
      else await approveDealDeliverable(client, {
        dealId, deliverableId: item.deliverable_id,
        expectedVersion: item.reviewed_version ?? item.current_version, requestId,
      });
      setFeedback((current) => ({ ...current, [item.deliverable_id]: "" }));
      setNotice(action === "begin" ? "Review started for the current version."
        : action === "revision" ? "Revision feedback was sent." : "Deliverable approval was saved.");
      await refresh();
      setLoadState("ready");
    } catch (cause) {
      setNotice(actionError(cause));
      try { await refresh(); setLoadState("ready"); }
      catch { setLoadState("error"); }
    } finally { setBusyId(null); }
  }

  return <section className={`deal-deliverables deal-deliverables--${appearance}`}
    aria-labelledby={"deliverables-heading-" + role}>
    <div className="deal-deliverables__heading">
      <div><p className="deal-deliverables__eyebrow">
        {role === "creator" ? "Your work" : "Campaign review"}
      </p><h2 id={"deliverables-heading-" + role}>Deliverables</h2></div>
      <button type="button" className="is-quiet" disabled={loadState === "loading" || busyId !== null}
        onClick={() => { setLoadState("loading"); void refresh().then(
          () => setLoadState("ready"), () => setLoadState("error")); }}>Refresh</button>
    </div>
    {loadState === "loading" && <p className="deal-deliverables__state" role="status">Loading deliverables…</p>}
    {loadState === "error" && <div className="deal-deliverables__state" role="alert">
      <p>Deliverables could not load. No action is confirmed until the saved state refreshes.</p>
      <button type="button" onClick={() => {
        setLoadState("loading");
        void refresh().then(() => setLoadState("ready"), () => setLoadState("error"));
      }}>Try again</button>
    </div>}
    {notice && <p className="deal-deliverables__notice" role="status">{notice}</p>}
    {loadState === "ready" && items.length === 0 && <p className="deal-deliverables__state">
      This deal’s pinned campaign version has no structured deliverable checklist.
    </p>}
    {loadState === "ready" && <ol className="deal-deliverables__list">
      {items.map((item) => {
        const url = item.current_url ? normalizeHttpsLink(item.current_url) : null;
        const busy = busyId === item.deliverable_id;
        const isPending = pending?.deliverableId === item.deliverable_id;
        const blockedByPending = pending !== null && !isPending;
        const latestFeedback = [...item.review_history].reverse()
          .find((event) => event.event === "revision_requested")?.feedback;
        return <li className="deal-deliverable" id={"deliverable-" + item.deliverable_id}
          key={item.deliverable_id}>
          <div className="deal-deliverable__top">
            <span className="deal-deliverable__number">{item.item_position}</span>
            <div className="deal-deliverable__title">
              <h3 tabIndex={-1}>{item.title}</h3><span className="deal-deliverable__state">{label(item)}</span>
            </div>
          </div>
          {item.instructions && <p className="deal-deliverable__instructions">{item.instructions}</p>}
          {url && <a className="deal-deliverable__link" href={url}
            target="_blank" rel="noopener noreferrer">Open version {item.current_version} link ↗</a>}
          {!item.workflow_open && item.state !== "approved" && <p className="deal-deliverable__hint">
            Submission and review open when the signed deal is in progress.
          </p>}
          {role === "creator" && item.state === "in_review" && <p className="deal-deliverable__hint">
            Version {item.reviewed_version} is with the Brand for review.
          </p>}
          {role === "creator" && item.state === "revision_requested" && latestFeedback
            && <div className="deal-deliverable__feedback">
              <strong>Brand feedback</strong><p>{latestFeedback}</p>
            </div>}
          {role === "brand" && item.workflow_open && canReview.has(item.state)
            && <button type="button" disabled={busyId !== null || blockedByPending}
              onClick={() => void reviewAction(item, "begin")}>
              {busy ? "Opening review…" : "Review latest link"}
            </button>}
          {role === "brand" && item.workflow_open && item.state === "in_review" && <>
            <label className="deal-deliverable__label" htmlFor={"feedback-" + item.deliverable_id}>
              Revision feedback
            </label>
            <textarea id={"feedback-" + item.deliverable_id} rows={3} maxLength={2000}
              placeholder="Describe what should change"
              value={feedback[item.deliverable_id] ?? ""} disabled={busyId !== null}
              onChange={(event) => setFeedback((current) => ({
                ...current, [item.deliverable_id]: event.target.value,
              }))} />
            <div className="deal-deliverable__actions">
              <button type="button" disabled={busyId !== null
                  || !(feedback[item.deliverable_id] ?? "").trim()}
                onClick={() => void reviewAction(item, "revision")}>
                {busy ? "Sending…" : "Request revision"}
              </button>
              <button type="button" className="is-secondary" disabled={busyId !== null}
                onClick={() => void reviewAction(item, "approve")}>Approve deliverable</button>
            </div>
          </>}
          {item.review_started_at && <details className="deal-deliverable__history">
            <summary>Submission and review history</summary>
            <ol>{item.submission_history.map((submission) => <li key={submission.version}>
              <span>Version {submission.version}</span>
              <a href={normalizeHttpsLink(submission.url) ?? undefined}
                target="_blank" rel="noopener noreferrer">Open link</a>
              <time dateTime={submission.submitted_at}>
                {new Date(submission.submitted_at).toLocaleString()}
              </time>
            </li>)}</ol>
            {item.review_history.length > 0 && <ol aria-label="Review history">
              {item.review_history.map((event, index) => <li
                key={item.deliverable_id + "-" + event.version + "-" + index}>
                <span>{event.event === "review_started" ? "Review started"
                  : event.event === "revision_requested" ? "Revision requested" : "Approved"}
                  · version {event.version}</span>
                {event.feedback && <p>{event.feedback}</p>}
                <time dateTime={event.occurred_at}>
                  {new Date(event.occurred_at).toLocaleString()}
                </time>
              </li>)}
            </ol>}
          </details>}
          {role === "creator" && canSubmit.has(item.state) && item.workflow_open && <form
            className="deal-deliverable__form" onSubmit={(event) => {
              event.preventDefault(); void submit(item, isPending);
            }}>
            <label htmlFor={"link-" + item.deliverable_id}>
              {item.current_version > 0 ? "Replace link" : "Submission link"}
            </label>
            <input id={"link-" + item.deliverable_id} type="url" inputMode="url"
              autoComplete="url" maxLength={2048} placeholder="https://…"
              value={drafts[item.deliverable_id] ?? ""}
              disabled={busyId !== null || isPending || blockedByPending}
              onChange={(event) => setDrafts((current) => ({
                ...current, [item.deliverable_id]: event.target.value,
              }))} />
            {isPending ? <div className="deal-deliverable__actions">
              <button type="submit" disabled={busyId !== null}>
                {busy ? "Checking…" : "Retry same link"}
              </button>
              <button type="button" className="is-secondary" disabled={busyId !== null}
                onClick={() => {
                  storePending(null);
                  setDrafts((current) => ({ ...current, [item.deliverable_id]: "" }));
                  setNotice("Retry discarded; refresh the saved state before a new submission.");
                  setRetry((current) => current + 1);
                }}>Discard retry</button>
            </div> : <button type="submit" disabled={busyId !== null || blockedByPending}>
              {busy ? "Submitting…" : "Submit link"}
            </button>}
          </form>}
        </li>;
      })}
    </ol>}
  </section>;
}
