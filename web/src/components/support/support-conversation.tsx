"use client";

import { useEffect, useMemo, useRef, useState } from "react";
import {
  listSupportTicketMessages,
  getMySupportTicket,
  replyToSupportTicket,
  transitionSupportTicket,
  SupportTicketError,
  type SupportMessage,
  type SupportMessageCursor,
  type SupportPage,
  type SupportStatus,
  type SupportTicket,
} from "@/lib/supabase/support-tickets";
import { createBrowserSupabaseClient } from "@/lib/supabase/browser";
import { subscribeToMyNotificationChanges } from "@/lib/supabase/in-app-notifications";
import { mergeSupportMessageHistory } from "@/lib/support-message-history";
import {
  clearSupportWriteAttempt, readSupportConversationAttempt, saveSupportWriteAttempt,
  type SupportConversationAttempt,
} from "@/lib/support-ticket-write-attempt";
import { runWithOwnerAccess } from "@/lib/supabase/owner-access";
import type { Database } from "@/lib/supabase/database.types";
import type { SupabaseClient } from "@supabase/supabase-js";
import { SupportOwnerReview } from "./support-owner-review";
import { SupportCaseScreenshot } from "./support-case-screenshot";

function when(value: string): string {
  const date = Date.parse(value);
  return Number.isFinite(date)
    ? new Intl.DateTimeFormat(undefined, { dateStyle: "medium", timeStyle: "short" }).format(date)
    : "Time unavailable";
}

export function SupportConversation({ ticket, staff, userId, onUpdated, onReload }: {
  ticket: SupportTicket;
  staff: boolean;
  userId: string;
  onUpdated: (result: { status: SupportStatus; version: number; updated_at: string }) => void;
  onReload: () => void;
}) {
  const client = useMemo(() => createBrowserSupabaseClient(), []);
  const withOwner = <T,>(request: (ownerClient: SupabaseClient<Database>) => Promise<T>) =>
    runWithOwnerAccess(client, userId, request);
  const [messages, setMessages] = useState<SupportMessage[]>([]);
  const [cursor, setCursor] = useState<SupportMessageCursor | null>(null);
  const [loading, setLoading] = useState(true);
  const [loadError, setLoadError] = useState<string | null>(null);
  const [failedLoad, setFailedLoad] = useState<{
    cursor: SupportMessageCursor | null; append: boolean;
  } | null>(null);
  const [busy, setBusy] = useState(false);
  const [reply, setReply] = useState("");
  const [notice, setNotice] = useState<{ kind: "status" | "error"; text: string } | null>(null);
  const [pending, setPending] = useState<SupportConversationAttempt | null>(null);
  const [writeReady, setWriteReady] = useState(false);
  const pendingRef = useRef<SupportConversationAttempt | null>(null);
  const writeInFlight = useRef(false);
  const mounted = useRef(false);
  const [sessionChanged, setSessionChanged] = useState(false);
  const routeKey = `${userId?.toLowerCase() ?? "staff"}:${ticket.ticket_id.toLowerCase()}`;
  const attemptKey = `cosign:support-conversation:v1:${staff ? "staff" : "requester"}:${routeKey}`;
  const currentRouteKey = useRef(routeKey);
  const loadGeneration = useRef(0);
  const loadingEarlier = useRef(false);
  const pendingHistoryRefresh = useRef(false);
  const scheduleHistoryRefresh = useRef<(() => void) | null>(null);
  const failedLoadRef = useRef<{ cursor: SupportMessageCursor | null; append: boolean } | null>(null);
  const messagesRef = useRef<SupportMessage[]>([]);
  const cursorRef = useRef<SupportMessageCursor | null>(null);
  const observedVersion = useRef(ticket.version);
  const authMatchesRef = useRef(true);
  currentRouteKey.current = routeKey;

  useEffect(() => {
    mounted.current = true;
    const saved = readSupportConversationAttempt(attemptKey, ticket.ticket_id, staff);
    pendingRef.current = saved;
    setPending(saved);
    setReply(saved?.kind === "reply" ? saved.message : "");
    setWriteReady(true);
    return () => { mounted.current = false; };
  }, [attemptKey, staff, ticket.ticket_id]);

  function updateMessages(next: SupportMessage[]) {
    messagesRef.current = next;
    setMessages(next);
  }

  async function loadMessages(next: SupportMessageCursor | null = null, append = false, retainEarlierError = false) {
    if (loadingEarlier.current) {
      if (!append) pendingHistoryRefresh.current = true;
      return;
    }
    const requestedRouteKey = routeKey;
    const requestedGeneration = ++loadGeneration.current;
    loadingEarlier.current = append;
    setLoading(true);
    const preserveError = retainEarlierError && failedLoadRef.current?.append === true;
    if (!preserveError) {
      setLoadError(null);
      failedLoadRef.current = null;
      setFailedLoad(null);
    }
    try {
      const page: SupportPage<SupportMessage, SupportMessageCursor> =
        await withOwner((ownerClient) =>
          listSupportTicketMessages(ownerClient, ticket.ticket_id, next));
      if (!authMatchesRef.current || currentRouteKey.current !== requestedRouteKey
          || loadGeneration.current !== requestedGeneration) return;
      const existing = messagesRef.current;
      // A refreshed head can extend the loaded history when the two overlap.
      // Otherwise start from the new head and let the cursor fill the gap.
      const overlaps = page.items.some((item) =>
        existing.some((message) => message.message_id === item.message_id));
      updateMessages(append || overlaps ? mergeSupportMessageHistory(existing, page.items) : page.items);
      const nextCursor = !append && overlaps ? cursorRef.current
        : page.hasMore ? page.nextCursor : null;
      cursorRef.current = nextCursor;
      setCursor(nextCursor);
      if (preserveError && !overlaps) {
        // The refreshed head no longer touches the old history. Resume from
        // its new cursor instead of skipping the intervening messages.
        failedLoadRef.current = nextCursor ? { cursor: nextCursor, append: true } : null;
        setFailedLoad(failedLoadRef.current);
        if (!nextCursor) setLoadError(null);
      }
    } catch (cause) {
      if (!authMatchesRef.current || currentRouteKey.current !== requestedRouteKey
          || loadGeneration.current !== requestedGeneration) return;
      const error = cause instanceof SupportTicketError
        ? cause : new SupportTicketError("retryable");
      if (error.operation === "unavailable") {
        updateMessages([]);
        cursorRef.current = null;
        setCursor(null);
      }
      if (!preserveError || error.operation === "unavailable") {
        setLoadError(error.message);
        failedLoadRef.current = { cursor: next, append };
        setFailedLoad(failedLoadRef.current);
      }
    } finally {
      if (currentRouteKey.current === requestedRouteKey
          && loadGeneration.current === requestedGeneration) {
        loadingEarlier.current = false;
        setLoading(false);
        if (append && pendingHistoryRefresh.current) {
          pendingHistoryRefresh.current = false;
          scheduleHistoryRefresh.current?.();
        }
      }
    }
  }

  useEffect(() => {
    void loadMessages();
    return () => {
      loadGeneration.current += 1;
      loadingEarlier.current = false;
      pendingHistoryRefresh.current = false;
      failedLoadRef.current = null;
    };
  }, [routeKey]);

  useEffect(() => {
    if (!staff || observedVersion.current === ticket.version) return;
    observedVersion.current = ticket.version;
    void loadMessages();
  }, [staff, ticket.version]);

  useEffect(() => {
    if (!userId) return;
    let active = true;
    let refreshTimer: number | null = null;

    const refreshCase = async () => {
      const subscribedRouteKey = routeKey;
      if (!active || !authMatchesRef.current || currentRouteKey.current !== subscribedRouteKey
          || document.visibilityState !== "visible") return;
      try {
        await loadMessages(null, false, true);
        // The Staff queue refreshes the loaded pages and owns the case state.
        if (staff || !active || !authMatchesRef.current
            || currentRouteKey.current !== subscribedRouteKey) return;
        const currentTicket = await withOwner((ownerClient) => getMySupportTicket(ownerClient, ticket.ticket_id));
        if (!active || !authMatchesRef.current
            || currentRouteKey.current !== subscribedRouteKey) return;
        if (currentTicket) onUpdated({ status: currentTicket.status,
          version: currentTicket.version, updated_at: currentTicket.updated_at });
      } catch {
        // The next invalidation/focus/poll retries through the same authorized RPCs.
      }
    };

    const scheduleRefresh = () => {
      if (!active || !authMatchesRef.current || currentRouteKey.current !== routeKey
          || document.visibilityState !== "visible" || refreshTimer !== null) return;
      refreshTimer = window.setTimeout(() => {
        refreshTimer = null;
        void refreshCase();
      }, 150);
    };
    scheduleHistoryRefresh.current = scheduleRefresh;
    const onVisibilityChange = () => {
      if (document.visibilityState === "visible") scheduleRefresh();
    };
    const fallbackTimer = window.setInterval(() => {
      if (document.visibilityState === "visible" && document.hasFocus() !== false) {
        scheduleRefresh();
      }
    }, 15000);
    const unsubscribe = staff ? () => {} : subscribeToMyNotificationChanges(
      client, userId, scheduleRefresh, scheduleRefresh,
    );
    const { data: { subscription: authSubscription } } = client.auth.onAuthStateChange(
      (_event, session) => {
        if (session?.user.id.toLowerCase() === userId.toLowerCase()) return;
        authMatchesRef.current = false;
        setSessionChanged(true);
        updateMessages([]);
        setLoading(false);
        setCursor(null);
        cursorRef.current = null;
        setReply("");
        setPending(null);
        pendingRef.current = null;
        setLoadError(null);
        setNotice({ kind: "error", text: "Your account changed. Reload this page to continue." });
      },
    );
    window.addEventListener("focus", scheduleRefresh);
    window.addEventListener("pageshow", scheduleRefresh);
    window.addEventListener("online", scheduleRefresh);
    document.addEventListener("visibilitychange", onVisibilityChange);
    return () => {
      active = false;
      scheduleHistoryRefresh.current = null;
      pendingHistoryRefresh.current = false;
      if (refreshTimer !== null) window.clearTimeout(refreshTimer);
      window.clearInterval(fallbackTimer);
      unsubscribe();
      authSubscription.unsubscribe();
      window.removeEventListener("focus", scheduleRefresh);
      window.removeEventListener("pageshow", scheduleRefresh);
      window.removeEventListener("online", scheduleRefresh);
      document.removeEventListener("visibilitychange", onVisibilityChange);
    };
  }, [client, routeKey, staff, ticket.ticket_id, userId]);

  async function applyWrite(attempt: SupportConversationAttempt) {
    if (!writeReady || writeInFlight.current || !authMatchesRef.current) return;
    const isCurrent = () => mounted.current && authMatchesRef.current && currentRouteKey.current === routeKey;
    writeInFlight.current = true;
    pendingRef.current = attempt;
    setPending(attempt);
    saveSupportWriteAttempt(attemptKey, attempt);
    setBusy(true);
    setNotice(null);
    try {
      const result = await withOwner((ownerClient) => attempt.kind === "reply"
        ? replyToSupportTicket(ownerClient, attempt) : transitionSupportTicket(ownerClient, attempt));
      clearSupportWriteAttempt(attemptKey, attempt.requestId);
      if (!isCurrent()) return;
      pendingRef.current = null;
      setPending(null);
      observedVersion.current = result.version;
      onUpdated(result);
      if (attempt.kind === "reply") {
        setReply("");
        await loadMessages();
        if (isCurrent()) setNotice({ kind: "status", text: "Reply sent." });
      } else {
        setNotice({ kind: "status", text: attempt.nextStatus === "resolved"
          ? "Case resolved." : "Waiting for the requester’s reply." });
      }
    } catch (cause) {
      const error = cause instanceof SupportTicketError
        ? cause : new SupportTicketError("retryable");
      if (error.operation !== "retryable") {
        clearSupportWriteAttempt(attemptKey, attempt.requestId);
      }
      if (!isCurrent()) return;
      if (error.operation !== "retryable") {
        pendingRef.current = null;
        setPending(null);
      }
      if (error.operation === "conflict") {
        onReload();
        if (attempt.kind === "reply") await loadMessages();
        if (!isCurrent()) return;
        setNotice({ kind: "error", text: attempt.kind === "reply"
          ? "This case changed. Review the latest messages before replying."
          : "This case changed. Refresh the queue before updating it." });
      } else {
        setNotice({ kind: "error", text: error.message });
      }
    } finally {
      writeInFlight.current = false;
      if (isCurrent()) setBusy(false);
    }
  }

  function sendReply() {
    const saved = pendingRef.current;
    if (saved && saved.kind !== "reply") return;
    const attempt = saved ?? {
      kind: "reply",
      ticketId: ticket.ticket_id,
      expectedVersion: ticket.version,
      message: reply.trim(),
      requestId: crypto.randomUUID(),
    } satisfies SupportConversationAttempt;
    if (attempt.message.length < 1 || attempt.message.length > 4000) {
      setNotice({ kind: "error", text: "Enter a reply (up to 4,000 characters)." });
      return;
    }
    void applyWrite(attempt);
  }

  function changeStatus(nextStatus: "awaiting_user" | "resolved") {
    const saved = pendingRef.current;
    if (!staff || (saved && (saved.kind !== "transition" || saved.nextStatus !== nextStatus))) return;
    void applyWrite(saved ?? {
      kind: "transition",
      ticketId: ticket.ticket_id,
      expectedVersion: ticket.version,
      nextStatus,
      requestId: crypto.randomUUID(),
    });
  }

  const statusLabel = ticket.status === "awaiting_support"
    ? staff ? "Needs a reply" : "Waiting for Cosign"
    : ticket.status === "awaiting_user" ? staff ? "Waiting for requester" : "Waiting for you"
      : ticket.status === "resolved" ? "Resolved" : "Open";
  const pendingReply = pending?.kind === "reply" ? pending : null;
  const actionStatus = pending?.kind === "transition" ? pending.nextStatus : null;
  const canWrite = writeReady && !busy && !sessionChanged;
  const openCase = ticket.status !== "resolved";
  const showWait = actionStatus === "awaiting_user" || (!pending && openCase && ticket.status !== "awaiting_user");
  const showResolve = actionStatus === "resolved" || (!pending && openCase);

  return <section className="support-conversation" aria-labelledby={"support-case-" + ticket.ticket_id}>
    <header className="support-conversation__header">
      <div>
        <p className="support-conversation__reference">Case {ticket.ticket_id.slice(0, 8)}</p>
        <h2 id={"support-case-" + ticket.ticket_id}>{ticket.subject}</h2>
        <p className="support-conversation__meta">
          {ticket.category.replaceAll("_", " ")} · {when(ticket.created_at)}
        </p>
      </div>
      <span className={"support-status support-status--" + ticket.status}>{statusLabel}</span>
    </header>
    <div className="support-conversation__messages" role="region"
      aria-label={"Conversation for case " + ticket.ticket_id.slice(0, 8)} aria-busy={loading}>
      {loading && messages.length === 0 && <p role="status">Loading replies…</p>}
      {!loading && messages.length === 0 && !loadError && <p>No replies yet.</p>}
      {messages.map((item) => <article className={"support-message support-message--" + item.author_role}
        key={item.message_id}>
        <div className="support-message__meta">
          <strong>{item.author_role === "staff" ? "Cosign Support" : staff ? "Requester" : "You"}</strong>
          <time dateTime={item.created_at}>{when(item.created_at)}</time>
        </div>
        <p>{item.body}</p>
      </article>)}
    </div>
    {sessionChanged && <p className="support-notice support-notice--error" role="alert">
      Your account changed. Reload this page to continue.
    </p>}
    {loadError && <div className="support-notice support-notice--error" role="alert">
      <p>{loadError}</p>
      <button type="button" className="support-secondary" disabled={loading}
        onClick={() => { void loadMessages(failedLoad?.cursor ?? null, failedLoad?.append ?? false); }}>
        {loading ? "Loading…" : failedLoad?.append ? "Retry earlier replies" : "Retry loading replies"}
      </button>
    </div>}
    {cursor && !loadError && <button type="button" className="support-secondary"
      disabled={loading || busy} onClick={() => { void loadMessages(cursor, true); }}>
      {loading ? "Loading earlier replies…" : "Load earlier replies"}
    </button>}
    {!sessionChanged && ticket.category === "technical" && <SupportCaseScreenshot
      ticketId={ticket.ticket_id} userId={userId} canUpload={!staff && ticket.status !== "resolved"}/>}
    {notice && <p className={"support-notice support-notice--" + notice.kind}
      role={notice.kind === "error" ? "alert" : "status"}>{notice.text}</p>}
    {openCase || !staff || pendingReply
      ? <form className="support-reply" onSubmit={(event) => { event.preventDefault(); sendReply(); }}>
        <label htmlFor={"support-reply-" + ticket.ticket_id}>{staff ? "Reply to requester" : "Reply to Cosign"}</label>
        <textarea id={"support-reply-" + ticket.ticket_id} rows={4} maxLength={4000}
          aria-describedby={"support-reply-count-" + ticket.ticket_id}
          value={pendingReply?.message ?? reply} disabled={!canWrite || pending !== null}
          onChange={(event) => setReply(event.currentTarget.value)}
          placeholder="Write a reply."/>
        <div className="support-reply__footer">
          <span id={"support-reply-count-" + ticket.ticket_id}>
            {(pendingReply?.message ?? reply).length}/4,000 characters
          </span>
          <button type="submit" className="support-primary" disabled={!canWrite || actionStatus !== null || (!reply.trim() && !pendingReply)}>
            {busy ? "Sending…" : pendingReply ? "Retry same reply" : "Send reply"}
          </button>
        </div>
      </form>
      : <p className="support-resolved-note">{staff
        ? "Resolved. The requester can reply to reopen the case."
        : "Resolved. Reply here to reopen the case."}</p>}
    {staff && !sessionChanged && (showWait || showResolve) && <div className="support-staff-actions">
      {showWait && <button type="button" className="support-secondary"
        disabled={!canWrite} onClick={() => changeStatus("awaiting_user")}>
        {busy && actionStatus === "awaiting_user" ? "Updating…"
          : actionStatus === "awaiting_user" ? "Retry: wait for requester" : "Mark waiting for requester"}
      </button>}
      {showResolve && <button type="button" className="support-secondary"
        disabled={!canWrite} onClick={() => changeStatus("resolved")}>
        {busy && actionStatus === "resolved" ? "Updating…"
          : actionStatus === "resolved" ? "Retry resolution" : "Resolve case"}
      </button>}
    </div>}
    {!sessionChanged && <SupportOwnerReview key={routeKey} ticketId={ticket.ticket_id} ticketVersion={ticket.version}
      userId={userId} staff={staff} disabled={!canWrite || pending !== null}
      onUpdated={onUpdated} onReload={onReload}/>}
  </section>;
}
