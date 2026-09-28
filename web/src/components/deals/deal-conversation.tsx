"use client";

import { useCallback, useEffect, useMemo, useState } from "react";
import Link from "next/link";
import { DealMessageSendSession } from "@/lib/deal-message-send-session";
import { createBrowserSupabaseClient } from "@/lib/supabase/browser";
import {
  listDealMessagePage, loadDealStage, sendDealMessage,
  type DealMessage, type DealMessageCursor,
} from "@/lib/supabase/deal-messages";
import type { CreatorDealStage } from "@/lib/supabase/creator-deals";

type LoadState = "loading" | "ready" | "error";

function sendError(cause: unknown, uncertain: boolean): string {
  const code = typeof cause === "object" && cause !== null && "code" in cause
    ? cause.code : null;
  if (code === "55000") return "This conversation is read-only.";
  if (code === "42501" || code === "28000") return "You no longer have access to this conversation.";
  if (code === "22023") return "Write a message of 1–4000 characters.";
  if (code === "23505") return "This message conflicts with a previous send.";
  return uncertain
    ? "The send result is uncertain. Retry the same message to confirm it."
    : "The message could not be sent.";
}

export function DealConversation({ dealId, userId, backHref = "/deals",
  expectedWorkspaceId, heading = "Deal conversation", subheading = "Private to this deal",
  appearance = "system" }: {
  dealId: string; userId: string; backHref?: string; expectedWorkspaceId?: string;
  heading?: string; subheading?: string;
  appearance?: "light" | "dark" | "system";
}) {
  const client = useMemo(() => createBrowserSupabaseClient(), []);
  const storageKey = `cosign:deal-message:${userId}:${dealId}`;
  const session = useMemo(() => new DealMessageSendSession(
    (attempt) => sendDealMessage(client, attempt),
    async (id) => (await listDealMessagePage(client, id)).messages,
    () => crypto.randomUUID(),
    (attempt) => {
      if (attempt) window.sessionStorage.setItem(storageKey, JSON.stringify(attempt));
      else window.sessionStorage.removeItem(storageKey);
    },
  ), [client, storageKey]);
  const [messages, setMessages] = useState<DealMessage[]>([]);
  const [cursor, setCursor] = useState<DealMessageCursor | null>(null);
  const [stage, setStage] = useState<CreatorDealStage | null>(null);
  const [loadState, setLoadState] = useState<LoadState>("loading");
  const [loadingMore, setLoadingMore] = useState(false);
  const [busy, setBusy] = useState(false);
  const [body, setBody] = useState("");
  const [notice, setNotice] = useState("");
  const [pending, setPending] = useState(false);

  const refresh = useCallback(async () => {
    const [page, currentStage] = await Promise.all([
      listDealMessagePage(client, dealId),
      loadDealStage(client, dealId, expectedWorkspaceId),
    ]);
    setMessages(page.messages);
    setCursor(page.nextCursor);
    setStage(currentStage);
  }, [client, dealId, expectedWorkspaceId]);

  useEffect(() => {
    let active = true;
    try {
      const saved = window.sessionStorage.getItem(storageKey);
      if (saved) {
        const attempt = JSON.parse(saved);
        if (attempt.dealId !== dealId) throw new Error("Wrong deal.");
        session.restorePending(attempt);
        setBody(attempt.body);
        setPending(true);
        setNotice("An unconfirmed message is ready to retry with its original ID.");
      }
    } catch {
      try { window.sessionStorage.removeItem(storageKey); } catch { /* Storage unavailable. */ }
    }
    Promise.all([
      listDealMessagePage(client, dealId),
      loadDealStage(client, dealId, expectedWorkspaceId),
    ]).then(([page, currentStage]) => {
      if (!active) return;
      setMessages(page.messages);
      setCursor(page.nextCursor);
      setStage(currentStage);
      setLoadState("ready");
    }, () => { if (active) setLoadState("error"); });
    return () => { active = false; };
  }, [client, dealId, expectedWorkspaceId, session, storageKey]);

  async function loadMore() {
    if (!cursor || loadingMore) return;
    setLoadingMore(true);
    try {
      const page = await listDealMessagePage(client, dealId, { before: cursor });
      setMessages((previous) => [
        ...previous, ...page.messages.filter((message) =>
          !previous.some((item) => item.message_id === message.message_id)),
      ]);
      setCursor(page.nextCursor);
      setNotice("");
    } catch {
      setNotice("Older messages could not load. Try again.");
    } finally { setLoadingMore(false); }
  }

  async function send(retry: boolean) {
    if (busy) return;
    setBusy(true);
    setNotice("");
    try {
      if (retry) await session.retryPending();
      else await session.sendNew(dealId, body);
      setPending(false);
      setBody("");
      try { await refresh(); }
      catch { setNotice("Message sent. Reload the conversation to see the latest history."); }
    } catch (cause) {
      const uncertain = session.pendingAttempt !== null;
      setPending(uncertain);
      setNotice(sendError(cause, uncertain));
      if (typeof cause === "object" && cause !== null && "code" in cause
          && cause.code === "55000") setStage("read_only_archive");
    } finally { setBusy(false); }
  }

  const readOnly = stage === "completed" || stage === "read_only_archive";
  return <div className={`deal-chat deal-chat--${appearance}`}>
    <header className="deal-chat__header">
      <Link href={backHref} aria-label="Back to conversations">‹</Link>
      <div><strong>{heading}</strong><span>{subheading}</span></div>
    </header>
    <main className="deal-chat__main">
      {loadState === "loading" && <p className="deal-chat__status">Loading conversation…</p>}
      {loadState === "error" && <div className="deal-chat__status" role="alert">
        <p>This conversation could not load.</p>
        <button type="button" onClick={() => {
          setLoadState("loading");
          void refresh().then(() => setLoadState("ready"),
            () => setLoadState("error"));
        }}>Try again</button>
      </div>}
      {loadState === "ready" && <>
        {cursor && <button type="button" className="deal-chat__older"
          disabled={loadingMore} onClick={() => void loadMore()}>
          {loadingMore ? "Loading…" : "Load older messages"}
        </button>}
        {messages.length === 0 && <p className="deal-chat__status">
          This conversation is ready. Keep contract changes in a formal contract version.
        </p>}
        <ol className="deal-chat__messages" aria-label="Deal messages">
          {[...messages].reverse().map((message) => <li key={message.message_id}
            className={message.sent_by_me ? "deal-chat__message is-mine" : "deal-chat__message"}>
            <span>{message.sent_by_me ? "You" : message.sender_role === "brand" ? "Brand" : "Creator"}</span>
            <p>{message.body}</p>
            <time dateTime={message.sent_at}>
              {new Date(message.sent_at).toLocaleString()}
            </time>
          </li>)}
        </ol>
      </>}
    </main>
    {loadState === "ready" && <div className="deal-chat__bottom">
      {notice && <p className="deal-chat__notice" role="alert">{notice}</p>}
      {readOnly && !pending ? <p className="deal-chat__read-only">This conversation is read-only.</p>
        : <form onSubmit={(event) => { event.preventDefault(); void send(pending); }}>
          <label htmlFor="deal-chat-body" className="visually-hidden">Message</label>
          <textarea id="deal-chat-body" value={body} maxLength={4000}
            disabled={pending || busy} rows={2} placeholder="Write a message"
            onChange={(event) => setBody(event.target.value)} />
          <button type="submit" disabled={busy || (!pending && !body.trim())}>
            {busy ? "Sending…" : pending ? "Retry same message" : "Send"}
          </button>
        </form>}
    </div>}
  </div>;
}
