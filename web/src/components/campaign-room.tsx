"use client";

import { useCallback, useEffect, useMemo, useRef, useState } from "react";
import Link from "next/link";
import { CampaignRoomSendSession } from "@/lib/campaign-room-send-session";
import { createBrowserSupabaseClient } from "@/lib/supabase/browser";
import {
  listCampaignRoomPage, sendCampaignRoomMessage,
  type CampaignRoomChannel, type CampaignRoomContext, type CampaignRoomCursor,
} from "@/lib/supabase/campaign-room";
import type { DealMessage } from "@/lib/supabase/deal-messages";

type Tab = "brief" | CampaignRoomChannel;
type LoadState = "loading" | "ready" | "error";
const tabLabels: { key: Tab; label: string }[] = [
  { key: "brief", label: "Brief" },
  { key: "announcement", label: "Announcements" },
  { key: "main", label: "Main chat" },
];

function roomError(cause: unknown, uncertain: boolean): string {
  const code = typeof cause === "object" && cause !== null && "code" in cause
    ? cause.code : null;
  if (code === "55000") return "This campaign room is read-only.";
  if (code === "42501" || code === "28000") return "You no longer have access to this room.";
  if (code === "22023") return "Write a message of 1–4000 characters.";
  if (code === "23505") return "This message conflicts with a previous send.";
  return uncertain
    ? "The send result is uncertain. Retry the same message to confirm it."
    : "The message could not be sent.";
}

export function CampaignRoomView({ context, userId, backHref,
  canAnnounce = true, readOnlyOverride = false, appearance = "system" }: {
  context: CampaignRoomContext; userId: string; backHref: string;
  canAnnounce?: boolean; readOnlyOverride?: boolean;
  appearance?: "light" | "dark" | "system";
}) {
  const client = useMemo(() => createBrowserSupabaseClient(), []);
  const [tab, setTab] = useState<Tab>("brief");
  const currentTab = useRef<Tab>("brief");
  const [messages, setMessages] = useState<DealMessage[]>([]);
  const [cursor, setCursor] = useState<CampaignRoomCursor | null>(null);
  const [loadState, setLoadState] = useState<LoadState>("loading");
  const [loadingMore, setLoadingMore] = useState(false);
  const [busy, setBusy] = useState(false);
  const [body, setBody] = useState("");
  const [notice, setNotice] = useState("");
  const [pending, setPending] = useState(false);
  const [archived, setArchived] = useState(context.archived);
  const storageKey = `cosign:campaign-room:${canAnnounce ? "brand" : "creator"}:${userId}:${context.campaignId}`;
  const session = useMemo(() => new CampaignRoomSendSession(
    (attempt) => sendCampaignRoomMessage(client, attempt),
    async (campaignId, channel) => (
      await listCampaignRoomPage(client, campaignId, channel)
    ).messages,
    () => crypto.randomUUID(),
    (attempt) => {
      if (attempt) window.sessionStorage.setItem(storageKey, JSON.stringify(attempt));
      else window.sessionStorage.removeItem(storageKey);
    },
  ), [client, storageKey]);

  const refresh = useCallback(async (channel: CampaignRoomChannel) => {
    const page = await listCampaignRoomPage(client, context.campaignId, channel);
    if (currentTab.current === channel) {
      setMessages(page.messages);
      setCursor(page.nextCursor);
    }
  }, [client, context.campaignId]);

  useEffect(() => {
    try {
      const saved = window.sessionStorage.getItem(storageKey);
      if (saved) {
        const attempt = JSON.parse(saved);
        if (attempt.campaignId !== context.campaignId
            || (!canAnnounce && attempt.channel === "announcement")) {
          throw new Error("Wrong room or channel.");
        }
        session.restorePending(attempt);
        setPending(true);
        setNotice("An unconfirmed message is ready to retry with its original ID.");
      }
    } catch {
      try { window.sessionStorage.removeItem(storageKey); } catch { /* Storage unavailable. */ }
    }
  }, [canAnnounce, context.campaignId, session, storageKey]);

  useEffect(() => {
    if (tab === "brief") return;
    let active = true;
    const channel = tab;
    listCampaignRoomPage(client, context.campaignId, channel).then((page) => {
      if (!active) return;
      setMessages(page.messages);
      setCursor(page.nextCursor);
      setLoadState("ready");
    }, () => { if (active) setLoadState("error"); });
    return () => { active = false; };
  }, [client, context.campaignId, tab]);

  async function loadMore(channel: CampaignRoomChannel) {
    if (!cursor || loadingMore) return;
    setLoadingMore(true);
    try {
      const page = await listCampaignRoomPage(client, context.campaignId, channel, { before: cursor });
      if (currentTab.current !== channel) return;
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

  async function submit(channel: CampaignRoomChannel, retry: boolean) {
    if (busy) return;
    setBusy(true);
    setNotice("");
    try {
      if (retry) await session.retryPending();
      else await session.sendNew(context.campaignId, channel, body);
      setPending(false);
      setBody("");
      try { await refresh(channel); }
      catch { setNotice("Message sent. Reload this channel to see the latest history."); }
    } catch (cause) {
      const uncertain = session.pendingAttempt !== null;
      setPending(uncertain);
      setNotice(roomError(cause, uncertain));
      if (typeof cause === "object" && cause !== null && "code" in cause
          && cause.code === "55000") setArchived(true);
    } finally { setBusy(false); }
  }

  return <div className={`deal-chat deal-chat--${appearance} brand-room brand-room--${appearance}`}>
    <header className="deal-chat__header">
      <Link href={backHref} aria-label="Back to conversations">‹</Link>
      <div><strong>{context.title}</strong>
        <span>{archived ? "Archived campaign room" : "Campaign room"}</span>
      </div>
    </header>
    <main className="deal-chat__main brand-room__main">
      <nav className="brand-room__tabs" aria-label="Campaign room sections">
        {tabLabels.map(({ key, label }) => <button key={key} type="button"
          className={tab === key ? "is-selected" : ""}
          aria-current={tab === key ? "page" : undefined}
          onClick={() => {
            currentTab.current = key;
            setTab(key);
            setNotice("");
            if (key !== "brief") setLoadState("loading");
          }}>{label}</button>)}
      </nav>
      {tab === "brief" ? <section className="brand-room__brief" aria-label="Campaign brief">
        <h1>{context.title}</h1>
        {context.dueAt && <p><strong>Due:</strong> {new Date(context.dueAt).toLocaleDateString()}</p>}
        {([
          ["Brief", context.brief],
          ["Requirements", context.requirements],
          ["Deliverables", context.deliverablesSummary],
          ["Rights", context.rightsSummary],
          ["Account requirements", context.accountRequirements],
        ] as const).filter(([, value]) => value).map(([label, value]) =>
          <div key={label}><h2>{label}</h2><p>{value}</p></div>)}
        <p className="brand-room__hint">Private 1:1 conversations for accepted deals are in <Link href={backHref}>
          {canAnnounce ? "Inbox" : "My deals"}
        </Link>.</p>
      </section> : <>
        <p className="brand-room__channel-note">{tab === "announcement"
          ? "Updates from the Brand to everyone in this campaign."
          : "Shared conversation with accepted Creators in this campaign."}</p>
        {loadState === "loading" && <p className="deal-chat__status">Loading messages…</p>}
        {loadState === "error" && <div className="deal-chat__status" role="alert">
          <p>This channel could not load.</p>
          <button type="button" onClick={() => {
            setLoadState("loading");
            void refresh(tab).then(() => setLoadState("ready"), () => setLoadState("error"));
          }}>Try again</button>
        </div>}
        {loadState === "ready" && <>
          {cursor && <button type="button" className="deal-chat__older"
            disabled={loadingMore} onClick={() => void loadMore(tab)}>
            {loadingMore ? "Loading…" : "Load older messages"}
          </button>}
          {messages.length === 0 && <p className="deal-chat__status">
            {tab === "announcement" ? "No announcements yet." : "No messages yet."}
          </p>}
          <ol className="deal-chat__messages" aria-label={tab === "announcement"
            ? "Announcements" : "Main chat messages"}>
            {[...messages].reverse().map((message) => <li key={message.message_id}
              className={message.sent_by_me ? "deal-chat__message is-mine" : "deal-chat__message"}>
              <span>{message.sent_by_me ? "You" : message.sender_role === "brand" ? "Brand" : "Creator"}</span>
              <p>{message.body}</p>
              <time dateTime={message.sent_at}>{new Date(message.sent_at).toLocaleString()}</time>
            </li>)}
          </ol>
        </>}
      </>}
    </main>
    {(tab !== "brief" || pending) && <div className="deal-chat__bottom">
      {notice && <p className="deal-chat__notice" role="alert">{notice}</p>}
      {pending ? <div className="brand-room__retry">
        <p>Unconfirmed {session.pendingAttempt?.channel === "announcement"
          ? "announcement" : "Main chat message"}: “{session.pendingAttempt?.body}”</p>
        <button type="button" disabled={busy} onClick={() => {
          const channel = session.pendingAttempt?.channel;
          if (channel) void submit(channel, true);
        }}>{busy ? "Checking…" : "Retry same message"}</button>
      </div> : archived || readOnlyOverride
        ? <p className="deal-chat__read-only">This campaign room is read-only.</p>
        : tab === "announcement" && !canAnnounce
          ? <p className="deal-chat__read-only">Only the Brand can post announcements.</p>
        : tab !== "brief" && loadState === "ready" && <form
          onSubmit={(event) => { event.preventDefault(); void submit(tab, false); }}>
          <label htmlFor="brand-room-body" className="visually-hidden">
            {tab === "announcement" ? "Announcement" : "Message"}
          </label>
          <textarea id="brand-room-body" value={body} maxLength={4000} rows={2}
            disabled={busy} placeholder={tab === "announcement"
              ? "Write an announcement" : "Write a message"}
            onChange={(event) => setBody(event.target.value)} />
          <button type="submit" disabled={busy || !body.trim()}>
            {busy ? "Sending…" : "Send"}
          </button>
        </form>}
    </div>}
  </div>;
}
