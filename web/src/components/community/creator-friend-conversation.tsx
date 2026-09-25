"use client";

import Link from "next/link";
import { useCallback, useEffect, useMemo, useRef, useState } from "react";
import { CreatorFriendMessageSession, type CreatorFriendMessageAttempt } from "@/lib/creator-friend-message-session";
import { mergeFriendMessageHistory } from "@/lib/creator-friend-message-history";
import {
  listCreatorFriendMessagePage, sendCreatorFriendMessage,
  type CreatorFriendMessage, type CreatorFriendMessageCursor,
} from "@/lib/supabase/creator-friend-messages";
import { createBrowserSupabaseClient } from "@/lib/supabase/browser";

type LoadState = "loading" | "ready" | "error";
type FriendHeader = {
  profileId: string;
  handle: string;
  displayName: string;
  portraitUrl: string | null;
};

function messageFailure(cause: unknown, uncertain: boolean): string {
  const code = typeof cause === "object" && cause !== null && "code" in cause
    ? cause.code : null;
  if (code === "54000") return "You’ve sent several messages recently. Wait a moment, then try again.";
  if (code === "42501" || code === "28000") return "This friend conversation is no longer available.";
  if (code === "22023") return "Write a message of 1–4,000 characters.";
  if (code === "23505") return "This message conflicts with a previous send.";
  return uncertain
    ? "The send result is uncertain. Retry the same message to confirm it."
    : "Messages could not load. Check your connection and try again.";
}

export function CreatorFriendConversation({ threadId, userId, friend }: {
  threadId: string; userId: string; friend: FriendHeader;
}) {
  const client = useMemo(() => createBrowserSupabaseClient(), []);
  const storageKey = `cosign:creator-friend-message:${userId}:${threadId}`;
  const draftKey = storageKey + ":draft";
  const session = useMemo(() => new CreatorFriendMessageSession(
    (attempt) => sendCreatorFriendMessage(client, attempt),
    async (id) => (await listCreatorFriendMessagePage(client, id, { limit: 30 })).messages,
    () => crypto.randomUUID(),
    (attempt) => {
      if (attempt) window.sessionStorage.setItem(storageKey, JSON.stringify(attempt));
      else window.sessionStorage.removeItem(storageKey);
    },
  ), [client, storageKey]);
  const [messages, setMessages] = useState<CreatorFriendMessage[]>([]);
  const [cursor, setCursor] = useState<CreatorFriendMessageCursor | null>(null);
  const [loadState, setLoadState] = useState<LoadState>("loading");
  const [loadingMore, setLoadingMore] = useState(false);
  const [refreshing, setRefreshing] = useState(false);
  const [busy, setBusy] = useState(false);
  const [body, setBody] = useState("");
  const [notice, setNotice] = useState("");
  const [pending, setPending] = useState(false);
  const [stale, setStale] = useState(false);
  const [announcement, setAnnouncement] = useState("");
  const messagesRef = useRef<CreatorFriendMessage[]>([]);
  const loadStateRef = useRef<LoadState>("loading");
  const hasLoadedOlderRef = useRef(false);
  const receivedDuringVisitRef = useRef(0);
  const updateLoadState = useCallback((next: LoadState) => {
    loadStateRef.current = next;
    setLoadState(next);
  }, []);

  const refresh = useCallback(async () => {
    const page = await listCreatorFriendMessagePage(client, threadId, { limit: 30 });
    const previous = messagesRef.current;
    const known = new Set(previous.map((message) => message.message_id));
    const incoming = page.messages.filter((message) =>
      !message.sent_by_me && !known.has(message.message_id));
    if (loadStateRef.current === "ready" && incoming.length > 0) {
      receivedDuringVisitRef.current += incoming.length;
      setAnnouncement(
        `${incoming.length} new message${incoming.length === 1 ? "" : "s"} from ${friend.displayName}. ` +
        `${receivedDuringVisitRef.current} received since opening this chat.`,
      );
    }
    const merged = mergeFriendMessageHistory(page.messages, previous);
    messagesRef.current = merged;
    setMessages(merged);
    if (!hasLoadedOlderRef.current) setCursor(page.nextCursor);
    setStale(false);
    return page;
  }, [client, friend.displayName, threadId]);

  useEffect(() => {
    let active = true;
    messagesRef.current = [];
    updateLoadState("loading");
    hasLoadedOlderRef.current = false;
    receivedDuringVisitRef.current = 0;
    setMessages([]);
    setAnnouncement("");
    try {
      const saved = window.sessionStorage.getItem(storageKey);
      if (saved) {
        const attempt = JSON.parse(saved) as CreatorFriendMessageAttempt;
        if (attempt.threadId !== threadId || attempt.profileId !== friend.profileId) {
          throw new Error("Wrong conversation.");
        }
        session.restorePending(attempt);
        setBody(attempt.body);
        setPending(true);
        setNotice("An unconfirmed message is saved with its original ID. Retry to check its status.");
      } else {
        const draft = window.sessionStorage.getItem(draftKey);
        if (draft && Array.from(draft).length <= 4000) setBody(draft);
      }
    } catch {
      try { window.sessionStorage.removeItem(storageKey); } catch { /* Storage may be unavailable. */ }
    }
    void refresh().then(() => {
      if (active) updateLoadState("ready");
    }, () => { if (active) updateLoadState("error"); });
    return () => { active = false; };
  }, [draftKey, friend.profileId, refresh, session, storageKey, threadId, updateLoadState]);

  useEffect(() => {
    const timer = window.setInterval(() => {
      if (document.visibilityState !== "visible" || document.hasFocus() === false) return;
      void refresh().catch(() => setStale(true));
    }, 15000);
    const onResume = () => {
      if (document.visibilityState === "visible") void refresh().catch(() => setStale(true));
    };
    document.addEventListener("visibilitychange", onResume);
    window.addEventListener("focus", onResume);
    return () => {
      window.clearInterval(timer);
      document.removeEventListener("visibilitychange", onResume);
      window.removeEventListener("focus", onResume);
    };
  }, [refresh]);

  async function loadMore() {
    if (!cursor || loadingMore) return;
    setLoadingMore(true);
    try {
      const page = await listCreatorFriendMessagePage(client, threadId, {
        before: cursor, limit: 30,
      });
      const merged = mergeFriendMessageHistory(messagesRef.current, page.messages);
      messagesRef.current = merged;
      setMessages(merged);
      hasLoadedOlderRef.current = true;
      setCursor(page.nextCursor);
      setNotice("");
    } catch (cause) {
      setNotice(messageFailure(cause, false));
    } finally { setLoadingMore(false); }
  }

  async function send(retry: boolean) {
    if (busy) return;
    setBusy(true);
    setNotice("");
    try {
      if (retry) await session.retryPending();
      else await session.sendNew(friend.profileId, threadId, body);
      setPending(false);
      setBody("");
      try { window.sessionStorage.removeItem(draftKey); } catch { /* The confirmed message remains server-backed. */ }
      try { await refresh(); }
      catch { setStale(true); setNotice("Message sent. Refresh the conversation to see it."); }
    } catch (cause) {
      const uncertain = session.pendingAttempt !== null;
      setPending(uncertain);
      setNotice(messageFailure(cause, uncertain));
    } finally { setBusy(false); }
  }

  const initials = friend.displayName.trim().split(/\s+/).slice(0, 2)
    .map((part) => part[0] ?? "").join("").toUpperCase() || "?";

  return <div className="friend-chat">
    <header className="friend-chat__header">
      <Link href={`/app/creator/community/friends/${encodeURIComponent(friend.profileId)}`}
        aria-label={`Back to ${friend.displayName}’s profile`}>‹</Link>
      <span className="friend-chat__avatar" aria-hidden="true">
        {friend.portraitUrl ? <img src={friend.portraitUrl} alt=""/> : initials}
      </span>
      <div><h1>{friend.displayName}</h1><span>@{friend.handle} · Friend</span></div>
      <button type="button" className="friend-chat__refresh" disabled={refreshing}
        onClick={() => {
          setRefreshing(true);
          void refresh().then(() => setNotice(""), () => setNotice(messageFailure(null, false)))
            .finally(() => setRefreshing(false));
        }}>{refreshing ? "Updating…" : "Refresh"}</button>
    </header>
    <p className="visually-hidden" aria-live="polite" aria-atomic="true">{announcement}</p>
    <main className="friend-chat__main">
      <p className="friend-chat__privacy">Private between you and {friend.displayName}. Deal information and analytics are not shared here.</p>
      {stale && <p className="friend-chat__stale" role="status">Showing the last loaded messages. Reconnect to refresh.</p>}
      {loadState === "loading" && <p className="friend-chat__status" role="status">Loading your conversation…</p>}
      {loadState === "error" && <div className="friend-chat__status" role="alert">
        <p>This friend conversation could not load.</p>
        <button type="button" onClick={() => {
          updateLoadState("loading");
          void refresh().then(() => updateLoadState("ready"), () => updateLoadState("error"));
        }}>Try again</button>
      </div>}
      {loadState === "ready" && <>
        {cursor && <button type="button" className="friend-chat__older"
          disabled={loadingMore} onClick={() => void loadMore()}>
          {loadingMore ? "Loading…" : "Load older messages"}
        </button>}
        {messages.length === 0 && <p className="friend-chat__status">
          This is the start of your conversation. Say hello when you’re ready.
        </p>}
        <ol className="friend-chat__messages" aria-label={`Messages with ${friend.displayName}`}
          aria-live="off">
          {[...messages].reverse().map((message) => <li key={message.message_id}
            className={message.sent_by_me ? "friend-chat__message is-mine" : "friend-chat__message"}>
            <span>{message.sent_by_me ? "You" : friend.displayName}</span>
            <p>{message.body}</p>
            <time dateTime={message.sent_at}>{new Date(message.sent_at).toLocaleString()}</time>
          </li>)}
        </ol>
      </>}
    </main>
    {loadState === "ready" && <div className="friend-chat__bottom">
      {notice && <p className="friend-chat__notice" role="status">{notice}</p>}
      <form onSubmit={(event) => { event.preventDefault(); void send(pending); }}>
        <label className="visually-hidden" htmlFor="friend-chat-body">Message {friend.displayName}</label>
        <textarea id="friend-chat-body" value={body} maxLength={8000}
          aria-describedby="friend-chat-count"
          disabled={pending || busy} rows={2} placeholder="Write a message"
          onChange={(event) => {
            const value = event.target.value;
            if (Array.from(value).length > 4000) {
              setNotice("Messages can be up to 4,000 characters.");
              return;
            }
            setBody(value);
            try {
              if (value) window.sessionStorage.setItem(draftKey, value);
              else window.sessionStorage.removeItem(draftKey);
            } catch { /* Draft persistence is best effort. */ }
          }} />
        <span className="friend-chat__count" id="friend-chat-count" aria-live="off">{Array.from(body).length}/4,000</span>
        <button type="submit" disabled={busy || (!pending && !body.trim())}>
          {busy ? "Sending…" : pending ? "Retry same message" : "Send"}
        </button>
      </form>
    </div>}
  </div>;
}
