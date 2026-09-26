"use client";

import { useMemo, useState } from "react";
import {
  listSupportTickets,
  SupportTicketError,
  type SupportPage,
  type SupportStatus,
  type SupportTicket,
  type SupportTicketCursor,
} from "@/lib/supabase/support-tickets";
import { createBrowserSupabaseClient } from "@/lib/supabase/browser";
import { SupportConversation } from "@/components/support/support-conversation";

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
function when(value: string): string {
  const date = Date.parse(value);
  return Number.isFinite(date)
    ? new Intl.DateTimeFormat(undefined, { dateStyle: "medium", timeStyle: "short" }).format(date)
    : "Time unavailable";
}

export function SupportQueue({ initial, initialLoadError = false, appearance = "system" }: {
  initial: SupportPage<SupportTicket & {
    requester_handle: string | null; client_version: string;
  }, SupportTicketCursor>;
  initialLoadError?: boolean;
  appearance?: "light" | "dark" | "system";
}) {
  const client = useMemo(() => createBrowserSupabaseClient(), []);
  const [tickets, setTickets] = useState(initial.items);
  const [filter, setFilter] = useState<SupportStatus | "all">("open");
  const [cursor, setCursor] = useState(initial.nextCursor);
  const [hasMore, setHasMore] = useState(initial.hasMore);
  const [selectedID, setSelectedID] = useState<string | null>(null);
  const [loading, setLoading] = useState(false);
  const [notice, setNotice] = useState<{ kind: "status" | "error"; text: string } | null>(
    initialLoadError ? { kind: "error", text: "The queue could not load. Retry to check the server again." } : null,
  );

  async function load(nextFilter = filter, nextCursor: SupportTicketCursor | null = null, append = false) {
    setLoading(true);
    setNotice(null);
    try {
      const page = await listSupportTickets(client, nextFilter, nextCursor);
      setTickets((current) => append
        ? [...current, ...page.items.filter((item) =>
          !current.some((existing) => existing.ticket_id === item.ticket_id))]
        : page.items);
      setFilter(nextFilter);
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

  function applyResult(ticketId: string, result: { status: SupportStatus; version: number; updated_at: string }) {
    setTickets((current) => current.flatMap((ticket) => {
      if (ticket.ticket_id !== ticketId) return [ticket];
      if (filter !== "all" && filter !== result.status) return [];
      return [{ ...ticket, status: result.status, version: result.version,
        updated_at: result.updated_at }];
    }));
  }

  const selected = tickets.find((ticket) => ticket.ticket_id === selectedID) ?? null;

  return <main className={`staff-support staff-support--${appearance}`} aria-labelledby="staff-support-title">
    <p className="eyebrow">Private operator tools</p>
    <h1 id="staff-support-title">Support cases</h1>
    <p className="staff-support__intro">
      Reply to account, technical, campaign, deal, and payment questions. Case activity is audited; message text is kept out of audit records.
    </p>
    <div className="staff-support__privacy">
      Use case details only to respond to the requester. Do not ask for passwords, complete payment-card or bank details, or tax identification numbers. Email and push delivery are not connected.
    </div>
    <div className="staff-support__toolbar">
      <label htmlFor="staff-support-filter">Show cases</label>
      <select id="staff-support-filter" value={filter} disabled={loading}
        onChange={(event) => { void load(event.currentTarget.value as SupportStatus | "all"); }}>
        {filters.map((option) =>
          <option key={option.value} value={option.value}>{option.label}</option>)}
      </select>
      <button type="button" disabled={loading} onClick={() => { void load(filter); }}>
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
          aria-pressed={ticket.ticket_id === selectedID} onClick={() => setSelectedID(ticket.ticket_id)}>
          <span className="staff-support-card__top">
            <strong>{ticket.subject}</strong>
            <span className={"support-status support-status--" + ticket.status}>{statusLabel(ticket.status)}</span>
          </span>
          <span className="staff-support-card__meta">
            Case {ticket.ticket_id.slice(0, 8)} · {ticket.requester_handle ? "@" + ticket.requester_handle : "Account unavailable"} · {ticket.category.replaceAll("_", " ")}
          </span>
          <span className="staff-support-card__meta">Client version: {ticket.client_version}</span>
          <span className="staff-support-card__meta">Updated {when(ticket.updated_at)}</span>
        </button>)}
      </section>}
    {hasMore && cursor && <button type="button" className="support-secondary"
      disabled={loading} onClick={() => { void load(filter, cursor, true); }}>
      {loading ? "Loading…" : "Load older cases"}
    </button>}
    {selected && <SupportConversation key={selected.ticket_id}
      ticket={selected} staff
      onUpdated={(result) => applyResult(selected.ticket_id, result)}
      onReload={() => { void load(filter); }}/>}
  </main>;
}
