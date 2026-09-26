"use client";

import { useEffect, useMemo, useRef, useState } from "react";
import {
  listSupportTicketMessages,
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

function when(value: string): string {
  const date = Date.parse(value);
  return Number.isFinite(date)
    ? new Intl.DateTimeFormat(undefined, { dateStyle: "medium", timeStyle: "short" }).format(date)
    : "Time unavailable";
}

export function SupportConversation({ ticket, staff, onUpdated, onReload }: {
  ticket: SupportTicket;
  staff: boolean;
  onUpdated: (result: { status: SupportStatus; version: number; updated_at: string }) => void;
  onReload: () => void;
}) {
  const client = useMemo(() => createBrowserSupabaseClient(), []);
  const [messages, setMessages] = useState<SupportMessage[]>([]);
  const [cursor, setCursor] = useState<SupportMessageCursor | null>(null);
  const [hasMore, setHasMore] = useState(false);
  const [loading, setLoading] = useState(true);
  const [busy, setBusy] = useState(false);
  const [reply, setReply] = useState("");
  const [notice, setNotice] = useState<{ kind: "status" | "error"; text: string } | null>(null);
  const [pendingReply, setPendingReply] = useState<{
    ticketId: string; expectedVersion: number; message: string; requestId: string;
  } | null>(null);
  const pendingReplyRef = useRef<typeof pendingReply>(null);
  const [pendingTransition, setPendingTransition] = useState<{
    ticketId: string; expectedVersion: number; nextStatus: "awaiting_user" | "resolved"; requestId: string;
  } | null>(null);
  const pendingTransitionRef = useRef<typeof pendingTransition>(null);

  async function loadMessages(next: SupportMessageCursor | null = null, append = false) {
    setLoading(true);
    setNotice(null);
    try {
      const page: SupportPage<SupportMessage, SupportMessageCursor> =
        await listSupportTicketMessages(client, ticket.ticket_id, next);
      setMessages((current) => append
        ? [...page.items.filter((item) =>
          !current.some((existing) => existing.message_id === item.message_id)), ...current]
        : page.items);
      setCursor(page.nextCursor);
      setHasMore(page.hasMore);
    } catch (cause) {
      const error = cause instanceof SupportTicketError
        ? cause : new SupportTicketError("retryable");
      if (error.operation === "unavailable") setMessages([]);
      setNotice({ kind: "error", text: error.message });
    } finally {
      setLoading(false);
    }
  }

  useEffect(() => { void loadMessages(); }, [ticket.ticket_id]);

  async function sendReply() {
    if (busy) return;
    const attempt = pendingReplyRef.current ?? {
      ticketId: ticket.ticket_id,
      expectedVersion: ticket.version,
      message: reply.trim(),
      requestId: crypto.randomUUID(),
    };
    if (attempt.message.length < 1 || attempt.message.length > 4000) {
      setNotice({ kind: "error", text: "Write a reply of up to 4,000 characters." });
      return;
    }
    pendingReplyRef.current = attempt;
    setPendingReply(attempt);
    setBusy(true);
    setNotice(null);
    try {
      const result = await replyToSupportTicket(client, attempt);
      pendingReplyRef.current = null;
      setPendingReply(null);
      setReply("");
      onUpdated(result);
      await loadMessages();
      setNotice({ kind: "status", text: "Reply sent." });
    } catch (cause) {
      const error = cause instanceof SupportTicketError
        ? cause : new SupportTicketError("retryable");
      if (error.operation !== "retryable") {
        pendingReplyRef.current = null;
        setPendingReply(null);
      }
      if (error.operation === "conflict") {
        onReload();
        await loadMessages();
        setNotice({ kind: "error", text: "This case changed elsewhere. It has been refreshed; review it before replying again." });
      } else {
        setNotice({ kind: "error", text: error.message });
      }
    } finally {
      setBusy(false);
    }
  }

  async function changeStatus(nextStatus: "awaiting_user" | "resolved") {
    if (busy) return;
    const attempt = pendingTransitionRef.current ?? {
      ticketId: ticket.ticket_id,
      expectedVersion: ticket.version,
      nextStatus,
      requestId: crypto.randomUUID(),
    };
    pendingTransitionRef.current = attempt;
    setPendingTransition(attempt);
    setBusy(true);
    setNotice(null);
    try {
      const result = await transitionSupportTicket(client, attempt);
      pendingTransitionRef.current = null;
      setPendingTransition(null);
      onUpdated(result);
      setNotice({ kind: "status", text: nextStatus === "resolved" ? "Case marked resolved." : "Case is waiting for the requester." });
    } catch (cause) {
      const error = cause instanceof SupportTicketError
        ? cause : new SupportTicketError("retryable");
      if (error.operation !== "retryable") {
        pendingTransitionRef.current = null;
        setPendingTransition(null);
      }
      if (error.operation === "conflict") {
        onReload();
        setNotice({ kind: "error", text: "This case changed elsewhere. Refresh the queue before updating it." });
      } else {
        setNotice({ kind: "error", text: error.message });
      }
    } finally {
      setBusy(false);
    }
  }

  const statusLabel = ticket.status === "awaiting_support" ? "Waiting for Cosign"
    : ticket.status === "awaiting_user" ? "Waiting for you"
      : ticket.status === "resolved" ? "Resolved" : "Open";
  const actionStatus = pendingTransition?.nextStatus;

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
    <div className="support-conversation__messages" aria-label="Case conversation" aria-busy={loading}>
      {loading && messages.length === 0 && <p role="status">Loading conversation…</p>}
      {!loading && messages.length === 0 && <p>No messages are available for this case.</p>}
      {messages.map((item) => <article className={"support-message support-message--" + item.author_role}
        key={item.message_id}>
        <div className="support-message__meta">
          <strong>{item.author_role === "staff" ? "Cosign Support" : "You"}</strong>
          <time dateTime={item.created_at}>{when(item.created_at)}</time>
        </div>
        <p>{item.body}</p>
      </article>)}
    </div>
    {notice?.kind === "error" && messages.length === 0 && <button type="button"
      className="support-secondary" disabled={loading} onClick={() => { void loadMessages(); }}>
      {loading ? "Loading…" : "Retry loading conversation"}
    </button>}
    {hasMore && cursor && <button type="button" className="support-secondary"
      disabled={loading || busy} onClick={() => { void loadMessages(cursor, true); }}>
      {loading ? "Loading…" : "Load earlier messages"}
    </button>}
    {notice && <p className={"support-notice support-notice--" + notice.kind}
      role={notice.kind === "error" ? "alert" : "status"}>{notice.text}</p>}
    {ticket.status !== "resolved" || !staff
      ? <form className="support-reply" onSubmit={(event) => { event.preventDefault(); void sendReply(); }}>
        <label htmlFor={"support-reply-" + ticket.ticket_id}>{staff ? "Reply to requester" : "Add a reply"}</label>
        <textarea id={"support-reply-" + ticket.ticket_id} rows={4} maxLength={4000}
          value={pendingReply?.message ?? reply} disabled={busy || pendingReply !== null}
          onChange={(event) => setReply(event.currentTarget.value)}
          placeholder="Write a clear, private reply."/>
        <div className="support-reply__footer">
          <span>{(pendingReply?.message ?? reply).length}/4,000</span>
          <button type="submit" className="support-primary" disabled={busy || (!reply.trim() && !pendingReply)}>
            {busy ? "Sending…" : pendingReply ? "Retry same reply" : "Send reply"}
          </button>
        </div>
      </form>
      : <p className="support-resolved-note">This case is resolved. The requester can reply to reopen it.</p>}
    {staff && ticket.status !== "resolved" && <div className="support-staff-actions">
      {ticket.status !== "awaiting_user" && <button type="button" className="support-secondary"
        disabled={busy || (pendingTransition !== null && pendingTransition.nextStatus !== "awaiting_user")}
        onClick={() => { void changeStatus("awaiting_user"); }}>
        {busy && actionStatus === "awaiting_user" ? "Updating…"
          : actionStatus === "awaiting_user" ? "Retry same status update" : "Mark waiting for requester"}
      </button>}
      <button type="button" className="support-secondary"
        disabled={busy || (pendingTransition !== null && pendingTransition.nextStatus !== "resolved")}
        onClick={() => { void changeStatus("resolved"); }}>
        {busy && actionStatus === "resolved" ? "Updating…"
          : actionStatus === "resolved" ? "Retry same status update" : "Resolve case"}
      </button>
    </div>}
  </section>;
}
