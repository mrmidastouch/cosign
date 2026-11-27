"use client";

import { useCallback, useEffect, useMemo, useRef, useState } from "react";
import {
  approveDealDeliverable, beginDealDeliverableReview, listDealDeliverables,
  hasDealDeliverableReview, hasDealDeliverableSubmission, normalizeHttpsLink, requestDealDeliverableRevision,
  hasDealDeliverableSubmissionReceipt, submitDealDeliverableLink,
  type DealDeliverable, type DealDeliverableSubmissionAttempt as PendingSubmit,
} from "@/lib/supabase/deal-deliverables";
import type { CreatorDealStage } from "@/lib/supabase/creator-deals";
import { createBrowserSupabaseClient } from "@/lib/supabase/browser";
import { isDealReadAccessDenied } from "@/lib/supabase/deal-access";
import { runWithOwnerAccess } from "@/lib/supabase/owner-access";
import { subscribeToMyNotificationChanges } from "@/lib/supabase/in-app-notifications";
import { startVisibleOnlineRefreshPoll } from "@/lib/visible-online-refresh-poll";
import { useProductAnalytics } from "@/components/analytics/product-analytics-provider";

type Role = "creator" | "brand";
type ReviewAction = "begin" | "revision" | "approve";
type PendingReview = {
  dealId: string; deliverableId: string; expectedVersion: number;
  requestId: string; action: ReviewAction; feedback?: string;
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

function nextCreatorAction(items: DealDeliverable[], pending: PendingSubmit | null) {
  if (pending) {
    const item = items.find((candidate) => candidate.deliverable_id === pending.deliverableId);
    if (item) return { item, label: `Confirm “${item.title}” submission` };
  }
  const revision = items.find((item) => item.workflow_open && item.state === "revision_requested");
  if (revision) return { item: revision, label: `Update “${revision.title}”` };
  const unsubmitted = items.find((item) => item.workflow_open && item.state === "not_started");
  if (unsubmitted) return { item: unsubmitted, label: `Submit “${unsubmitted.title}”` };
  return null;
}

function hasNewerDeliverableVersion(items: DealDeliverable[], attempt: PendingSubmit): boolean {
  return items.some((item) => item.deliverable_id.toLowerCase() === attempt.deliverableId.toLowerCase()
    && item.current_version > attempt.expectedVersion + 1);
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

function parsePendingReview(raw: string, dealId: string): PendingReview | null {
  try {
    const value: unknown = JSON.parse(raw);
    if (value === null || typeof value !== "object" || Array.isArray(value)) return null;
    const attempt = value as PendingReview;
    if (attempt.dealId.toLowerCase() !== dealId.toLowerCase()
        || !uuid.test(attempt.deliverableId) || !uuid.test(attempt.requestId)
        || !Number.isInteger(attempt.expectedVersion) || attempt.expectedVersion < 1
        || !["begin", "revision", "approve"].includes(attempt.action)) return null;
    if (attempt.action === "revision") {
      if (typeof attempt.feedback !== "string" || !attempt.feedback.trim()
          || attempt.feedback.length > 2000 || attempt.feedback !== attempt.feedback.trim()) return null;
    } else if (attempt.feedback !== undefined) return null;
    return { ...attempt, dealId: attempt.dealId.toLowerCase(),
      deliverableId: attempt.deliverableId.toLowerCase(), requestId: attempt.requestId.toLowerCase() };
  } catch { return null; }
}

function persistAttempt(key: string, attempt: PendingSubmit | PendingReview | null, completedRequestId?: string) {
  try {
    if (attempt) {
      window.sessionStorage.setItem(key, JSON.stringify(attempt));
    } else if (completedRequestId) {
      const saved = JSON.parse(window.sessionStorage.getItem(key) ?? "null");
      if (typeof saved?.requestId === "string"
          && saved.requestId.toLowerCase() === completedRequestId.toLowerCase()) {
        window.sessionStorage.removeItem(key);
      }
    }
  } catch { /* A mounted panel can still retry in memory. */ }
}

export function DealDeliverablesPanel({ dealId, userId, role, stage, appearance = "system", onCompletionReadyChange }: {
  dealId: string; userId: string; role: Role; stage?: CreatorDealStage;
  appearance?: "light" | "dark" | "system";
  onCompletionReadyChange?: (status: { dealId: string; stage?: CreatorDealStage; ready: boolean }) => void;
}) {
  const client = useMemo(() => createBrowserSupabaseClient(), []);
  const productAnalytics = useProductAnalytics();
  const storageKey = "cosign:deliverable-submit:" + role + ":" + userId + ":" + dealId;
  const reviewStorageKey = "cosign:deliverable-review:" + role + ":" + userId + ":" + dealId;
  const scopeRef = useRef(storageKey);
  scopeRef.current = storageKey;
  const requestGeneration = useRef(0);
  const activeSubmit = useRef(false);
  const activeReview = useRef(false);
  const pendingSubmissionId = useRef<string | null>(null);
  const [scope, setScope] = useState(storageKey);
  const [items, setItems] = useState<DealDeliverable[]>([]);
  const [drafts, setDrafts] = useState<Record<string, string>>({});
  const [feedback, setFeedback] = useState<Record<string, string>>({});
  const [pending, setPending] = useState<PendingSubmit | null>(null);
  const [pendingReview, setPendingReview] = useState<PendingReview | null>(null);
  const [loadState, setLoadState] = useState<"loading" | "ready" | "error">("loading");
  const [accessDenied, setAccessDenied] = useState(false);
  const [notice, setNotice] = useState("");
  const [backgroundRefreshFailed, setBackgroundRefreshFailed] = useState(false);
  const [busyId, setBusyId] = useState<string | null>(null);
  const [retry, setRetry] = useState(0);
  const scopedLoadState = scope === storageKey ? loadState : "loading";
  const scopedItems = scope === storageKey ? items : [];
  const scopedDrafts = scope === storageKey ? drafts : {};
  const scopedFeedback = scope === storageKey ? feedback : {};
  const scopedPending = scope === storageKey ? pending : null;
  const scopedPendingReview = scope === storageKey ? pendingReview : null;
  const nextAction = role === "creator" && scopedLoadState === "ready"
    ? nextCreatorAction(scopedItems, scopedPending) : null;
  const completionReady = scopedLoadState === "ready" && !accessDenied && !backgroundRefreshFailed
    && scopedItems.every((item) => item.state === "approved");
  useEffect(() => {
    onCompletionReadyChange?.({ dealId, stage, ready: completionReady });
  }, [completionReady, dealId, onCompletionReadyChange, stage]);

  const refresh = useCallback(async () => {
    const requestedScope = storageKey;
    if (scopeRef.current !== requestedScope) return [];
    const generation = ++requestGeneration.current;
    try {
      const result = await runWithOwnerAccess(client, userId, (ownerClient) =>
        listDealDeliverables(ownerClient, dealId));
      if (scopeRef.current === requestedScope && requestGeneration.current === generation) {
        setAccessDenied(false);
        setItems(result);
        setBackgroundRefreshFailed(false);
      }
      return result;
    } catch (cause) {
      if (scopeRef.current === requestedScope && requestGeneration.current === generation
          && isDealReadAccessDenied(cause)) {
        setAccessDenied(true);
        setItems([]);
        setDrafts({});
        setFeedback({});
        setNotice("");
        setBackgroundRefreshFailed(false);
      }
      throw cause;
    }
  }, [client, dealId, storageKey, userId]);
  const storePending = useCallback((attempt: PendingSubmit | null, completedRequestId?: string) => {
    if (scopeRef.current === storageKey && (!completedRequestId || pendingSubmissionId.current === completedRequestId)) {
      pendingSubmissionId.current = attempt?.requestId ?? null;
      setPending(attempt);
    }
    persistAttempt(storageKey, attempt, completedRequestId);
  }, [storageKey]);
  const storePendingReview = useCallback((attempt: PendingReview | null, completedRequestId?: string) => {
    if (scopeRef.current === storageKey) setPendingReview(attempt);
    persistAttempt(reviewStorageKey, attempt, completedRequestId);
  }, [reviewStorageKey, storageKey]);

  const confirmSubmission = useCallback((attempt: PendingSubmit, newerLink = false) => {
    if (scopeRef.current !== storageKey || pendingSubmissionId.current !== attempt.requestId) return;
    storePending(null, attempt.requestId);
    setDrafts((current) => normalizeHttpsLink(current[attempt.deliverableId]) === attempt.url
      ? { ...current, [attempt.deliverableId]: "" } : current);
    setNotice(newerLink
      ? "Your earlier submission was confirmed. The newer link is still current."
      : "Your link submission was confirmed in saved history.");
  }, [storageKey, storePending]);

  const confirmReview = useCallback((attempt: PendingReview) => {
    if (role === "brand" && attempt.action === "approve") {
      productAnalytics?.track("deliverable_approved", attempt.requestId);
    } else if (role === "brand" && attempt.action === "revision") {
      productAnalytics?.track("deliverable_revision_requested", attempt.requestId);
    }
    storePendingReview(null, attempt.requestId);
    setFeedback((current) => ({ ...current, [attempt.deliverableId]: "" }));
    setNotice(attempt.action === "begin" ? `Review started for version ${attempt.expectedVersion}.`
      : attempt.action === "revision" ? "Revision feedback was sent." : "Deliverable approval was saved.");
  }, [productAnalytics, role, storePendingReview]);

  useEffect(() => {
    let active = true;
    if (scope !== storageKey) {
      setItems([]);
      setDrafts({});
      setFeedback({});
      pendingSubmissionId.current = null;
      setPending(null);
      setPendingReview(null);
      setAccessDenied(false);
      setNotice("");
      setBackgroundRefreshFailed(false);
      setBusyId(null);
      setScope(storageKey);
      setLoadState("loading");
      return;
    }
    setLoadState("loading");
    try {
      const saved = window.sessionStorage.getItem(storageKey);
      if (saved) {
        const raw = JSON.parse(saved) as PendingSubmit;
        if (raw.dealId.toLowerCase() !== dealId.toLowerCase() || !uuid.test(raw.deliverableId)
            || !uuid.test(raw.requestId) || !Number.isInteger(raw.expectedVersion)
            || raw.expectedVersion < 0
            || normalizeHttpsLink(raw.url) !== raw.url) throw new Error("Invalid retry.");
        const attempt = { ...raw, deliverableId: raw.deliverableId.toLowerCase(),
          requestId: raw.requestId.toLowerCase() };
        pendingSubmissionId.current = attempt.requestId;
        setPending(attempt);
        setDrafts((current) => ({
          ...(scope === storageKey ? current : {}),
          [attempt.deliverableId]: attempt.url,
        }));
      }
    } catch {
      if (scopeRef.current === storageKey) {
        pendingSubmissionId.current = null;
        setPending(null);
      }
      try { window.sessionStorage.removeItem(storageKey); } catch { /* Storage unavailable. */ }
    }
    try {
      const savedReview = window.sessionStorage.getItem(reviewStorageKey);
      if (savedReview) {
        const attempt = parsePendingReview(savedReview, dealId);
        if (attempt) {
          setPendingReview(attempt);
          if (attempt.feedback) setFeedback((current) => ({
            ...current, [attempt.deliverableId]: attempt.feedback ?? "",
          }));
        } else window.sessionStorage.removeItem(reviewStorageKey);
      }
    } catch {
      if (scopeRef.current === storageKey) setPendingReview(null);
      try { window.sessionStorage.removeItem(reviewStorageKey); } catch { /* Storage unavailable. */ }
    }
    refresh().then(() => {
      if (active && scopeRef.current === storageKey) setLoadState("ready");
    }, () => {
      if (active && scopeRef.current === storageKey) setLoadState("error");
    });
    return () => { active = false; };
  }, [client, dealId, refresh, retry, scope, stage, storageKey, reviewStorageKey]);

  // The other participant's deliverable actions create an owner-scoped in-app
  // notification. Treat that private broadcast as an invalidation only, then
  // reload through list_deal_deliverables so the server remains authoritative.
  // A low-frequency visible/online poll covers delayed or missed broadcasts.
  useEffect(() => {
    if (scope !== storageKey || loadState !== "ready" || accessDenied) return;
    let active = true;
    let timer: number | null = null;
    let inFlight = false;
    let queued = false;

    const refreshCurrentDeal = async () => {
      if (!active || scopeRef.current !== storageKey
          || document.visibilityState !== "visible" || navigator.onLine === false) return;
      if (inFlight) {
        queued = true;
        return;
      }
      inFlight = true;
      try {
        await refresh();
        if (active && scopeRef.current === storageKey) {
          setBackgroundRefreshFailed(false);
        }
      } catch (cause) {
        if (active && scopeRef.current === storageKey) setBackgroundRefreshFailed(!isDealReadAccessDenied(cause));
      } finally {
        inFlight = false;
        if (queued) {
          queued = false;
          scheduleRefresh();
        }
      }
    };

    const scheduleRefresh = () => {
      if (!active || scopeRef.current !== storageKey
          || document.visibilityState !== "visible" || navigator.onLine === false
          || timer !== null) return;
      timer = window.setTimeout(() => {
        timer = null;
        void refreshCurrentDeal();
      }, 160);
    };

    const unsubscribe = subscribeToMyNotificationChanges(
      client, userId, scheduleRefresh, scheduleRefresh, scheduleRefresh,
    );
    const stopFallbackPoll = startVisibleOnlineRefreshPoll(scheduleRefresh);
    const onVisibilityChange = () => {
      if (document.visibilityState === "visible") scheduleRefresh();
    };
    window.addEventListener("focus", scheduleRefresh);
    window.addEventListener("pageshow", scheduleRefresh);
    window.addEventListener("online", scheduleRefresh);
    document.addEventListener("visibilitychange", onVisibilityChange);
    return () => {
      active = false;
      if (timer !== null) window.clearTimeout(timer);
      stopFallbackPoll();
      unsubscribe();
      window.removeEventListener("focus", scheduleRefresh);
      window.removeEventListener("pageshow", scheduleRefresh);
      window.removeEventListener("online", scheduleRefresh);
      document.removeEventListener("visibilitychange", onVisibilityChange);
    };
  }, [accessDenied, client, loadState, refresh, scope, storageKey, userId]);

  useEffect(() => {
    if (scope !== storageKey || loadState !== "ready" || accessDenied || busyId !== null) return;
    if (role === "creator" && pending) {
      const newerLink = hasNewerDeliverableVersion(items, pending);
      if (hasDealDeliverableSubmission(items, pending)) confirmSubmission(pending, newerLink);
      else if (!items.some((item) => item.deliverable_id.toLowerCase() === pending.deliverableId.toLowerCase())) {
        storePending(null, pending.requestId);
        setNotice("The saved submission no longer belongs to this deal.");
      } else if (newerLink) {
        let active = true;
        void runWithOwnerAccess(client, userId, (ownerClient) =>
          hasDealDeliverableSubmissionReceipt(ownerClient, pending)).then((confirmed) => {
          if (active && confirmed && !activeSubmit.current) confirmSubmission(pending, true);
        }, () => { /* The original submission stays available for a retry. */ });
        return () => { active = false; };
      }
    }
    if (role === "brand" && pendingReview) {
      if (hasDealDeliverableReview(items, pendingReview)) confirmReview(pendingReview);
      else if (!items.some((item) => item.deliverable_id.toLowerCase() === pendingReview.deliverableId)) {
        storePendingReview(null, pendingReview.requestId);
        setNotice("The saved review action no longer belongs to this deal.");
      }
    }
  }, [accessDenied, busyId, client, confirmReview, confirmSubmission, items, loadState,
    pending, pendingReview, role, scope, storageKey, storePending, storePendingReview, userId]);

  useEffect(() => {
    if (scope !== storageKey || !items.length || !window.location.hash.startsWith("#deliverable-")) return;
    const frame = window.requestAnimationFrame(() => {
      const target = document.getElementById(window.location.hash.slice(1));
      if (!target) return;
      const reduceMotion = window.matchMedia("(prefers-reduced-motion: reduce)").matches;
      target.scrollIntoView({ block: "start", behavior: reduceMotion ? "auto" : "smooth" });
      target.querySelector<HTMLElement>("h3")?.focus({ preventScroll: true });
    });
    return () => window.cancelAnimationFrame(frame);
  }, [items, scope, storageKey]);

  async function submit(item: DealDeliverable, retrySaved: boolean) {
    if (busyId || accessDenied || activeSubmit.current) return;
    const currentPending = scope === storageKey ? pending : null;
    if (retrySaved ? currentPending?.deliverableId !== item.deliverable_id : currentPending !== null) return;
    const currentDrafts = scope === storageKey ? drafts : {};
    const url = normalizeHttpsLink(retrySaved && currentPending?.deliverableId === item.deliverable_id
      ? currentPending.url : currentDrafts[item.deliverable_id] ?? "");
    if (!url) {
      if (scopeRef.current === storageKey) setNotice("Enter a valid HTTPS link for " + item.title + ".");
      return;
    }
    const attempt = retrySaved && currentPending?.deliverableId === item.deliverable_id
      ? currentPending : {
        dealId, deliverableId: item.deliverable_id, expectedVersion: item.current_version,
        requestId: crypto.randomUUID(), url,
      };
    activeSubmit.current = true;
    setBusyId(item.deliverable_id);
    setNotice("");
    if (!retrySaved) storePending(attempt);
    try {
      try {
        await runWithOwnerAccess(client, userId, (ownerClient) => submitDealDeliverableLink(ownerClient, attempt));
      } catch (cause) {
        if (scopeRef.current !== storageKey) return;
        if (rejected(cause)) {
          storePending(null, attempt.requestId);
          setNotice(actionError(cause));
        } else {
          try {
            const latest = await refresh();
            if (scopeRef.current !== storageKey) return;
            if (hasDealDeliverableSubmission(latest, attempt)) {
              confirmSubmission(attempt, hasNewerDeliverableVersion(latest, attempt));
            } else {
              setNotice("The result is uncertain. Retry the same link to confirm it.");
            }
            setLoadState("ready");
          } catch {
            if (scopeRef.current === storageKey) {
              setNotice("The result is uncertain. Retry the same link to confirm it.");
            }
          }
        }
        return;
      }

      if (scopeRef.current !== storageKey) return;
      if (role === "creator") productAnalytics?.track("deliverable_submitted");
      try {
        const latest = await refresh();
        if (scopeRef.current !== storageKey) return;
        const newerLink = hasNewerDeliverableVersion(latest, attempt);
        if (hasDealDeliverableSubmission(latest, attempt) || newerLink) {
          // An exact acknowledgement plus the current authorized version also works on older servers.
          confirmSubmission(attempt, newerLink);
        } else {
          setNotice("The server accepted your link, but saved history hasn’t caught up yet. Retry the same link to confirm it.");
        }
        setLoadState("ready");
      } catch {
        if (scopeRef.current === storageKey) {
          setLoadState("ready");
          setNotice("The server accepted your link, but saved history could not refresh. Retry the same link to confirm it.");
        }
      }
    } finally {
      activeSubmit.current = false;
      if (scopeRef.current === storageKey) setBusyId(null);
    }
  }

  async function reviewAction(
    item: DealDeliverable, action: ReviewAction, retrySaved = false,
  ) {
    if (busyId || accessDenied || activeReview.current) return;
    const saved = scope === storageKey ? pendingReview : null;
    if (retrySaved ? saved?.deliverableId !== item.deliverable_id || saved.action !== action : saved !== null) {
      setNotice("Finish confirming the saved review action first.");
      return;
    }
    const attempt: PendingReview = saved ?? {
      dealId: dealId.toLowerCase(),
      deliverableId: item.deliverable_id.toLowerCase(),
      expectedVersion: action === "begin"
        ? item.current_version : item.reviewed_version ?? item.current_version,
      requestId: crypto.randomUUID(),
      action,
      ...(action === "revision" ? {
        feedback: (scope === storageKey ? feedback : {})[item.deliverable_id]?.trim() ?? "",
      } : {}),
    };
    if (action === "revision" && !attempt.feedback) {
      setNotice("Add feedback before requesting a revision.");
      return;
    }
    activeReview.current = true;
    setBusyId(item.deliverable_id);
    setNotice("");
    if (!saved) storePendingReview(attempt);
    try {
      await runWithOwnerAccess(client, userId, (ownerClient) => {
        if (attempt.action === "begin") return beginDealDeliverableReview(ownerClient, attempt);
        if (attempt.action === "revision") return requestDealDeliverableRevision(ownerClient, {
          ...attempt, feedback: attempt.feedback ?? "",
        });
        return approveDealDeliverable(ownerClient, attempt);
      });
      if (scopeRef.current !== storageKey) return;
      confirmReview(attempt);
      try {
        await refresh();
        if (scopeRef.current === storageKey) setLoadState("ready");
      } catch {
        if (scopeRef.current === storageKey) {
          setLoadState("error");
          setNotice(action === "begin" ? "Review started. Refresh to load the saved status."
            : action === "revision" ? "Revision feedback was sent. Refresh to load the saved status."
              : "Deliverable approval was saved. Refresh to load the saved status.");
        }
      }
    } catch (cause) {
      if (scopeRef.current !== storageKey) return;
      if (rejected(cause)) {
        storePendingReview(null, attempt.requestId);
        setNotice(actionError(cause));
      } else {
        setNotice("We couldn’t confirm this review action. Retry the same action to confirm it.");
      }
      try {
        const latest = await refresh();
        if (scopeRef.current === storageKey) setLoadState("ready");
        if (scopeRef.current === storageKey && !rejected(cause)
            && hasDealDeliverableReview(latest, attempt)) {
          confirmReview(attempt);
        }
      } catch {
        if (scopeRef.current === storageKey) setLoadState("error");
      }
    } finally {
      activeReview.current = false;
      if (scopeRef.current === storageKey) setBusyId(null);
    }
  }

  if (scope === storageKey && accessDenied) {
    return <section className={`deal-deliverables deal-deliverables--${appearance}`} aria-label="Deliverables">
      <h2>Deliverables</h2>
      <p role="status">Deliverable access is unavailable.</p>
      <button type="button" className="is-quiet" disabled={loadState === "loading"}
        onClick={() => setRetry((current) => current + 1)}>Check access</button>
    </section>;
  }

  return <section className={`deal-deliverables deal-deliverables--${appearance}`}
    aria-labelledby={"deliverables-heading-" + role}>
    <div className="deal-deliverables__heading">
      <div>
        <h2 id={"deliverables-heading-" + role}>Deliverables</h2>
        {nextAction && <a className="deal-deliverable__link"
          href={`#deliverable-${nextAction.item.deliverable_id}`}
          aria-label={`Go to next action: ${nextAction.label}`}>
          Next: {nextAction.label} <span aria-hidden="true">↓</span>
        </a>}
      </div>
      <button type="button" className="is-quiet" disabled={scopedLoadState === "loading" || busyId !== null}
        onClick={() => {
          setLoadState("loading");
          void refresh().then(() => {
            if (scopeRef.current === storageKey) setLoadState("ready");
          }, () => {
            if (scopeRef.current === storageKey) setLoadState("error");
          });
        }}>Refresh</button>
    </div>
    {scopedLoadState === "loading" && <p className="deal-deliverables__state" role="status">Loading deliverables…</p>}
    {scopedLoadState === "error" && <div className="deal-deliverables__state" role="alert">
      <p>Deliverables could not load. No action is confirmed until the saved state refreshes.</p>
      <button type="button" onClick={() => {
        setLoadState("loading");
        void refresh().then(() => {
          if (scopeRef.current === storageKey) setLoadState("ready");
        }, () => {
          if (scopeRef.current === storageKey) setLoadState("error");
        });
      }}>Try again</button>
    </div>}
    {scope === storageKey && backgroundRefreshFailed && <p className="deal-deliverables__notice" role="alert">
      Updates couldn’t be checked. Showing the last confirmed status. <button type="button"
        disabled={busyId !== null} onClick={() => {
          setBackgroundRefreshFailed(false);
          void refresh().then(() => {
            if (scopeRef.current === storageKey) setLoadState("ready");
          }, () => {
            if (scopeRef.current === storageKey) setBackgroundRefreshFailed(true);
          });
        }}>Try again</button>
    </p>}
    {notice && scope === storageKey && <p className="deal-deliverables__notice" role="status">{notice}</p>}
    {scopedLoadState === "ready" && scopedItems.length === 0 && <p className="deal-deliverables__state">
      This deal’s pinned campaign version has no structured deliverable checklist.
    </p>}
    {scopedLoadState === "ready" && scope === storageKey && <ol className="deal-deliverables__list">
      {scopedItems.map((item) => {
        const url = item.current_url ? normalizeHttpsLink(item.current_url) : null;
        const busy = busyId === item.deliverable_id;
        const isPending = scopedPending?.deliverableId === item.deliverable_id;
        const blockedByPending = scopedPending !== null && !isPending;
        const reviewAttempt = scopedPendingReview?.deliverableId === item.deliverable_id
          ? scopedPendingReview : null;
        const blockedByReviewPending = scopedPendingReview !== null;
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
          {role === "creator" && item.state === "in_review" && <p className="deal-deliverable__hint">
            Version {item.reviewed_version} is with the Brand for review.
          </p>}
          {role === "creator" && item.state === "revision_requested" && latestFeedback
            && <div className="deal-deliverable__feedback">
              <strong>Brand feedback</strong><p>{latestFeedback}</p>
            </div>}
          {role === "brand" && item.workflow_open && canReview.has(item.state)
            && !blockedByReviewPending && <button type="button" disabled={busyId !== null || blockedByPending}
              onClick={() => void reviewAction(item, "begin")}>
              {busy ? "Opening review…" : "Review latest link"}
            </button>}
          {role === "brand" && reviewAttempt && <div className="deal-deliverable__retry" role="alert">
            <p>This review action may have saved. Retry it to confirm the saved result.</p>
            <button type="button" disabled={busyId !== null}
              onClick={() => void reviewAction(item, reviewAttempt.action, true)}>
              {busy ? "Checking…" : "Retry same action"}
            </button>
          </div>}
          {role === "brand" && item.workflow_open && item.state === "in_review" && !blockedByReviewPending && <>
            <label className="deal-deliverable__label" htmlFor={"feedback-" + item.deliverable_id}>
              Revision feedback
            </label>
            <textarea id={"feedback-" + item.deliverable_id} rows={3} maxLength={2000}
              placeholder="Describe the requested changes"
              value={scopedFeedback[item.deliverable_id] ?? ""} disabled={busyId !== null || blockedByPending}
              onChange={(event) => setFeedback((current) => ({
                ...current, [item.deliverable_id]: event.target.value,
              }))} />
            <div className="deal-deliverable__actions">
              <button type="button" disabled={busyId !== null
                  || blockedByPending || !(scopedFeedback[item.deliverable_id] ?? "").trim()}
                onClick={() => void reviewAction(item, "revision")}>
                {busy ? "Sending…" : "Request revision"}
              </button>
              <button type="button" className="is-secondary" disabled={busyId !== null || blockedByPending}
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
          {role === "creator" && (isPending || (canSubmit.has(item.state) && item.workflow_open)) && <form
            className="deal-deliverable__form" onSubmit={(event) => {
              event.preventDefault(); void submit(item, isPending);
            }}>
            <label htmlFor={"link-" + item.deliverable_id}>
              {isPending ? "Saved submission link" : item.current_version > 0 ? "Replace link" : "Submission link"}
            </label>
            <input id={"link-" + item.deliverable_id} type="url" inputMode="url"
              autoComplete="url" maxLength={2048} placeholder="https://…"
              value={scopedDrafts[item.deliverable_id] ?? ""}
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
                  storePending(null, scopedPending?.requestId);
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
    {role === "brand" && scopedLoadState === "ready" && scope === storageKey
        && scopedItems.some((item) => !item.workflow_open && item.state !== "approved")
      && <p className="deal-deliverable__hint">
        Submission and review open when the signed deal is in progress.
      </p>}
  </section>;
}
