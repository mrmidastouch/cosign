"use client";

import { useMemo, useRef, useState, type FormEvent } from "react";
import {
  createSupportTicket,
  listMySupportTickets,
  SUPPORT_CATEGORIES,
  SupportTicketError,
  type SupportCategory,
  type SupportPage,
  type SupportTicket,
  type SupportTicketCursor,
} from "@/lib/supabase/support-tickets";
import { createBrowserSupabaseClient } from "@/lib/supabase/browser";
import { SupportConversation } from "./support-conversation";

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

export function SupportCenter({ initial, clientVersion, initialLoadError = false, mode = "contact", appearance = "system" }: {
  initial: SupportPage<SupportTicket, SupportTicketCursor>;
  clientVersion: string;
  initialLoadError?: boolean;
  mode?: "contact" | "bugReport";
  appearance?: "light" | "dark" | "system";
}) {
  const client = useMemo(() => createBrowserSupabaseClient(), []);
  const [tickets, setTickets] = useState(initial.items);
  const [cursor, setCursor] = useState(initial.nextCursor);
  const [hasMore, setHasMore] = useState(initial.hasMore);
  const [selectedID, setSelectedID] = useState<string | null>(null);
  const [category, setCategory] = useState<SupportCategory>("account");
  const [subject, setSubject] = useState("");
  const [details, setDetails] = useState("");
  const [busy, setBusy] = useState(false);
  const [loading, setLoading] = useState(false);
  const [pending, setPending] = useState<{
    requestId: string; category: SupportCategory; subject: string;
    message: string; clientVersion: string;
  } | null>(null);
  const pendingRef = useRef<typeof pending>(null);
  const [receiptID, setReceiptID] = useState<string | null>(null);
  const [notice, setNotice] = useState<{ kind: "status" | "error"; text: string } | null>(
    initialLoadError ? { kind: "error", text: "Your cases could not load. Retry to check the server again." } : null,
  );

  async function refresh(append = false) {
    setLoading(true);
    setNotice(null);
    try {
      const page = await listMySupportTickets(client, append ? cursor : null);
      setTickets((current) => append
        ? [...current, ...page.items.filter((item) =>
          !current.some((existing) => existing.ticket_id === item.ticket_id))]
        : page.items);
      setCursor(page.nextCursor);
      setHasMore(page.hasMore);
    } catch (cause) {
      const error = cause instanceof SupportTicketError
        ? cause : new SupportTicketError("retryable");
      if (error.operation === "unavailable") setTickets([]);
      setNotice({ kind: "error", text: error.message });
    } finally {
      setLoading(false);
    }
  }

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (busy) return;
    const normalizedDetails = details.trim();
    const attempt = pendingRef.current ?? {
      requestId: crypto.randomUUID(),
      category: mode === "bugReport" ? "technical" as const : category,
      subject: mode === "bugReport"
        ? `Bug: ${Array.from(normalizedDetails).slice(0, 120).join("")}` : subject.trim(),
      message: normalizedDetails,
      clientVersion,
    };
    pendingRef.current = attempt;
    setPending(attempt);
    setBusy(true);
    setReceiptID(null);
    setNotice(null);
    try {
      const result = await createSupportTicket(client, attempt);
      pendingRef.current = null;
      setPending(null);
      setReceiptID(result.ticketId);
      setSubject("");
      setDetails("");
      if (mode === "contact") {
        await refresh();
        setSelectedID(result.ticketId);
      }
      setNotice({ kind: "status", text: mode === "bugReport"
        ? "Report submitted. Reference: " + result.ticketId.slice(0, 8).toUpperCase() + "."
        : "Case " + result.ticketId.slice(0, 8) + " is saved. Replies will appear here." });
    } catch (cause) {
      const error = cause instanceof SupportTicketError
        ? cause : new SupportTicketError("retryable");
      if (error.operation !== "retryable") {
        pendingRef.current = null;
        setPending(null);
      }
      setNotice({ kind: "error", text: error.message });
    } finally {
      setBusy(false);
    }
  }

  const selected = tickets.find((ticket) => ticket.ticket_id === selectedID) ?? null;

  return <main className={`support-center support-center--${appearance}`
    + (mode === "bugReport" ? " support-center--bug" : "")}
    aria-labelledby="support-center-title">
    <p className="eyebrow">Help and support</p>
    <h1 id="support-center-title">{mode === "bugReport" ? "Report a bug" : "How can we help?"}</h1>
    <p className="support-center__intro">{mode === "bugReport"
      ? "Tell us what went wrong, what you expected, and the steps that led to it."
      : "Send a private message to Cosign Support or check a previous case. Your case and replies are saved to your account."}</p>
    <div className="support-center__privacy">
      Do not include passwords, full payment-card or bank details, or tax identification numbers. Replies appear here; email and push alerts are not connected yet.
    </div>
    {notice && <p className={"support-notice support-notice--" + notice.kind}
      role={notice.kind === "error" ? "alert" : "status"}>{notice.text}</p>}

    {mode === "bugReport" && receiptID && <a className="support-center__cases-link" href="/app/support">
      View your support cases
    </a>}
    <div className={"support-center__layout"
      + (mode === "bugReport" ? " support-center__layout--bug" : "")}>
      <section className="support-center__compose" aria-labelledby="support-new-case">
        <h2 id="support-new-case">{mode === "bugReport" ? "Your report" : "Contact support"}</h2>
        <form onSubmit={(event) => { void submit(event); }}>
          {mode === "contact" && <>
            <label htmlFor="support-category">What is this about?</label>
            <select id="support-category" value={pending?.category ?? category}
              disabled={busy || pending !== null}
              onChange={(event) => setCategory(event.currentTarget.value as SupportCategory)}>
              {SUPPORT_CATEGORIES.map((item) =>
                <option value={item.value} key={item.value}>{item.label}</option>)}
            </select>
            <label htmlFor="support-subject">Subject</label>
            <input id="support-subject" maxLength={140} minLength={5} required
              value={pending?.subject ?? subject} disabled={busy || pending !== null}
              onChange={(event) => setSubject(event.currentTarget.value)}
              placeholder="A short description"/>
          </>}
          <label htmlFor="support-details">{mode === "bugReport" ? "What went wrong?" : "Describe the issue"}</label>
          <textarea id="support-details" rows={6} minLength={10} maxLength={4000} required
            value={pending?.message ?? details} disabled={busy || pending !== null}
            onChange={(event) => setDetails(event.currentTarget.value)}
            placeholder={mode === "bugReport"
              ? "What happened? What did you expect? What steps led to it?"
              : "What happened? What did you expect? What steps reproduce it?"}/>
          <div className="support-reply__footer">
            <span>{Array.from(pending?.message ?? details).length}/4,000</span>
            <button className="support-primary" type="submit" disabled={busy
              || (!pending && (details.trim().length < 10
                || (mode === "contact" && subject.trim().length < 5)))}>
              {busy ? "Sending…" : pending ? "Retry same submission"
                : mode === "bugReport" ? "Submit report" : "Send to support"}
            </button>
          </div>
        </form>
      </section>

      {mode === "contact" && <section className="support-center__cases" aria-labelledby="support-my-cases">
        <div className="support-center__section-title">
          <h2 id="support-my-cases">Your cases</h2>
          <button type="button" className="support-secondary" disabled={loading || busy}
            onClick={() => { void refresh(); }}>
            {loading ? "Refreshing…" : "Refresh"}
          </button>
        </div>
        {tickets.length === 0
          ? <p className="support-center__empty">{loading ? "Loading cases…" : "You have no support cases yet."}</p>
          : <ul className="support-ticket-list">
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
        {hasMore && cursor && <button type="button" className="support-secondary support-ticket-list__more"
          disabled={loading || busy} onClick={() => { void refresh(true); }}>
          {loading ? "Loading…" : "Load older cases"}
        </button>}
      </section>}
    </div>

    {mode === "contact" && selected && <SupportConversation key={selected.ticket_id}
      ticket={selected} staff={false}
      onUpdated={(result) => setTickets((current) => current.map((item) =>
        item.ticket_id === selected.ticket_id
          ? { ...item, status: result.status, version: result.version, updated_at: result.updated_at } : item))}
      onReload={() => { void refresh(); }}
    />}
  </main>;
}
