"use client";

import { useCallback, useEffect, useMemo, useRef, useState } from "react";
import {
  assignSupportTicket,
  listSupportTicketAssignments,
  listSupportTickets,
  SUPPORT_CATEGORIES,
  SupportTicketError,
  type SupportPage,
  type SupportStatus,
  type SupportTicket,
  type SupportTicketAssignment,
  type SupportTicketCursor,
} from "@/lib/supabase/support-tickets";
import { createBrowserSupabaseClient } from "@/lib/supabase/browser";
import { OwnerSessionMismatchError, runWithOwnerAccess } from "@/lib/supabase/owner-access";
import { observeStaffSession } from "@/lib/supabase/staff-session";
import { listStaffAccess, type StaffAccessMember } from "@/lib/supabase/staff-access-management";
import { refreshSupportQueue, supportQueueBoundary } from "@/lib/staff-support-queue-refresh";
import {
  clearPendingSupportTicketAssignment,
  readPendingSupportTicketAssignment,
  savePendingSupportTicketAssignment,
  type SupportTicketAssignmentAttempt,
} from "@/lib/support-ticket-assignment-attempt";
import { SupportConversation } from "@/components/support/support-conversation";
import styles from "./staff-workspace.module.css";

const filters: Array<{ value: SupportStatus | "all"; label: string }> = [
  { value: "open", label: "Open" },
  { value: "awaiting_support", label: "Waiting for support" },
  { value: "awaiting_user", label: "Waiting for requester" },
  { value: "resolved", label: "Resolved" },
  { value: "all", label: "All cases" },
];
function statusLabel(status: SupportStatus): string {
  return status === "awaiting_support" ? "Waiting for support"
    : status === "awaiting_user" ? "Waiting for requester"
      : status === "resolved" ? "Resolved" : "Open";
}
function categoryLabel(category: SupportTicket["category"]): string {
  return SUPPORT_CATEGORIES.find((item) => item.value === category)?.label ?? "Other";
}
function when(value: string): string {
  const date = Date.parse(value);
  return Number.isFinite(date)
    ? new Intl.DateTimeFormat(undefined, { dateStyle: "medium", timeStyle: "short" }).format(date)
    : "Time unavailable";
}
function assignmentStorage(): Storage | null {
  try { return window.sessionStorage; } catch { return null; }
}

export function SupportQueue({ initial, initialLoadError = false, appearance = "system", userId }: {
  initial: SupportPage<SupportTicket & {
    requester_handle: string | null; client_version: string;
  }, SupportTicketCursor>;
  initialLoadError?: boolean;
  appearance?: "light" | "dark" | "system";
  userId: string;
}) {
  const client = useMemo(() => createBrowserSupabaseClient(), []);
  const [tickets, setTickets] = useState(initial.items);
  const [filter, setFilter] = useState<SupportStatus | "all">("open");
  const [cursor, setCursor] = useState(initial.hasMore ? initial.nextCursor : null);
  const loadedThrough = useRef(supportQueueBoundary(initial.items));
  const [selectedID, setSelectedID] = useState<string | null>(null);
  const [loading, setLoading] = useState(false);
  const [ownerReady, setOwnerReady] = useState(false);
  const [sessionChanged, setSessionChanged] = useState(false);
  const authMatchesRef = useRef(false);
  const sessionChangedRef = useRef(false);
  const ownerGeneration = useRef(0);
  const requestGeneration = useRef(0);
  const loadBusy = useRef(false);
  const [notice, setNotice] = useState<{ kind: "status" | "error"; text: string } | null>(
    initialLoadError ? { kind: "error", text: "The queue could not load. Retry to check the server again." } : null,
  );
  const [assignmentManagers, setAssignmentManagers] = useState<StaffAccessMember[] | null>(null);
  const [assignment, setAssignment] = useState<SupportTicketAssignment | null>(null);
  const [assignmentLoaded, setAssignmentLoaded] = useState(false);
  const [assignmentLoading, setAssignmentLoading] = useState(false);
  const [assignmentSaving, setAssignmentSaving] = useState(false);
  const [assigneeDraft, setAssigneeDraft] = useState("");
  const [assignmentNotice, setAssignmentNotice] = useState<{ kind: "status" | "error"; text: string } | null>(null);
  const assignmentGeneration = useRef(0);
  const assignmentAttemptRef = useRef<SupportTicketAssignmentAttempt | null>(null);

  const invalidateOwner = useCallback(() => {
    if (!authMatchesRef.current && sessionChangedRef.current) return;
    // Keep an uncertain, user-scoped idempotency key across account changes.
    // If this manager returns, the exact request can be retried without
    // creating a second assignment audit. It is never read for another user.
    authMatchesRef.current = false;
    sessionChangedRef.current = true;
    ownerGeneration.current += 1;
    requestGeneration.current += 1;
    loadBusy.current = false;
    setOwnerReady(false);
    setSessionChanged(true);
    setLoading(false);
    setTickets([]);
    setFilter("open");
    setCursor(null);
    loadedThrough.current = null;
    setSelectedID(null);
    setAssignmentManagers(null);
    setAssignment(null);
    setAssignmentLoaded(false);
    setAssignmentLoading(false);
    setAssignmentSaving(false);
    setAssigneeDraft("");
    setAssignmentNotice(null);
    assignmentAttemptRef.current = null;
    assignmentGeneration.current += 1;
    setNotice(null);
  }, []);

  const load = useCallback(async (nextFilter = filter, nextCursor: SupportTicketCursor | null = null, append = false) => {
    if (!authMatchesRef.current) return;
    const generation = ++requestGeneration.current;
    const requestOwnerGeneration = ownerGeneration.current;
    const isCurrent = () => authMatchesRef.current && requestGeneration.current === generation
      && ownerGeneration.current === requestOwnerGeneration;
    const through = filter === nextFilter ? loadedThrough.current : null;
    loadBusy.current = true;
    setLoading(true);
    setNotice(null);
    try {
      const page = await runWithOwnerAccess(client, userId, (ownerClient) => {
        const read = async (before: SupportTicketCursor | null) => {
          const result = await listSupportTickets(ownerClient, nextFilter, before);
          return { items: result.items, nextCursor: result.hasMore ? result.nextCursor : null };
        };
        return append ? read(nextCursor) : refreshSupportQueue(through, read, isCurrent);
      });
      if (!page || !isCurrent()) return;
      setTickets((current) => append
        ? [...current, ...page.items.filter((item) =>
          !current.some((existing) => existing.ticket_id === item.ticket_id))]
        : page.items);
      setFilter(nextFilter);
      setCursor(page.nextCursor);
      if (page.items.length || !append) loadedThrough.current = supportQueueBoundary(page.items);
    } catch (cause) {
      if (requestGeneration.current !== generation
          || ownerGeneration.current !== requestOwnerGeneration) return;
      if (cause instanceof OwnerSessionMismatchError) {
        invalidateOwner();
        return;
      }
      const error = cause instanceof SupportTicketError
        ? cause : new SupportTicketError("retryable");
      if (!authMatchesRef.current) return;
      if (error.operation === "unavailable") {
        setTickets([]);
        setCursor(null);
        setSelectedID(null);
        loadedThrough.current = null;
      }
      setNotice({ kind: "error", text: error.message });
    } finally {
      if (requestGeneration.current === generation
          && ownerGeneration.current === requestOwnerGeneration) {
        loadBusy.current = false;
        setLoading(false);
      }
    }
  }, [client, filter, invalidateOwner, userId]);

  const latestLoad = useRef(load);
  latestLoad.current = load;

  useEffect(() => {
    if (!ownerReady || !authMatchesRef.current) return;
    let active = true;
    const generationOwner = ownerGeneration.current;
    void runWithOwnerAccess(client, userId, (ownerClient) => listStaffAccess(ownerClient))
      .then((members) => {
        if (!active || !authMatchesRef.current || ownerGeneration.current !== generationOwner) return;
        setAssignmentManagers(members.filter((member) => member.active
          && member.capabilities.includes("support_tickets:review")));
      })
      .catch((cause) => {
        if (!active) return;
        if (cause instanceof OwnerSessionMismatchError) {
          invalidateOwner();
          return;
        }
        // The staff roster RPC is MFA- and manager-capability gated. Ordinary
        // support reviewers keep their assigned-case access without these controls.
        setAssignmentManagers(null);
      });
    return () => {
      active = false;
    };
  }, [client, ownerReady, userId]);

  const selected = tickets.find((ticket) => ticket.ticket_id === selectedID) ?? null;
  const selectedTicketId = selected?.ticket_id ?? null;

  useEffect(() => {
    if (!selectedTicketId || assignmentManagers === null || !authMatchesRef.current) {
      setAssignment(null);
      setAssignmentLoaded(false);
      setAssignmentLoading(false);
      setAssigneeDraft("");
      setAssignmentNotice(null);
      assignmentAttemptRef.current = null;
      return;
    }
    let active = true;
    const generation = ++assignmentGeneration.current;
    const owner = ownerGeneration.current;
    setAssignment(null);
    setAssignmentLoaded(false);
    setAssignmentLoading(true);
    setAssigneeDraft("");
    setAssignmentNotice(null);
    assignmentAttemptRef.current = null;
    void runWithOwnerAccess(client, userId, (ownerClient) =>
      listSupportTicketAssignments(ownerClient, [selectedTicketId]))
      .then((rows) => {
        if (!active || !authMatchesRef.current || ownerGeneration.current !== owner
            || assignmentGeneration.current !== generation) return;
        const next = rows[0] ?? null;
        const savedAttempt = readPendingSupportTicketAssignment(
          assignmentStorage(), userId, selectedTicketId,
        );
        const currentAssignee = next?.assignee_user_id ?? null;
        if (savedAttempt && savedAttempt.assigneeUserId === currentAssignee) {
          clearPendingSupportTicketAssignment(
            assignmentStorage(), userId, selectedTicketId, savedAttempt.requestId,
          );
          assignmentAttemptRef.current = null;
        } else {
          assignmentAttemptRef.current = savedAttempt;
        }
        setAssignment(next);
        setAssigneeDraft(savedAttempt && savedAttempt.assigneeUserId !== currentAssignee
          ? savedAttempt.assigneeUserId ?? "" : next?.assignee_user_id ?? "");
        if (savedAttempt && savedAttempt.assigneeUserId !== currentAssignee) {
          setAssignmentNotice({ kind: "status",
            text: "A previous assignment response was interrupted. Save again to retry the same request safely." });
        }
        setAssignmentLoaded(true);
      })
      .catch((cause) => {
        if (!active || ownerGeneration.current !== owner
            || assignmentGeneration.current !== generation) return;
        if (cause instanceof OwnerSessionMismatchError) {
          invalidateOwner();
          return;
        }
        setAssignmentNotice({ kind: "error", text: "Assignment details couldn’t load. Refresh this case before changing access." });
      })
      .finally(() => {
        if (active && assignmentGeneration.current === generation) setAssignmentLoading(false);
      });
    return () => {
      active = false;
      if (assignmentGeneration.current === generation) assignmentGeneration.current += 1;
    };
  }, [assignmentManagers, client, selectedTicketId, userId]);

  useEffect(() => observeStaffSession(client, userId, (access) => {
    if (access !== "ready") {
      if (authMatchesRef.current || access === "changed") invalidateOwner();
      return;
    }
    const needsReload = sessionChangedRef.current;
    authMatchesRef.current = true;
    sessionChangedRef.current = false;
    setOwnerReady(true);
    setSessionChanged(false);
    if (needsReload) void latestLoad.current("open");
  }), [client, invalidateOwner, userId]);

  useEffect(() => {
    let active = true;
    let refreshTimer: number | null = null;
    const scheduleRefresh = () => {
      if (!active || !authMatchesRef.current || document.visibilityState !== "visible"
          || document.hasFocus() === false || loadBusy.current || refreshTimer !== null) return;
      refreshTimer = window.setTimeout(() => {
        refreshTimer = null;
        if (!active || !authMatchesRef.current || loadBusy.current
            || document.visibilityState !== "visible" || document.hasFocus() === false) return;
        void load(filter);
      }, 150);
    };
    const onVisibilityChange = () => {
      if (document.visibilityState === "visible") scheduleRefresh();
    };
    const fallbackTimer = window.setInterval(scheduleRefresh, 15000);
    window.addEventListener("focus", scheduleRefresh);
    window.addEventListener("pageshow", scheduleRefresh);
    window.addEventListener("online", scheduleRefresh);
    document.addEventListener("visibilitychange", onVisibilityChange);
    return () => {
      active = false;
      requestGeneration.current += 1;
      if (refreshTimer !== null) window.clearTimeout(refreshTimer);
      window.clearInterval(fallbackTimer);
      window.removeEventListener("focus", scheduleRefresh);
      window.removeEventListener("pageshow", scheduleRefresh);
      window.removeEventListener("online", scheduleRefresh);
      document.removeEventListener("visibilitychange", onVisibilityChange);
    };
  }, [filter, load]);

  function applyResult(ticketId: string, result: { status: SupportStatus; version: number; updated_at: string }) {
    setTickets((current) => current.flatMap((ticket) => {
      if (ticket.ticket_id !== ticketId || ticket.version > result.version) return [ticket];
      if (filter !== "all" && filter !== result.status) return [];
      return [{ ...ticket, status: result.status, version: result.version,
        updated_at: result.updated_at }];
    }));
  }

  const selectedOwnerGeneration = ownerGeneration.current;

  async function saveAssignment() {
    if (!selected || assignmentManagers === null || assignmentLoading || assignmentSaving) return;
    const requestedAssignee = assigneeDraft || null;
    const savedAttempt = assignmentAttemptRef.current
      ?? readPendingSupportTicketAssignment(assignmentStorage(), userId, selected.ticket_id);
    const attempt = savedAttempt ?? {
      ticketId: selected.ticket_id,
      assigneeUserId: requestedAssignee,
      requestId: crypto.randomUUID(),
    };
    if (attempt.ticketId !== selected.ticket_id || attempt.assigneeUserId !== requestedAssignee) return;
    if (!savedAttempt) {
      try {
        savePendingSupportTicketAssignment(assignmentStorage(), userId, attempt);
      } catch (cause) {
        setAssignmentNotice({ kind: "error", text: cause instanceof Error
          ? cause.message : "The assignment retry could not be saved, so nothing was sent." });
        return;
      }
    }
    assignmentAttemptRef.current = attempt;
    const generation = assignmentGeneration.current;
    const owner = ownerGeneration.current;
    setAssignmentSaving(true);
    setAssignmentNotice(null);
    try {
      await runWithOwnerAccess(client, userId, (ownerClient) => assignSupportTicket(ownerClient, attempt));
      if (!authMatchesRef.current || ownerGeneration.current !== owner
          || assignmentGeneration.current !== generation) return;
      clearPendingSupportTicketAssignment(
        assignmentStorage(), userId, selected.ticket_id, attempt.requestId,
      );
      assignmentAttemptRef.current = null;
      const member = assignmentManagers.find((item) => item.user_id === requestedAssignee);
      setAssignment(requestedAssignee && member ? {
        ticket_id: selected.ticket_id,
        assignee_user_id: requestedAssignee,
        assignee_email: member.email,
      } : null);
      setAssignmentNotice({ kind: "status", text: requestedAssignee
        ? "Case assignment saved and audited." : "Case returned to the unassigned queue." });
    } catch (cause) {
      if (cause instanceof OwnerSessionMismatchError) {
        invalidateOwner();
        return;
      }
      if (!(cause instanceof SupportTicketError) || cause.operation !== "retryable") {
        clearPendingSupportTicketAssignment(
          assignmentStorage(), userId, selected.ticket_id, attempt.requestId,
        );
        assignmentAttemptRef.current = null;
      }
      setAssignmentNotice({ kind: "error", text: "Assignment couldn’t be confirmed. Refresh the case, then retry with an authorized Staff manager." });
    } finally {
      if (ownerGeneration.current === owner && assignmentGeneration.current === generation) {
        setAssignmentSaving(false);
      }
    }
  }

  if (!ownerReady) return <main className={`staff-support staff-support--${appearance} ${styles.support}`}>
    <h1 id="staff-support-title">Support cases</h1>
    <p role="status">{sessionChanged
      ? "This staff session changed. Sign in with the staff account that opened this queue."
      : "Checking your staff sign-in…"}</p>
    {sessionChanged && <a href="/auth?mode=signin">Sign in with staff account</a>}
  </main>;

  return <main className={`staff-support staff-support--${appearance} ${styles.support} ${selected ? styles.supportSelected : ""}`} aria-labelledby="staff-support-title">
    <h1 id="staff-support-title">Support cases</h1>
    <p className="staff-support__intro">
      Reply to account, technical, campaign, deal, payment, and moderation appeal cases. Case activity is audited; message text is kept out of audit records.
    </p>
    <div className="staff-support__privacy">
      Use case details only to respond to the requester. Do not ask for passwords, complete payment-card or bank details, or tax identification numbers. Email and push delivery are not connected.
    </div>
    <div className="staff-support__toolbar">
      <label htmlFor="staff-support-filter">Show cases</label>
      <select id="staff-support-filter" value={filter} disabled={loading || sessionChanged}
        onChange={(event) => { void load(event.currentTarget.value as SupportStatus | "all"); }}>
        {filters.map((option) =>
          <option key={option.value} value={option.value}>{option.label}</option>)}
      </select>
      <button type="button" disabled={loading || sessionChanged} onClick={() => { void load(filter); }}>
        {loading ? "Refreshing…" : "Refresh"}
      </button>
    </div>
    {notice && <p className={"support-notice support-notice--" + notice.kind}
      role={notice.kind === "error" ? "alert" : "status"}>{notice.text}</p>}
    {tickets.length === 0
      ? <section className="staff-support__empty" aria-live="polite">
        <h2>{loading ? "Loading cases…" : "No cases in this view"}</h2>
        {!loading && <p>New support cases will appear here when submitted.</p>}
      </section>
      : <section className="staff-support__list" aria-label={tickets.length + " cases"}>
        {tickets.map((ticket) => <button key={ticket.ticket_id} type="button"
          className={"staff-support-card" + (ticket.ticket_id === selectedID ? " staff-support-card--selected" : "")}
          aria-pressed={ticket.ticket_id === selectedID} disabled={sessionChanged}
          onClick={() => setSelectedID(ticket.ticket_id)}>
          <span className="staff-support-card__top">
            <strong>{ticket.subject}</strong>
            <span className={"support-status support-status--" + ticket.status}>{statusLabel(ticket.status)}</span>
          </span>
          <span className="staff-support-card__meta">
            Case {ticket.ticket_id.slice(0, 8)} · {ticket.requester_handle ? "@" + ticket.requester_handle : "Account unavailable"} · {categoryLabel(ticket.category)}
          </span>
          <span className="staff-support-card__meta">Client version: {ticket.client_version}</span>
          <span className="staff-support-card__meta">Updated {when(ticket.updated_at)}</span>
        </button>)}
      </section>}
    {sessionChanged && <div className="support-notice support-notice--error" role="alert">
      <p>Your sign-in changed. Reload the support queue to continue.</p>
      <button type="button" className="support-secondary"
        onClick={() => window.location.reload()}>Reload support queue</button>
    </div>}
    {cursor && <button type="button" className="support-secondary"
      disabled={loading || sessionChanged} onClick={() => { void load(filter, cursor, true); }}>
      {loading ? "Loading…" : "Load older cases"}
    </button>}
    {selected && <div className={styles.supportDetail}>
      <SupportConversation key={userId.toLowerCase() + ":" + selected.ticket_id}
        ticket={selected} staff userId={userId}
        onUpdated={(result) => {
          if (!authMatchesRef.current || ownerGeneration.current !== selectedOwnerGeneration) return;
          applyResult(selected.ticket_id, result);
        }}
        onReload={() => { void load(filter); }}/>
      {assignmentManagers !== null && <section className={styles.supportAssignment}
        aria-labelledby="staff-support-assignment-title">
        <h2 id="staff-support-assignment-title">Case assignment</h2>
        <label htmlFor="staff-support-assignee">Assign to a support reviewer</label>
        <select id="staff-support-assignee" value={assigneeDraft}
          disabled={!assignmentLoaded || assignmentLoading || assignmentSaving || sessionChanged}
          onChange={(event) => {
            if (assignmentAttemptRef.current) {
              clearPendingSupportTicketAssignment(
                assignmentStorage(), userId, assignmentAttemptRef.current.ticketId,
                assignmentAttemptRef.current.requestId,
              );
            }
            assignmentAttemptRef.current = null;
            setAssigneeDraft(event.currentTarget.value);
            setAssignmentNotice(null);
          }}>
          <option value="">Unassigned</option>
          {assignmentManagers.map((member) => <option key={member.user_id} value={member.user_id}>
            {member.email}{member.user_id === userId ? " (you)" : ""}
          </option>)}
        </select>
        <button type="button" className="support-secondary"
          disabled={!assignmentLoaded || assignmentLoading || assignmentSaving || sessionChanged
            || (assignment?.assignee_user_id ?? "") === assigneeDraft}
          onClick={() => { void saveAssignment(); }}>
          {assignmentLoading ? "Loading assignment…" : assignmentSaving ? "Saving assignment…" : "Save assignment"}
        </button>
        {assignment && <p>Currently assigned to {assignment.assignee_email}.</p>}
        {assignmentNotice && <p className={assignmentNotice.kind === "error"
          ? "support-notice support-notice--error" : "support-notice support-notice--status"}
          role={assignmentNotice.kind === "error" ? "alert" : "status"}>{assignmentNotice.text}</p>}
      </section>}
    </div>}
  </main>;
}
