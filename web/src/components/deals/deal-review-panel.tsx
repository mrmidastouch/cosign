"use client";

import { useCallback, useEffect, useId, useMemo, useRef, useState } from "react";
import { startVisibleOnlineRefreshPoll } from "@/lib/visible-online-refresh-poll";
import { createBrowserSupabaseClient } from "@/lib/supabase/browser";
import { validDealId } from "@/lib/supabase/deal-messages";
import {
  getDealReviewState, submitDealReview, validDealRating, type DealReviewAttempt, type DealReviewState,
} from "@/lib/supabase/deal-reviews";
import { OwnerSessionMismatchError, runWithOwnerAccess } from "@/lib/supabase/owner-access";
import styles from "./deal-review-panel.module.css";

const ratings = [1, 2, 3, 4, 5];
const dateFormat = new Intl.DateTimeFormat(undefined, { dateStyle: "medium", timeStyle: "short" });

function readAttempt(storageKey: string): DealReviewAttempt | null {
  try {
    const value = JSON.parse(window.sessionStorage.getItem(storageKey) ?? "null");
    return value && validDealRating(value.rating)
      && typeof value.requestId === "string" && validDealId(value.requestId) ? value : null;
  } catch { return null; }
}

function errorCode(cause: unknown) {
  return cause && typeof cause === "object" && "code" in cause ? cause.code : null;
}

function lostAccess(cause: unknown) {
  return cause instanceof OwnerSessionMismatchError || errorCode(cause) === "42501" || errorCode(cause) === "28000";
}

export function DealReviewPanel({ dealId, userId, role }: {
  dealId: string; userId: string; role: "creator" | "brand";
}) {
  const headingId = useId();
  const client = useMemo(() => createBrowserSupabaseClient(), []);
  const storageKey = `cosign:deal-rating:${role}:${userId}:${dealId}`;
  const [snapshot, setSnapshot] = useState<DealReviewState | null>(null);
  const [attempt, setAttempt] = useState<DealReviewAttempt | null>(null);
  const [selected, setSelected] = useState<number | null>(null);
  const [error, setError] = useState("");
  const [busy, setBusy] = useState(false);
  const [loading, setLoading] = useState(true);
  const [unavailable, setUnavailable] = useState(false);
  const generation = useRef(0);
  const submitting = useRef(false);
  const reading = useRef(false);
  const mounted = useRef(false);

  const read = useCallback(() =>
    runWithOwnerAccess(client, userId, (owner) => getDealReviewState(owner, dealId)),
  [client, dealId, userId]);

  const remember = useCallback((value: DealReviewAttempt | null) => {
    setAttempt(value);
    try {
      if (value) window.sessionStorage.setItem(storageKey, JSON.stringify(value));
      else window.sessionStorage.removeItem(storageKey);
    } catch { /* Retry can still use the attempt in the open page. */ }
  }, [storageKey]);

  const show = useCallback((state: DealReviewState | null) => {
    setSnapshot(state);
    setUnavailable(!state);
    if (state && !state.review_available) remember(null);
  }, [remember]);

  const refresh = useCallback(async () => {
    if (!mounted.current || submitting.current || reading.current) return;
    const current = ++generation.current;
    reading.current = true;
    try {
      const state = await read();
      if (generation.current !== current) return;
      show(state);
      setError("");
    } catch (cause) {
      if (generation.current !== current) return;
      if (lostAccess(cause)) {
        show(null);
        setAttempt(null);
        setSelected(null);
        setError("");
      } else setError("Couldn’t check the review. Try again.");
    } finally {
      if (generation.current === current) {
        reading.current = false;
        setLoading(false);
      }
    }
  }, [read, show]);

  useEffect(() => {
    mounted.current = true;
    setAttempt(readAttempt(storageKey));
    void refresh();
    const stop = startVisibleOnlineRefreshPoll(() => void refresh());
    return () => {
      mounted.current = false;
      generation.current++;
      reading.current = false;
      stop();
    };
  }, [refresh, storageKey]);

  async function submit() {
    if (submitting.current || !snapshot?.review_available) return;
    const next = attempt ?? (selected !== null ? { rating: selected, requestId: crypto.randomUUID() } : null);
    if (!next) return;
    submitting.current = true;
    const current = ++generation.current;
    reading.current = false;
    setBusy(true);
    setError("");
    remember(next);
    try {
      if (attempt) {
        const latest = await read();
        if (generation.current !== current) return;
        show(latest);
        if (!latest?.review_available) return;
      }
      await runWithOwnerAccess(client, userId, (owner) => submitDealReview(owner, dealId, next));
      const latest = await read();
      if (generation.current !== current) return;
      if (!latest?.review_submitted) throw new Error("The server did not confirm the rating.");
      show(latest);
    } catch (cause) {
      if (generation.current !== current) return;
      if (lostAccess(cause)) {
        show(null);
        setAttempt(null);
        setSelected(null);
        return;
      }
      if (["22023", "23505", "55000"].includes(String(errorCode(cause)))) {
        try {
          const latest = await read();
          if (generation.current !== current) return;
          show(latest);
          if (latest?.review_available) {
            remember(null);
            setError("Couldn’t submit this rating. Choose a rating and try again.");
          }
          return;
        } catch (readError) {
          if (generation.current !== current) return;
          if (lostAccess(readError)) {
            show(null);
            setAttempt(null);
            setSelected(null);
            return;
          }
        }
      }
      setError("Submission couldn’t be confirmed. Retry to check whether it saved.");
    } finally {
      submitting.current = false;
      if (generation.current === current) setBusy(false);
    }
  }

  if (unavailable || (loading && !snapshot)) return null;
  const closesAt = snapshot?.review_window_closes_at;
  return <section id="deal-review" className={styles.panel} aria-labelledby={headingId} aria-busy={busy}>
    <h2 id={headingId}>Campaign review</h2>
    {error && <p role="alert">{error}</p>}
    {!snapshot && <button type="button" onClick={() => void refresh()}>Check review</button>}
    {snapshot && !closesAt && <p>Reviews open when payment is complete and a review period is set.</p>}
    {snapshot && closesAt && !snapshot.review_published && <p>
      {snapshot.review_available || snapshot.review_submitted
        ? <>Reviews close <time dateTime={closesAt}>{dateFormat.format(new Date(closesAt))}</time>.</>
        : "The review window closed."}
    </p>}
    {snapshot?.review_available && <>
      <form onSubmit={(event) => { event.preventDefault(); void submit(); }}>
        {attempt ? <>
          <p>Pending rating <strong>{attempt.rating} / 5</strong></p>
          <button type="submit" disabled={busy}>{busy ? "Checking rating…" : "Retry rating"}</button>
        </> : <>
          <fieldset disabled={busy}>
            <legend>Give an optional rating</legend>
            <div className={styles.ratingChoices}>
              {ratings.map((rating) => <label key={rating}>
                <input type="radio" name={headingId} value={rating}
                  checked={rating === selected} onChange={() => setSelected(rating)}
                  aria-label={`${rating} out of 5`} />
                <span>{rating}</span>
              </label>)}
            </div>
          </fieldset>
          <p>Ratings are final. They’re revealed after both sides submit or the window closes.</p>
          <button type="submit" disabled={busy || !selected}>Submit rating</button>
        </>}
      </form>
    </>}
    {snapshot?.review_submitted && <p role="status">
      {role === "brand" ? "Your team’s rating" : "Your rating"} <strong>{snapshot.my_rating} / 5</strong>
      {!snapshot.review_published && <span className={styles.privateNote}>Saved privately.</span>}
    </p>}
    {snapshot?.review_published && snapshot.counterpart_rating !== null && <p role="status">
      {role === "brand" ? "Creator rating" : "Brand rating"} <strong>{snapshot.counterpart_rating} / 5</strong>
    </p>}
  </section>;
}
