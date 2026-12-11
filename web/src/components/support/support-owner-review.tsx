"use client";

import { useEffect, useMemo, useRef, useState } from "react";
import { createBrowserSupabaseClient } from "@/lib/supabase/browser";
import { OwnerSessionMismatchError, runWithOwnerAccess } from "@/lib/supabase/owner-access";
import {
  getSupportTicketOwnerReview, SupportTicketError, transitionSupportTicketOwnerReview,
  type SupportOwnerReviewAttempt,
} from "@/lib/supabase/support-tickets";
import styles from "./support-owner-review.module.css";

type Review = Awaited<ReturnType<typeof getSupportTicketOwnerReview>>;
type ReviewResult = Awaited<ReturnType<typeof transitionSupportTicketOwnerReview>>;
const uuid = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;

function readPendingReview(key: string, ticketId: string, nextState: SupportOwnerReviewAttempt["nextState"]) {
  try {
    const raw = window.sessionStorage.getItem(key);
    const saved: Partial<SupportOwnerReviewAttempt> | null = raw ? JSON.parse(raw) : null;
    if (!saved || saved.ticketId !== ticketId || saved.nextState !== nextState
        || typeof saved.requestId !== "string" || !uuid.test(saved.requestId)
        || typeof saved.expectedVersion !== "number" || !Number.isSafeInteger(saved.expectedVersion)
        || saved.expectedVersion < 1) return null;
    return {
      ticketId, nextState, requestId: saved.requestId, expectedVersion: saved.expectedVersion,
    };
  } catch { return null; }
}

function savePendingReview(key: string, attempt: SupportOwnerReviewAttempt | null) {
  try {
    if (attempt) window.sessionStorage.setItem(key, JSON.stringify(attempt));
    else window.sessionStorage.removeItem(key);
  } catch {
    // The mounted view can still retry an unconfirmed request in memory.
  }
}

export function SupportOwnerReview({ ticketId, ticketVersion, userId, staff, disabled, onUpdated, onReload }: {
  ticketId: string;
  ticketVersion: number;
  userId: string;
  staff: boolean;
  disabled: boolean;
  onUpdated: (result: ReviewResult) => void;
  onReload: () => void;
}) {
  const client = useMemo(() => createBrowserSupabaseClient(), []);
  const reviewState = staff ? "reviewed" : "requested";
  const storageKey = `cosign:support-owner-review:v1:${userId.toLowerCase()}:${ticketId.toLowerCase()}`;
  const [review, setReview] = useState<Review>(null);
  const [pending, setPending] = useState<SupportOwnerReviewAttempt | null>(null);
  const [busy, setBusy] = useState(false);
  const [loadError, setLoadError] = useState(false);
  const [notice, setNotice] = useState<string | null>(null);
  const [reload, setReload] = useState(0);
  const requestInFlight = useRef(false);
  const mounted = useRef(false);

  useEffect(() => {
    mounted.current = true;
    setPending(readPendingReview(storageKey, ticketId, reviewState));
    return () => { mounted.current = false; };
  }, [reviewState, storageKey, ticketId]);

  useEffect(() => {
    let active = true;
    void runWithOwnerAccess(client, userId, (ownerClient) =>
      getSupportTicketOwnerReview(ownerClient, ticketId)).then((next) => {
      if (!active) return;
      setReview((current) => next && current && current.version > next.version ? current : next);
      setLoadError(false);
    }).catch((cause: unknown) => {
      if (!active) return;
      setReview(null);
      setLoadError(!(cause instanceof OwnerSessionMismatchError)
        && !(cause instanceof SupportTicketError && cause.operation === "unavailable"));
    });
    return () => { active = false; };
  }, [client, reload, ticketId, ticketVersion, userId]);

  const state = review?.owner_review_state;
  const status = state === "requested" ? "Review requested" : state === "reviewed" ? "Review complete" : null;
  const canStart = review !== null && review.version >= ticketVersion
    && (staff ? state === "requested" : state !== "requested");

  async function updateReview() {
    if (disabled || requestInFlight.current || (!pending && (!review || !canStart))) return;
    const attempt = pending ?? {
      ticketId, nextState: reviewState, requestId: crypto.randomUUID(), expectedVersion: review?.version ?? ticketVersion,
    };
    requestInFlight.current = true;
    setBusy(true);
    setNotice(null);
    setPending(attempt);
    savePendingReview(storageKey, attempt);
    try {
      const result = await runWithOwnerAccess(client, userId, (ownerClient) =>
        transitionSupportTicketOwnerReview(ownerClient, attempt));
      if (!mounted.current) return;
      setPending(null);
      savePendingReview(storageKey, null);
      setReview((current) => current && current.version > result.version ? current
        : { ticket_id: ticketId, owner_review_state: result.owner_review_state,
          version: result.version, updated_at: result.updated_at });
      onUpdated(result);
      setReload((value) => value + 1);
    } catch (cause) {
      if (!mounted.current) return;
      if (cause instanceof OwnerSessionMismatchError) {
        setReview(null);
        setPending(null);
        return;
      }
      if (cause instanceof SupportTicketError && cause.operation !== "retryable") {
        setPending(null);
        savePendingReview(storageKey, null);
        setReview(null);
        if (cause.operation === "unavailable") return;
        setNotice("The case changed. Check its current review status and try again.");
        setReload((value) => value + 1);
        onReload();
      } else {
        setNotice(staff ? "Cosign couldn’t confirm completion. Check the same review again."
          : "Cosign couldn’t confirm your request. Check the same request again.");
      }
    } finally {
      requestInFlight.current = false;
      if (mounted.current) setBusy(false);
    }
  }

  if (!status && !canStart && !pending && !loadError && !notice) return null;
  const action = pending ? staff ? "Check review completion" : "Check review request"
    : staff ? "Mark review complete"
      : state === "reviewed" ? "Request another review" : "Request senior review";
  return <section className={`support-review ${styles.review}`} aria-label="Senior review">
    {status && <p className={styles.status} role="status">{status}</p>}
    {notice && <p className="support-notice support-notice--error" role="alert">{notice}</p>}
    {loadError && <button type="button" className="support-secondary" disabled={disabled || busy}
      onClick={() => setReload((value) => value + 1)}>Retry review status</button>}
    {(pending || canStart) && <button type="button" className="support-secondary" disabled={disabled || busy}
      onClick={() => void updateReview()}>{busy ? "Checking…" : action}</button>}
  </section>;
}
