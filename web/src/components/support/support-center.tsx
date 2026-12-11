"use client";

import { useCallback, useEffect, useMemo, useRef, useState, type FormEvent } from "react";
import {
  createSupportTicket,
  getMySupportTicket,
  listMySupportTickets,
  SUPPORT_CATEGORIES,
  SupportTicketError,
  type SupportCategory,
  type SupportPage,
  type SupportTicket,
  type SupportTicketCursor,
} from "@/lib/supabase/support-tickets";
import { createBrowserSupabaseClient } from "@/lib/supabase/browser";
import { OwnerSessionMismatchError, runWithOwnerAccess } from "@/lib/supabase/owner-access";
import { compareIsoTimestamps } from "@/lib/iso-timestamp";
import { refreshLoadedPages } from "@/lib/refresh-loaded-pages";
import {
  clearSupportWriteAttempt, readSupportCreateAttempt, saveSupportWriteAttempt, type SupportCreateAttempt,
} from "@/lib/support-ticket-write-attempt";
import { WorkspacePageHeading } from "@/components/desks/workspace-page-heading";
import { SupportConversation } from "./support-conversation";
import { SupportCaseScreenshot } from "./support-case-screenshot";
import styles from "./support-center.module.css";

function when(value: string): string {
  const date = Date.parse(value);
  return Number.isFinite(date)
    ? new Intl.DateTimeFormat(undefined, { dateStyle: "medium", timeStyle: "short" }).format(date)
    : "Time unavailable";
}

function statusLabel(status: SupportTicket["status"]): string {
  return status === "awaiting_support" ? "Waiting for Cosign"
    : status === "awaiting_user" ? "Waiting for you"
      : status === "resolved" ? "Resolved" : "Open";
}

function compareCaseCursors(left: SupportTicketCursor, right: SupportTicketCursor): number {
  const time = compareIsoTimestamps(left.updated_at, right.updated_at);
  if (time === null) throw new Error("The support case update timestamp is invalid.");
  if (time !== 0) return time;
  const leftId = left.ticket_id.toLowerCase();
  const rightId = right.ticket_id.toLowerCase();
  return leftId < rightId ? -1 : leftId > rightId ? 1 : 0;
}

export function SupportCenter(props: {
  initial: SupportPage<SupportTicket, SupportTicketCursor>;
  clientVersion: string;
  userId: string;
  initialLoadError?: boolean;
  mode?: "contact" | "bugReport";
  appearance?: "light" | "dark" | "system";
  selectedTicketID?: string;
  initialSelectedTicket?: SupportTicket | null;
}) {
  return <SupportCenterInstance key={`${props.userId.toLowerCase()}:${props.mode ?? "contact"}:${props.selectedTicketID ?? ""}`} {...props}/>;
}

function SupportCenterInstance({ initial, clientVersion, userId, initialLoadError = false, mode = "contact", appearance = "system", selectedTicketID, initialSelectedTicket }: {
  initial: SupportPage<SupportTicket, SupportTicketCursor>;
  clientVersion: string;
  userId: string;
  initialLoadError?: boolean;
  mode?: "contact" | "bugReport";
  appearance?: "light" | "dark" | "system";
  selectedTicketID?: string;
  initialSelectedTicket?: SupportTicket | null;
}) {
  const client = useMemo(() => createBrowserSupabaseClient(), []);
  const [tickets, setTickets] = useState(initial.items);
  const [cursor, setCursor] = useState(initial.hasMore ? initial.nextCursor : null);
  const loadedThrough = useRef(initial.nextCursor);
  const [selectedID, setSelectedID] = useState<string | null>(selectedTicketID ?? null);
  const [selectedTicket, setSelectedTicket] = useState(initialSelectedTicket);
  const [category, setCategory] = useState<SupportCategory>("account");
  const [subject, setSubject] = useState("");
  const [details, setDetails] = useState("");
  const [busy, setBusy] = useState(false);
  const [loading, setLoading] = useState<"idle" | "refresh" | "more">("idle");
  const [listError, setListError] = useState<string | null>(
    initialLoadError ? "Couldn’t load your cases. Try again." : null,
  );
  const [moreError, setMoreError] = useState<string | null>(null);
  const listBusy = useRef(false);
  const listRequest = useRef(0);
  const sessionGeneration = useRef(0);
  const authMatchesRef = useRef(false);
  const [ownerReady, setOwnerReady] = useState(false);
  const [sessionChanged, setSessionChanged] = useState(false);
  const [pending, setPending] = useState<SupportCreateAttempt | null>(null);
  const pendingRef = useRef<typeof pending>(null);
  const createInFlight = useRef(false);
  const attemptKey = `cosign:support-create:v1:${userId.toLowerCase()}:${mode}`;
  const [receiptID, setReceiptID] = useState<string | null>(null);
  const [notice, setNotice] = useState<{ kind: "status" | "error"; text: string } | null>(null);

  const invalidateOwner = useCallback(() => {
    authMatchesRef.current = false;
    setOwnerReady(false);
    sessionGeneration.current += 1;
    listRequest.current += 1;
    listBusy.current = false;
    loadedThrough.current = null;
    pendingRef.current = null;
    setSessionChanged(true);
    setBusy(false);
    setLoading("idle");
    setTickets([]);
    setCursor(null);
    setSelectedID(null);
    setSelectedTicket(undefined);
    setPending(null);
    setReceiptID(null);
    setListError(null);
    setMoreError(null);
    setSubject("");
    setDetails("");
    setNotice({ kind: "error", text: "Your account changed. Reload this page to continue." });
  }, []);

  useEffect(() => {
    const { data: { subscription } } = client.auth.onAuthStateChange((event, session) => {
      const matchesOwner = session?.user.id.toLowerCase() === userId.toLowerCase();
      if (event === "INITIAL_SESSION") {
        if (!matchesOwner) {
          invalidateOwner();
          return;
        }
        authMatchesRef.current = true;
        const saved = readSupportCreateAttempt(attemptKey, mode === "bugReport");
        pendingRef.current = saved;
        setPending(saved);
        if (saved) {
          setCategory(saved.category);
          setSubject(saved.subject);
          setDetails(saved.message);
        }
        setOwnerReady(true);
        setNotice(null);
        return;
      }
      if (matchesOwner && authMatchesRef.current) return;
      invalidateOwner();
    });
    return () => {
      authMatchesRef.current = false;
      sessionGeneration.current++;
      subscription.unsubscribe();
    };
  }, [attemptKey, client, invalidateOwner, mode, userId]);

  async function refresh(append = false) {
    if (listBusy.current || !authMatchesRef.current) return;
    listBusy.current = true;
    const request = ++listRequest.current;
    const isCurrent = () => request === listRequest.current && authMatchesRef.current;
    const through = loadedThrough.current;
    setLoading(append ? "more" : "refresh");
    if (append) setMoreError(null);
    else setListError(null);
    try {
      const result = await runWithOwnerAccess(client, userId, async (ownerClient) => {
        const read = async (before: SupportTicketCursor | null) => {
          const page = await listMySupportTickets(ownerClient, before);
          return { items: page.items, nextCursor: page.hasMore ? page.nextCursor : null };
        };
        const page = append ? await read(cursor) : await refreshLoadedPages(
          1, read, (ticket) => ticket.ticket_id, isCurrent,
          through ? { cursor: through, compare: compareCaseCursors } : undefined,
        );
        if (!page || !isCurrent()) return null;
        const activeTicket = !append && selectedID
          ? page.items.find((ticket) => ticket.ticket_id === selectedID)
            ?? await getMySupportTicket(ownerClient, selectedID).catch((cause: unknown) =>
              cause instanceof SupportTicketError && cause.operation === "unavailable" ? null : undefined)
          : undefined;
        return { page, activeTicket };
      });
      if (!result || !isCurrent()) return;
      const { page, activeTicket } = result;
      setTickets((current) => {
        const byId = new Map(current.map((ticket) => [ticket.ticket_id, ticket]));
        if (append) return [...current, ...page.items.filter((item) => !byId.has(item.ticket_id))];
        return page.items.map((item) => {
          const previous = byId.get(item.ticket_id);
          return previous && previous.version > item.version ? previous : item;
        });
      });
      const last = page.items.at(-1);
      if (last || !append) loadedThrough.current = last
        ? { updated_at: last.updated_at, ticket_id: last.ticket_id } : null;
      setCursor(page.nextCursor);
      setListError(null);
      setMoreError(null);
      if (!append && selectedID) {
        setSelectedTicket((current) => current?.ticket_id === selectedID
          && (activeTicket === undefined || (activeTicket && current.version > activeTicket.version))
          ? current : activeTicket);
      }
    } catch (cause) {
      if (!isCurrent()) return;
      if (cause instanceof OwnerSessionMismatchError) {
        invalidateOwner();
        return;
      }
      const error = cause instanceof SupportTicketError
        ? cause : new SupportTicketError("retryable");
      if (error.operation === "unavailable") {
        setTickets([]);
        setCursor(null);
        loadedThrough.current = null;
        setSelectedID(null);
        setSelectedTicket(undefined);
      }
      if (append && error.operation !== "unavailable") setMoreError(error.message);
      else setListError(error.message);
    } finally {
      if (request === listRequest.current) {
        listBusy.current = false;
        setLoading("idle");
      }
    }
  }

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (createInFlight.current || !authMatchesRef.current) return;
    const requestedSession = sessionGeneration.current;
    const normalizedDetails = details.trim();
    const attempt = pendingRef.current ?? {
      requestId: crypto.randomUUID(),
      category: mode === "bugReport" ? "technical" as const : category,
      subject: mode === "bugReport"
        ? `Bug: ${Array.from(normalizedDetails).slice(0, 120).join("")}` : subject.trim(),
      message: normalizedDetails,
      clientVersion,
    };
    createInFlight.current = true;
    pendingRef.current = attempt;
    setPending(attempt);
    saveSupportWriteAttempt(attemptKey, attempt);
    setBusy(true);
    setReceiptID(null);
    setNotice(null);
    try {
      const result = await runWithOwnerAccess(client, userId, (ownerClient) => createSupportTicket(ownerClient, attempt));
      clearSupportWriteAttempt(attemptKey, attempt.requestId);
      if (!authMatchesRef.current || sessionGeneration.current !== requestedSession) return;
      pendingRef.current = null;
      setPending(null);
      setReceiptID(result.ticketId);
      setSubject("");
      setDetails("");
      if (mode === "contact") {
        const [linkedCase] = await Promise.all([
          runWithOwnerAccess(client, userId, (ownerClient) =>
            getMySupportTicket(ownerClient, result.ticketId)).catch(() => null),
          refresh(),
        ]);
        if (!authMatchesRef.current || sessionGeneration.current !== requestedSession) return;
        setSelectedID(result.ticketId);
        if (linkedCase) setSelectedTicket(linkedCase);
      }
      setNotice({ kind: "status", text: mode === "bugReport"
        ? "Bug report sent. Reference: " + result.ticketId.slice(0, 8).toUpperCase() + "."
        : "Case " + result.ticketId.slice(0, 8) + " created. Replies will appear here." });
    } catch (cause) {
      if (!authMatchesRef.current || sessionGeneration.current !== requestedSession) return;
      const error = cause instanceof SupportTicketError
        ? cause : new SupportTicketError("retryable");
      if (error.operation !== "retryable") {
        clearSupportWriteAttempt(attemptKey, attempt.requestId);
        pendingRef.current = null;
        setPending(null);
      }
      setNotice({ kind: "error", text: error.message });
    } finally {
      createInFlight.current = false;
      if (sessionGeneration.current === requestedSession) setBusy(false);
    }
  }

  const listedTicket = tickets.find((ticket) => ticket.ticket_id === selectedID);
  const selected = selectedTicket?.ticket_id === selectedID
    && (!listedTicket || selectedTicket.version > listedTicket.version) ? selectedTicket : listedTicket;
  const conversation = mode === "contact" && selected && <SupportConversation key={userId + ":" + selected.ticket_id}
    ticket={selected} staff={false} userId={userId}
    onUpdated={(result) => {
      const updated = (ticket: SupportTicket) => ticket.ticket_id === selected.ticket_id && ticket.version <= result.version
        ? { ...ticket, ...result } : ticket;
      setTickets((current) => current.map(updated));
      setSelectedTicket((current) => current ? updated(current) : current);
    }}
    onReload={() => { void refresh(); }}
  />;
  const detailLength = Array.from(pending?.message ?? details).length;

  if (!ownerReady) {
    return <main className={`support-center support-center--${appearance} ${styles.support}`
      + (mode === "bugReport" ? " support-center--bug" : "")}
      aria-labelledby="support-center-title" aria-busy="true">
      <WorkspacePageHeading id="support-center-title" eyebrow="Help and support"
        actions={<a className={styles.backLink} href="/app">Back to workspace</a>}
        title={mode === "bugReport" ? "Report a bug" : "How can we help?"}
        description={mode === "bugReport"
          ? "Tell us what happened, what you expected, and how to reproduce it."
          : "Send a private message to Cosign Support."}/>
      <p className="support-center__empty" role={sessionChanged ? "alert" : "status"}>
        {sessionChanged ? "Your account changed. Reload this page to continue."
          : "Checking your sign-in…"}
      </p>
    </main>;
  }

  return <main className={`support-center support-center--${appearance} ${styles.support}`
    + (mode === "bugReport" ? " support-center--bug" : "")}
    aria-labelledby="support-center-title" aria-busy={busy || loading !== "idle"}>
    <WorkspacePageHeading id="support-center-title" eyebrow="Help and support"
      actions={<a className={styles.backLink} href="/app">Back to workspace</a>}
      title={mode === "bugReport" ? "Report a bug" : "How can we help?"}
      description={mode === "bugReport"
        ? "Tell us what happened, what you expected, and how to reproduce it."
        : "Send a private message to Cosign Support."}/>
    <div className="support-center__privacy">
      <strong>Privacy</strong>
      <span>Don’t include passwords, bank or payment details, or tax IDs. Replies appear here.</span>
    </div>
    {notice && <p className={"support-notice support-notice--" + notice.kind}
      role={notice.kind === "error" ? "alert" : "status"}>{notice.text}</p>}

    {mode === "bugReport" && receiptID && <>
      <a className="support-center__cases-link" href={`/app/support?ticket=${receiptID}`}>View this report</a>
      <SupportCaseScreenshot key={receiptID} ticketId={receiptID} userId={userId} canUpload/>
    </>}
    {mode === "contact" && receiptID && !selected &&
      <a className="support-center__cases-link" href={`/app/support?ticket=${receiptID}`}>View this case</a>}
    {selectedTicketID && conversation}
    {selectedTicketID && selectedID === selectedTicketID && !selected && <p className="support-notice" role="status">
      {selectedTicket === null ? "This case is unavailable." : "Couldn’t load this case. Refresh your cases to try again."}
    </p>}
    <div className={"support-center__layout"
      + (mode === "bugReport" ? " support-center__layout--bug" : "")}>
      <section className="support-center__compose" aria-labelledby="support-new-case">
        <h2 id="support-new-case">{mode === "bugReport" ? "Your report" : "New message"}</h2>
        <form onSubmit={(event) => { void submit(event); }} aria-busy={busy}>
          {mode === "contact" && <>
            <label htmlFor="support-category">What is this about?</label>
            <select id="support-category" value={pending?.category ?? category}
              disabled={busy || pending !== null || sessionChanged}
              onChange={(event) => setCategory(event.currentTarget.value as SupportCategory)}>
              {SUPPORT_CATEGORIES.map((item) =>
                <option value={item.value} key={item.value}>{item.label}</option>)}
            </select>
            <label htmlFor="support-subject">
              {(pending?.category ?? category) === "moderation_appeal" ? "Decision you’re appealing" : "Subject"}
            </label>
            <input id="support-subject" maxLength={140} minLength={5} required
              value={pending?.subject ?? subject} disabled={busy || pending !== null || sessionChanged}
              onChange={(event) => setSubject(event.currentTarget.value)}
              aria-describedby="support-subject-hint"
              placeholder={(pending?.category ?? category) === "moderation_appeal"
                ? "For example, an account restriction" : "Summarize the issue"}/>
            <span id="support-subject-hint" className={styles.fieldHint}>5–140 characters.</span>
          </>}
          <label htmlFor="support-details">{mode === "bugReport" ? "What went wrong?"
            : (pending?.category ?? category) === "moderation_appeal" ? "Why should it be reviewed?"
              : "Describe the issue"}</label>
          {mode === "contact" && (pending?.category ?? category) === "moderation_appeal" &&
            <p className={styles.fieldHint} id="support-appeal-hint">
              Include the moderation action you’re appealing and its case reference, if available.
            </p>}
          <textarea id="support-details" rows={6} minLength={10} maxLength={4000} required
            value={pending?.message ?? details} disabled={busy || pending !== null || sessionChanged}
            onChange={(event) => setDetails(event.currentTarget.value)}
            aria-describedby={mode === "contact" && (pending?.category ?? category) === "moderation_appeal"
              ? "support-appeal-hint support-details-hint support-details-count"
              : "support-details-hint support-details-count"}
            placeholder={mode === "bugReport"
              ? "What happened? What should have happened? How can we reproduce it?"
              : (pending?.category ?? category) === "moderation_appeal"
                ? "Which decision are you appealing, and why should it be reviewed?"
              : "What happened? Include steps to reproduce it."}/>
          <span id="support-details-hint" className={styles.fieldHint}>10–4,000 characters.</span>
          <div className="support-reply__footer">
            <span id="support-details-count">{detailLength}/4,000 characters</span>
            <button className="support-primary" type="submit" aria-describedby={pending ? "support-pending-retry-hint" : undefined} disabled={busy || sessionChanged
              || (!pending && (details.trim().length < 10
                || (mode === "contact" && subject.trim().length < 5)))}>
              {busy ? "Sending…" : pending
                ? mode === "bugReport" ? "Retry same report" : "Retry same message"
                : mode === "bugReport" ? "Send report" : "Send message"}
            </button>
          </div>
          {pending && <p id="support-pending-retry-hint" className={styles.fieldHint} role="status">
            This retries the original request without creating a second case.
          </p>}
        </form>
      </section>

      {mode === "contact" && <section className="support-center__cases" aria-labelledby="support-my-cases">
        <div className="support-center__section-title">
          <h2 id="support-my-cases">Your cases</h2>
          <button type="button" className="support-secondary" disabled={loading !== "idle" || busy || sessionChanged}
            onClick={() => { void refresh(); }}>
            {loading === "refresh" ? "Refreshing…" : loading === "more" ? "Loading…" : "Refresh"}
          </button>
        </div>
        {listError && <div className={styles.listError} role={tickets.length > 0 ? "status" : "alert"}>
          <p>{tickets.length > 0 ? "Couldn’t refresh your cases. Showing the last loaded cases." : listError}</p>
          <button type="button" className="support-secondary" disabled={loading !== "idle" || busy || sessionChanged}
            onClick={() => { void refresh(); }}>Retry</button>
        </div>}
        {tickets.length === 0 && loading === "refresh" && <p className="support-center__empty" role="status">Loading your cases…</p>}
        {tickets.length === 0 && loading === "idle" && !listError && <p className="support-center__empty" role="status">No support cases yet.</p>}
        {tickets.length > 0 && <ul className="support-ticket-list" aria-label="Support cases" aria-busy={loading !== "idle"}>
            {tickets.map((ticket) => <li key={ticket.ticket_id}>
              <button type="button" className={"support-ticket-card"
                + (ticket.ticket_id === selectedID ? " support-ticket-card--selected" : "")}
                aria-pressed={ticket.ticket_id === selectedID}
                onClick={() => setSelectedID(ticket.ticket_id)}>
                <span className="support-ticket-card__top">
                  <strong>{ticket.subject}</strong>
                  <span className={"support-status support-status--" + ticket.status}>{statusLabel(ticket.status)}</span>
                </span>
                <span className="support-ticket-card__meta">
                  Case {ticket.ticket_id.slice(0, 8)} · Updated {when(ticket.updated_at)}
                </span>
              </button>
            </li>)}
          </ul>}
        {moreError && <div className={styles.listError} role="alert">
          <p>{moreError}</p>
          <button type="button" className="support-secondary" disabled={loading !== "idle" || busy}
            onClick={() => { void refresh(true); }}>Retry older cases</button>
        </div>}
        {cursor && !moreError && <button type="button" className="support-secondary support-ticket-list__more"
          disabled={loading !== "idle" || busy || sessionChanged} onClick={() => { void refresh(true); }}>
          {loading === "more" ? "Loading older cases…" : "Load older cases"}
        </button>}
      </section>}
    </div>

    {!selectedTicketID && conversation}
  </main>;
}
