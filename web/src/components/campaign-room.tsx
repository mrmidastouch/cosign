"use client";

import { useCallback, useEffect, useId, useMemo, useRef, useState } from "react";
import type { KeyboardEvent } from "react";
import Link from "next/link";
import { ContentSafetyReport } from "@/components/support/content-safety-report";
import { useProductAnalytics } from "@/components/analytics/product-analytics-provider";
import styles from "./campaign-room.module.css";
import { CampaignRoomSendSession, type CampaignRoomAttempt } from "@/lib/campaign-room-send-session";
import {
  campaignRoomDraftKey, clearConfirmedCampaignRoomDraft, readCampaignRoomDraft, writeCampaignRoomDraft,
} from "@/lib/campaign-room-drafts";
import { createBrowserSupabaseClient } from "@/lib/supabase/browser";
import { AuthenticatedOwnerFence, type OwnerScopedRead } from "@/lib/authenticated-owner-fence";
import { runWithOwnerAccess } from "@/lib/supabase/owner-access";
import {
  listCampaignRoomPage, sendCampaignRoomMessage,
  type CampaignRoomChannel, type CampaignRoomContext, type CampaignRoomCursor,
} from "@/lib/supabase/campaign-room";
import { subscribeToCampaignRoomMessageChanges } from "@/lib/supabase/message-invalidations";
import { startVisibleOnlineRefreshPoll } from "@/lib/visible-online-refresh-poll";
import type { DealMessage } from "@/lib/supabase/deal-messages";
import { mergeDealMessageHistory } from "@/lib/deal-message-history";
import { withBoardReadTimeout } from "@/lib/creator-board-read-timeout";

type Tab = "brief" | CampaignRoomChannel;
type LoadState = "loading" | "ready" | "error";
type RoomEcho = {
  roomKey: string;
  attempt: CampaignRoomAttempt;
  status: "sending" | "not-confirmed" | "sent";
};
const tabLabels: { key: Tab; label: string }[] = [
  { key: "brief", label: "Brief" },
  { key: "announcement", label: "Announcements" },
  { key: "main", label: "Main chat" },
];

function roomErrorCode(cause: unknown) {
  return typeof cause === "object" && cause !== null && "code" in cause
    ? cause.code : null;
}

function roomError(cause: unknown, uncertain: boolean): string {
  const code = roomErrorCode(cause);
  if (code === "55000") return "This campaign room is read-only.";
  if (code === "42501") return "You don’t have permission to post in this channel.";
  if (code === "22023") return "Write a message of 1–4000 characters.";
  if (code === "23505") return "This message conflicts with a previous send.";
  return uncertain
    ? "We couldn’t confirm whether this message was sent."
    : "The message could not be sent.";
}

function tabId(prefix: string, key: Tab): string {
  return `${prefix}-tab-${key}`;
}

function panelId(prefix: string): string {
  return `${prefix}-panel`;
}

function formatDate(value: string): string {
  const date = new Date(value);
  return Number.isFinite(date.getTime())
    ? new Intl.DateTimeFormat(undefined, { dateStyle: "medium" }).format(date)
    : "Date unavailable";
}

function formatMessageDate(value: string): string {
  const date = new Date(value);
  return Number.isFinite(date.getTime())
    ? new Intl.DateTimeFormat(undefined, {
      dateStyle: "medium", timeStyle: "short",
    }).format(date)
    : "Time unavailable";
}

type CampaignRoomProps = {
  context: CampaignRoomContext; userId: string; backHref: string;
  backLabel?: string;
  brandName?: string; brandHandle?: string;
  canAnnounce?: boolean; readOnlyOverride?: boolean;
  reportsReady?: boolean;
  appearance?: "light" | "dark" | "system";
};

export function CampaignRoomView(props: CampaignRoomProps) {
  const client = useMemo(() => createBrowserSupabaseClient(), []);
  const ownerFence = useRef(new AuthenticatedOwnerFence());
  const [authOwner, setAuthOwner] = useState<string | null | undefined>(undefined);
  const [accessDenied, setAccessDenied] = useState(false);
  const onAccessDenied = useCallback(() => setAccessDenied(true), []);
  const expectedOwner = props.userId.toLowerCase();

  useEffect(() => {
    const { data: { subscription } } = client.auth.onAuthStateChange((_event, session) => {
      const owner = session?.user.id.toLowerCase() ?? null;
      if (!ownerFence.current.setOwner(owner)) return;
      setAuthOwner(owner);
      setAccessDenied(false);
    });
    return () => subscription.unsubscribe();
  }, [client]);

  if (authOwner !== expectedOwner || accessDenied) {
    return <div data-campaign-room className={`${styles.room} deal-chat deal-chat--${props.appearance ?? "system"}`}>
      <div className={styles.main}>
        <h1>Campaign room</h1>
        <p role="status">{authOwner === undefined ? "Checking room access…"
          : authOwner === null ? "Sign in to view this campaign room."
          : "You no longer have access to this room."}</p>
        {authOwner === null && <Link href="/auth?mode=signin">Sign in</Link>}
      </div>
    </div>;
  }

  return <CampaignRoomSession {...props} client={client} ownerFence={ownerFence.current}
    onAccessDenied={onAccessDenied}/>;
}

function CampaignRoomSession({ context, userId, backHref, backLabel, brandName, brandHandle,
  canAnnounce = true, readOnlyOverride = false, reportsReady = false, appearance = "system", client, ownerFence,
  onAccessDenied }: CampaignRoomProps & {
    client: ReturnType<typeof createBrowserSupabaseClient>;
    ownerFence: AuthenticatedOwnerFence;
    onAccessDenied: () => void;
  }) {
  const productAnalytics = useProductAnalytics();
  // Room routes are conversation entry points from Inbox and Deals. Open the
  // writable Main chat channel first so the composer is immediately available;
  // the campaign brief stays one tap away.
  const [tab, setTab] = useState<Tab>("main");
  const currentTab = useRef<Tab>("main");
  const [messages, setMessages] = useState<DealMessage[]>([]);
  const [cursor, setCursor] = useState<CampaignRoomCursor | null>(null);
  const [loadState, setLoadState] = useState<LoadState>("loading");
  const [loadingMore, setLoadingMore] = useState(false);
  const [historyReset, setHistoryReset] = useState(false);
  const [liveRefreshFailed, setLiveRefreshFailed] = useState(false);
  const [busy, setBusy] = useState(false);
  const sendLockRef = useRef<{ roomKey: string; token: symbol } | null>(null);
  const olderLockRef = useRef<{ roomKey: string; channel: CampaignRoomChannel; token: symbol } | null>(null);
  const [body, setBody] = useState("");
  const [limitNotice, setLimitNotice] = useState(false);
  const [notice, setNotice] = useState("");
  const [pending, setPending] = useState(false);
  const [echo, setEchoState] = useState<RoomEcho | null>(null);
  const [archived, setArchived] = useState(context.archived);
  const roomKey = `${userId.toLowerCase()}:${context.campaignId.toLowerCase()}`;
  const currentRoomKey = useRef(roomKey);
  const messagesRoomKey = useRef(roomKey);
  const messagesChannel = useRef<CampaignRoomChannel | null>(null);
  const messagesRef = useRef<DealMessage[]>([]);
  const echoRef = useRef<RoomEcho | null>(null);
  const cursorRef = useRef<CampaignRoomCursor | null>(null);
  const hasOlderHistory = useRef(false);
  const refreshGeneration = useRef(0);
  const roomRevoked = useRef(false);
  currentRoomKey.current = roomKey;
  const canApply = useCallback((read: OwnerScopedRead) =>
    !roomRevoked.current && ownerFence.isCurrent(read, userId), [ownerFence, userId]);
  const closeDeniedRoom = useCallback((cause: unknown) => {
    const code = roomErrorCode(cause);
    if (code !== "42501" && code !== "28000") return false;
    if (typeof cause === "object" && cause !== null && "message" in cause
        && cause.message === "announcement_permission_denied") return false;
    roomRevoked.current = true;
    onAccessDenied();
    return true;
  }, [onAccessDenied]);
  const setEcho = useCallback((next: RoomEcho | null) => {
    echoRef.current = next;
    setEchoState(next);
  }, []);
  const idPrefix = useId().replaceAll(":", "");
  const storageKey = `cosign:campaign-room:${canAnnounce ? "brand" : "creator"}:${userId}:${context.campaignId}`;
  const session = useMemo(() => new CampaignRoomSendSession(
    (attempt) => withBoardReadTimeout(runWithOwnerAccess(client, userId, (ownerClient) => sendCampaignRoomMessage(ownerClient, attempt))),
    async (campaignId, channel) => (await withBoardReadTimeout(runWithOwnerAccess(client, userId,
      (ownerClient) => listCampaignRoomPage(ownerClient, campaignId, channel)))).messages,
    () => crypto.randomUUID(),
    (attempt) => {
      if (attempt) window.sessionStorage.setItem(storageKey, JSON.stringify(attempt));
      else window.sessionStorage.removeItem(storageKey);
    },
  ), [client, storageKey, userId]);

  const readRoomDraft = useCallback((channel: CampaignRoomChannel): string => {
    try {
      return readCampaignRoomDraft(window.sessionStorage, campaignRoomDraftKey(storageKey, channel));
    } catch { /* Storage may be unavailable. */ }
    return "";
  }, [storageKey]);

  const clearSentDraft = useCallback(({ channel, body: sentBody }: CampaignRoomAttempt) => {
    try {
      clearConfirmedCampaignRoomDraft(window.sessionStorage, campaignRoomDraftKey(storageKey, channel), sentBody);
    } catch { /* Draft persistence is best effort. */ }
    if (currentTab.current === channel) {
      setBody((current) => current.trim() === sentBody ? "" : current);
      setLimitNotice(false);
    }
  }, [storageKey]);

  const reconcileEcho = useCallback((channel: CampaignRoomChannel, history: DealMessage[]) => {
    const currentEcho = echoRef.current;
    if (currentEcho?.roomKey !== roomKey
        || currentEcho.attempt.campaignId !== context.campaignId
        || currentEcho.attempt.channel !== channel
        || !history.some((message) => message.message_id === currentEcho.attempt.messageId
          && message.sent_by_me && message.body === currentEcho.attempt.body)) return;
    if (session.confirmFromHistory(context.campaignId, channel, history)) {
      clearSentDraft(currentEcho.attempt);
      setNotice("");
    }
    setPending(false);
    setEcho(null);
  }, [clearSentDraft, context.campaignId, roomKey, session, setEcho]);

  const refresh = useCallback(async (channel: CampaignRoomChannel): Promise<boolean> => {
    const ownerRead = ownerFence.begin(userId);
    if (!ownerRead || !canApply(ownerRead)) return false;
    const requestedRoomKey = roomKey;
    const requestedGeneration = ++refreshGeneration.current;
    let page;
    try {
      page = await withBoardReadTimeout(runWithOwnerAccess(client, userId,
        (ownerClient) => listCampaignRoomPage(ownerClient, context.campaignId, channel)));
    } catch (cause) {
      if (!canApply(ownerRead) || currentRoomKey.current !== requestedRoomKey || closeDeniedRoom(cause)) return false;
      throw cause;
    }
    if (!canApply(ownerRead) || currentRoomKey.current !== requestedRoomKey
        || currentTab.current !== channel
        || refreshGeneration.current !== requestedGeneration) return false;
    const sameHistory = messagesRoomKey.current === requestedRoomKey
      && messagesChannel.current === channel;
    const existing = sameHistory ? messagesRef.current : [];
    const existingIds = new Set(existing.map((message) => message.message_id));
    const historyGap = existing.length > 0
      && !page.messages.some((message) => existingIds.has(message.message_id));
    const merged = historyGap ? page.messages : mergeDealMessageHistory(existing, page.messages);
    if (historyGap) {
      olderLockRef.current = null;
      hasOlderHistory.current = false;
      setLoadingMore(false);
      setHistoryReset(Boolean(page.nextCursor));
    }
    reconcileEcho(channel, merged);
    const nextCursor = sameHistory && hasOlderHistory.current
      ? cursorRef.current : page.nextCursor;
    messagesRoomKey.current = requestedRoomKey;
    messagesChannel.current = channel;
    messagesRef.current = merged;
    cursorRef.current = nextCursor;
    setMessages(merged);
    setCursor(nextCursor);
    setLiveRefreshFailed(false);
    setLoadState("ready");
    return true;
  }, [canApply, client, closeDeniedRoom, context.campaignId, ownerFence, reconcileEcho, roomKey, userId]);

  useEffect(() => {
    currentTab.current = "main";
    setTab("main");
    messagesRoomKey.current = roomKey;
    messagesChannel.current = null;
    messagesRef.current = [];
    setEcho(null);
    cursorRef.current = null;
    hasOlderHistory.current = false;
    refreshGeneration.current++;
    setMessages([]);
    setCursor(null);
    setLoadState("loading");
    olderLockRef.current = null;
    setLoadingMore(false);
    setHistoryReset(false);
    setLiveRefreshFailed(false);
    setArchived(context.archived);
    setBody("");
    setLimitNotice(false);
    setBusy(false);
    setPending(false);
    setNotice("");
  }, [context.archived, roomKey, setEcho]);

  useEffect(() => {
    setBody(readRoomDraft("main"));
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
        setEcho({
          roomKey,
          attempt,
          status: "not-confirmed",
        });
        setNotice("A message needs its status checked.");
      }
    } catch {
      try { window.sessionStorage.removeItem(storageKey); } catch { /* Storage unavailable. */ }
    }
  }, [canAnnounce, context.campaignId, readRoomDraft, roomKey, session, setEcho, storageKey]);

  useEffect(() => {
    if (tab === "brief" || currentTab.current !== tab) return;
    let active = true;
    const channel = tab;
    messagesRoomKey.current = roomKey;
    messagesChannel.current = channel;
    messagesRef.current = [];
    cursorRef.current = null;
    hasOlderHistory.current = false;
    setMessages([]);
    setCursor(null);
    setHistoryReset(false);
    setLoadState("loading");
    const initialRefresh = refresh(channel);
    const initialRefreshGeneration = refreshGeneration.current;
    void initialRefresh.catch(() => {
      if (active && currentRoomKey.current === roomKey && currentTab.current === channel
          && refreshGeneration.current === initialRefreshGeneration) {
        setLoadState("error");
      }
    });
    return () => { active = false; };
  }, [refresh, roomKey, tab]);

  useEffect(() => {
    if (tab === "brief" || currentTab.current !== tab) return;
    let active = true;
    let timer: number | null = null;
    let refreshInFlight = false;
    let refreshQueued = false;
    const channel = tab;
    const refreshVisibleChannel = () => {
      if (!active || document.visibilityState !== "visible" || navigator.onLine === false) return;
      if (currentTab.current !== channel || timer !== null) return;
      timer = window.setTimeout(() => {
        timer = null;
        if (!active || document.visibilityState !== "visible"
            || navigator.onLine === false || currentTab.current !== channel) return;
        if (refreshInFlight) {
          refreshQueued = true;
          return;
        }
        refreshInFlight = true;
        void refresh(channel).catch(() => {
          if (!active || currentRoomKey.current !== roomKey
              || currentTab.current !== channel) return;
          setLiveRefreshFailed(true);
          setLoadState((current) => current === "loading" ? "error" : current);
        }).finally(() => {
          refreshInFlight = false;
          if (refreshQueued) {
            refreshQueued = false;
            refreshVisibleChannel();
          }
        });
      }, 160);
    };
    const onVisibilityChange = () => {
      if (document.visibilityState === "visible") refreshVisibleChannel();
    };
    const unsubscribe = subscribeToCampaignRoomMessageChanges(
      client, context.campaignId, channel,
      refreshVisibleChannel, refreshVisibleChannel, refreshVisibleChannel,
    );
    const stopFallbackPolling = startVisibleOnlineRefreshPoll(refreshVisibleChannel);
    window.addEventListener("focus", refreshVisibleChannel);
    window.addEventListener("pageshow", refreshVisibleChannel);
    window.addEventListener("online", refreshVisibleChannel);
    document.addEventListener("visibilitychange", onVisibilityChange);
    return () => {
      active = false;
      if (timer !== null) window.clearTimeout(timer);
      stopFallbackPolling();
      unsubscribe();
      window.removeEventListener("focus", refreshVisibleChannel);
      window.removeEventListener("pageshow", refreshVisibleChannel);
      window.removeEventListener("online", refreshVisibleChannel);
      document.removeEventListener("visibilitychange", onVisibilityChange);
    };
  }, [client, context.campaignId, refresh, roomKey, tab]);

  async function loadMore(channel: CampaignRoomChannel) {
    const ownerRead = ownerFence.begin(userId);
    if (!ownerRead || !canApply(ownerRead)) return;
    if (!cursor || loadingMore || (olderLockRef.current?.roomKey === roomKey
        && olderLockRef.current.channel === channel)) return;
    const token = Symbol("campaign-room-older-messages");
    olderLockRef.current = { roomKey, channel, token };
    setLoadingMore(true);
    try {
      const page = await withBoardReadTimeout(runWithOwnerAccess(client, userId,
        (ownerClient) => listCampaignRoomPage(ownerClient, context.campaignId, channel, { before: cursor })));
      if (olderLockRef.current?.token !== token || !canApply(ownerRead)
          || currentRoomKey.current !== roomKey || currentTab.current !== channel) return;
      const merged = mergeDealMessageHistory(messagesRef.current, page.messages);
      reconcileEcho(channel, merged);
      messagesRef.current = merged;
      hasOlderHistory.current = hasOlderHistory.current || page.messages.length > 0;
      cursorRef.current = page.nextCursor;
      setMessages(merged);
      setCursor(page.nextCursor);
      setHistoryReset(false);
      setNotice("");
    } catch (cause) {
      if (olderLockRef.current?.token !== token || !canApply(ownerRead)
          || currentRoomKey.current !== roomKey || closeDeniedRoom(cause)) return;
      if (currentTab.current === channel) setNotice("Older messages could not load. Try again.");
    } finally {
      if (olderLockRef.current?.token === token) {
        olderLockRef.current = null;
        if (canApply(ownerRead) && currentRoomKey.current === roomKey
            && currentTab.current === channel) setLoadingMore(false);
      }
    }
  }

  async function submit(channel: CampaignRoomChannel, retry: boolean) {
    // The send RPC performs the room/role authorization. A failed history
    // read should not prevent a participant from attempting to send.
    const submitRoomKey = roomKey;
    const ownerRead = ownerFence.begin(userId);
    if (!ownerRead || !canApply(ownerRead) || busy || sendLockRef.current?.roomKey === submitRoomKey) return;
    const sendToken = Symbol("campaign-room-message-send");
    // React state updates commit after this handler returns. Reserve the room
    // synchronously so a fast second submit cannot report the active send as
    // an uncertain retry while the first request is still in flight.
    sendLockRef.current = { roomKey: submitRoomKey, token: sendToken };
    let attempt: CampaignRoomAttempt | null = retry ? session.pendingAttempt : null;
    setBusy(true);
    setNotice("");
    try {
      if (retry) {
        if (attempt && currentRoomKey.current === submitRoomKey) {
          setEcho({ roomKey: submitRoomKey, attempt, status: "sending" });
        }
        await session.retryPending();
      } else {
        const sending = session.sendNew(context.campaignId, channel, body);
        attempt = session.pendingAttempt;
        if (attempt && currentRoomKey.current === submitRoomKey) {
          setEcho({ roomKey: submitRoomKey, attempt, status: "sending" });
        }
        await sending;
      }
      if (!canApply(ownerRead) || currentRoomKey.current !== submitRoomKey) return;
      if (retry) attempt = attempt ?? echoRef.current?.attempt ?? null;
      productAnalytics?.track("campaign_room_message_sent", attempt?.messageId);
      setPending(false);
      if (attempt) clearSentDraft(attempt);
      if (attempt) setEcho({ roomKey: submitRoomKey, attempt, status: "sent" });
      if (currentTab.current !== channel) return;
      try { await refresh(channel); }
      catch {
        if (canApply(ownerRead)) setNotice("Sent. It will appear here when the conversation refreshes.");
      }
    } catch (cause) {
      if (!canApply(ownerRead) || currentRoomKey.current !== submitRoomKey || closeDeniedRoom(cause)) return;
      const uncertain = session.pendingAttempt !== null;
      const failedAttempt = attempt;
      const alreadyVisible = failedAttempt !== null
        && messagesRoomKey.current === submitRoomKey
        && messagesChannel.current === channel
        && messagesRef.current.some((message) => message.message_id === failedAttempt.messageId
          && message.sent_by_me && message.body === failedAttempt.body);
      if (currentRoomKey.current === submitRoomKey) {
        if (alreadyVisible) {
          setPending(false);
          if (failedAttempt) clearSentDraft(failedAttempt);
          setNotice("");
          setEcho(null);
        } else {
          setPending(uncertain);
          setNotice(roomError(cause, uncertain));
        }
        if (!alreadyVisible && uncertain && session.pendingAttempt) {
          setEcho({ roomKey: submitRoomKey, attempt: session.pendingAttempt, status: "not-confirmed" });
        } else if (!alreadyVisible && attempt) {
          setEcho(null);
        }
      }
      if (!alreadyVisible && typeof cause === "object" && cause !== null && "code" in cause
          && cause.code === "55000") setArchived(true);
    } finally {
      if (sendLockRef.current?.token === sendToken) sendLockRef.current = null;
      if (canApply(ownerRead) && currentRoomKey.current === submitRoomKey) setBusy(false);
    }
  }

  function selectTab(next: Tab) {
    if (next === tab) return;
    setBody(next === "brief" ? "" : readRoomDraft(next));
    setLimitNotice(false);
    currentTab.current = next;
    olderLockRef.current = null;
    setLoadingMore(false);
    setHistoryReset(false);
    refreshGeneration.current++;
    setTab(next);
    setNotice("");
    setLiveRefreshFailed(false);
    if (next !== "brief") {
      messagesChannel.current = next;
      messagesRef.current = [];
      cursorRef.current = null;
      hasOlderHistory.current = false;
      setMessages([]);
      setCursor(null);
      setLoadState("loading");
    }
  }

  function moveTabFocus(event: KeyboardEvent<HTMLButtonElement>, current: Tab) {
    const index = tabLabels.findIndex(({ key }) => key === current);
    let nextIndex: number | null = null;
    if (event.key === "ArrowRight") nextIndex = (index + 1) % tabLabels.length;
    if (event.key === "ArrowLeft") nextIndex = (index - 1 + tabLabels.length) % tabLabels.length;
    if (event.key === "Home") nextIndex = 0;
    if (event.key === "End") nextIndex = tabLabels.length - 1;
    if (nextIndex === null) return;
    event.preventDefault();
    const next = tabLabels[nextIndex].key;
    selectTab(next);
    document.getElementById(tabId(idPrefix, next))?.focus();
  }

  function saveRoomDraft(channel: CampaignRoomChannel, draft: string): void {
    try {
      writeCampaignRoomDraft(
        window.sessionStorage, campaignRoomDraftKey(storageKey, channel), draft,
      );
    } catch { /* Draft persistence is best effort. */ }
  }

  const briefSections = ([
    ["Brief", context.brief],
    [context.campaignType === "meta_ads" ? "Campaign goal" : "Requirements", context.requirements],
    ["Deliverables", context.deliverablesSummary],
    ["Rights", context.rightsSummary],
    ["Account requirements", context.accountRequirements],
  ] as const).filter(([, value]) => value);
  const readOnly = archived || readOnlyOverride;
  const isCreatorRoom = !canAnnounce;
  const formatLabel = context.campaignType === "tiktok_shop" ? "TikTok Shop"
    : context.campaignType === "meta_ads" ? "Meta Ads" : "UGC";
  const visibleEcho = echo?.roomKey === roomKey
      && echo.attempt.campaignId === context.campaignId
      && echo.attempt.channel === tab
    ? echo : null;

  return <div data-campaign-room className={`${styles.room} deal-chat deal-chat--${appearance} brand-room brand-room--${appearance}`}>
    <header className={`deal-chat__header ${styles.header}`}>
      <Link href={backHref} aria-label={backLabel || "Back to conversations"}
        className={`${styles.backLink}${backLabel ? ` ${styles.backLinkLabelled}` : ""}`}>
        <svg viewBox="0 0 24 24" aria-hidden="true" focusable="false">
          <path d="m14.5 5-7 7 7 7M8 12h12" />
        </svg>
        {backLabel && <span>{backLabel}</span>}
      </Link>
      <div className={styles.headerTitle}>
        <strong>{context.title}</strong>
        <span>{archived ? "Archived campaign room" : readOnlyOverride
          ? "Read-only campaign room" : "Campaign room"}</span>
      </div>
    </header>
    <div className={`${styles.roomLayout}${isCreatorRoom
      ? ` ${styles.creatorLayout}${tab === "main" ? ` ${styles.withContext}` : ""}`
        + (tab === "announcement" ? ` ${styles.compactLayout}` : "") : ""}`}>
    <div className={`${styles.roomWorkspace}${isCreatorRoom
      ? ` ${styles.creatorWorkspace}${tab === "announcement" ? ` ${styles.compactWorkspace}` : ""}` : ""}`}>
    <main className={`deal-chat__main brand-room__main ${styles.main}`} aria-busy={tab !== "brief" && loadState === "loading"}>
      <nav className={`brand-room__tabs ${styles.tabs}`} role="tablist" aria-label="Campaign room sections">
        {tabLabels.map(({ key, label }) => <button key={key} id={tabId(idPrefix, key)}
          type="button" role="tab" aria-selected={tab === key}
          aria-controls={panelId(idPrefix)} tabIndex={tab === key ? 0 : -1}
          className={tab === key ? "is-selected" : ""}
          onClick={() => selectTab(key)}
          onKeyDown={(event) => moveTabFocus(event, key)}>{label}</button>)}
      </nav>
      {tab === "brief" ? <section id={panelId(idPrefix)} role="tabpanel" tabIndex={0}
        aria-labelledby={tabId(idPrefix, "brief")}
        className="brand-room__brief" aria-label="Campaign brief">
        <h1>{context.title}</h1>
        {context.dueAt && <p className={styles.dueDate}><strong>Due</strong>
          <time dateTime={context.dueAt}>{formatDate(context.dueAt)}</time></p>}
        {briefSections.map(([label, value]) =>
          <div key={label}><h2>{label}</h2><p>{value}</p></div>)}
        {briefSections.length === 0 && !context.dueAt && <p className={styles.briefEmpty}>
          Campaign details aren’t available.
        </p>}
      </section> : <>
        <section id={panelId(idPrefix)} role="tabpanel" tabIndex={0}
          aria-labelledby={tabId(idPrefix, tab)}
          className={`${styles.channelPanel}${tab === "announcement" && !canAnnounce
            ? ` ${styles.readOnlyChannel}` : ""}`}>
        <div className={styles.channelHeading}>
          <h1>{tab === "announcement" ? "Announcements" : "Main chat"}</h1>
        </div>
        {loadState === "loading" && <p className={`${styles.stateCard} ${styles.loading}`} role="status">
          <span className={styles.loadingMark} aria-hidden="true" />
          Loading messages
        </p>}
        {loadState === "error" && <div className={`${styles.stateCard} ${styles.error}`} role="alert">
          <h2>Messages aren’t available right now.</h2>
          <p>Try loading this channel again.</p>
          <button type="button" onClick={() => {
            setLoadState("loading");
            void refresh(tab).then((applied) => {
              if (applied) setLoadState("ready");
            }, () => setLoadState("error"));
          }}>Retry</button>
        </div>}
        {loadState !== "ready" && visibleEcho && <ol
          className={`deal-chat__messages ${styles.messages}`}
          aria-label={tab === "announcement" ? "Announcements" : "Main chat messages"}>
          <li className={`deal-chat__message is-mine deal-chat__message--local ${styles.optimisticMessage}`}>
            <span>You</span>
            <p>{visibleEcho.attempt.body}</p>
            <span className={styles.echoStatus} role="status" aria-live="polite">
              {visibleEcho.status === "sending" ? "Sending…"
                : visibleEcho.status === "not-confirmed" ? "Not confirmed" : "Sent"}
            </span>
          </li>
        </ol>}
        {loadState === "ready" && liveRefreshFailed && <p className={styles.stateCard} role="status">
          Messages couldn’t refresh. We’ll try again when you return to this room.
        </p>}
        {loadState === "ready" && <>
          {historyReset && cursor && <p className={styles.stateCard} role="status">
            New messages arrived. Load older messages to continue through the conversation.
          </p>}
          {cursor && <button type="button" className="deal-chat__older"
            disabled={loadingMore} aria-busy={loadingMore} onClick={() => void loadMore(tab)}>
            {loadingMore ? "Loading older messages…" : "Load older messages"}
          </button>}
          {messages.length === 0 && !visibleEcho && <p className={`${styles.stateCard} ${styles.empty}`} role="status">
            <strong>{tab === "announcement" ? "No announcements yet." : "No messages yet."}</strong>
          </p>}
          {tab === "announcement" && !canAnnounce && <p className={styles.channelPermission}>
            Only the Brand can post announcements.
          </p>}
          <ol className={`deal-chat__messages ${styles.messages}`} aria-label={tab === "announcement"
            ? "Announcements" : "Main chat messages"}>
            {[...messages].reverse().map((message) => <li key={message.message_id}
              className={message.sent_by_me ? "deal-chat__message is-mine" : "deal-chat__message"}>
              <span>{message.sent_by_me ? "You" : message.sender_role === "brand" ? "Brand" : "Creator"}</span>
              <p>{message.body}</p>
              <time dateTime={message.sent_at}>{formatMessageDate(message.sent_at)}</time>
              {reportsReady && !message.sent_by_me && <ContentSafetyReport userId={userId}
                target={{ kind: "campaign_message", id: message.message_id, contextId: context.campaignId }} />}
            </li>)}
            {visibleEcho && <li key={`local-${visibleEcho.attempt.messageId}`}
              className={`deal-chat__message is-mine deal-chat__message--local ${styles.optimisticMessage}`}>
              <span>You</span>
              <p>{visibleEcho.attempt.body}</p>
              <span className={styles.echoStatus} role="status" aria-live="polite">
                {visibleEcho.status === "sending" ? "Sending…"
                  : visibleEcho.status === "not-confirmed" ? "Not confirmed" : "Sent"}
              </span>
            </li>}
          </ol>
        </>}
        </section>
      </>}
    </main>
    {(tab !== "brief" || pending) && !(tab === "announcement" && !canAnnounce) && <div className="deal-chat__bottom">
      {notice && <p className="deal-chat__notice" role="alert">{notice}</p>}
      {pending ? <div className="brand-room__retry">
        <p className={styles.pendingStatus}>This message hasn’t been confirmed.</p>
        <details className={styles.pendingDetails}>
          <summary>Review message</summary>
          <p>{session.pendingAttempt?.body}</p>
        </details>
        <p className={styles.pendingHint}>Check its status and retry if needed.</p>
        <button type="button" disabled={busy} onClick={() => {
          const channel = session.pendingAttempt?.channel;
          if (channel) void submit(channel, true);
        }}>{busy ? "Checking…" : "Check and retry"}</button>
      </div> : archived || readOnlyOverride
        ? <p className="deal-chat__read-only">This campaign room is read-only.</p>
        : tab !== "brief" && <form aria-busy={busy}
          onSubmit={(event) => { event.preventDefault(); void submit(tab, false); }}>
          <label htmlFor="brand-room-body" className="visually-hidden">
            {tab === "announcement" ? "Announcement" : "Message"}
          </label>
          <div className={styles.composerField}>
            <textarea id="brand-room-body" value={body} rows={2}
              aria-describedby="brand-room-message-limit"
              disabled={busy} placeholder={tab === "announcement"
                ? "Write an announcement" : "Write a message"}
              onKeyDown={(event) => {
                if (event.key !== "Enter" || event.shiftKey || event.repeat
                    || event.nativeEvent.isComposing
                    || window.matchMedia("(pointer: coarse)").matches
                    || !body.trim()) return;
                event.preventDefault();
                void submit(tab, false);
              }}
              onChange={(event) => {
                const value = event.target.value;
                if (Array.from(value).length > 4000) {
                  setLimitNotice(true);
                  return;
                }
                setLimitNotice(false);
                setBody(value);
                saveRoomDraft(tab, value);
              }} />
            <span id="brand-room-message-limit" className={styles.characterCount} aria-live="off">
              {Array.from(body).length}/4,000
            </span>
          </div>
          <button type="submit" disabled={busy || !body.trim()}>
            {busy ? "Sending…" : "Send"}
          </button>
        </form>}
      {!pending && limitNotice && <p className="deal-chat__notice" role="status">That text wasn’t added. Messages can be up to 4,000 characters.</p>}
      {!pending && !archived && !readOnlyOverride && tab !== "brief"
          && !(tab === "announcement" && !canAnnounce) && <p
        className="deal-chat__keyboard-hint" aria-hidden="true">
        Enter to send · Shift+Enter for a new line
      </p>}
    </div>}
    </div>
    {isCreatorRoom && tab === "main" && <aside className={styles.contextAside} aria-label="Campaign context">
      <section className={styles.contextCard} aria-labelledby={`${idPrefix}-room-brief-title`}>
        <h2 id={`${idPrefix}-room-brief-title`}>Brief</h2>
        {(brandName || context.dueAt) && <div className={styles.contextMeta}>
          {brandName && <div><span>Brand</span><strong>{brandName}</strong>
            {brandHandle && <small>@{brandHandle}</small>}</div>}
          <div><span>Format</span><strong>{formatLabel}</strong></div>
          {context.dueAt && <div><span>Due</span><strong>{formatDate(context.dueAt)}</strong></div>}
        </div>}
        {context.brief && <div className={styles.contextSection}>
          <h3>Overview</h3><p>{context.brief}</p>
        </div>}
        {briefSections.filter(([label]) => label !== "Brief").map(([label, value]) => <div className={styles.contextSection} key={label}>
          <h3>{label}</h3><p>{value}</p>
        </div>)}
        {briefSections.length === 0 && !context.dueAt && <p className={styles.contextEmpty}>
          Campaign details aren’t available.
        </p>}
      </section>
      <button type="button" className={`${styles.contextCard} ${styles.announcementLink}`}
        onClick={() => {
          selectTab("announcement");
          document.getElementById(tabId(idPrefix, "announcement"))?.focus();
        }}>
        Announcements <span aria-hidden="true">→</span>
      </button>
    </aside>}
    </div>
  </div>;
}
