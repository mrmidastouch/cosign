"use client";

import Link from "next/link";
import { ContentSafetyReport } from "@/components/support/content-safety-report";
import { useCallback, useEffect, useLayoutEffect, useMemo, useRef, useState } from "react";
import { CreatorFriendMessageSession, type CreatorFriendMessageAttempt } from "@/lib/creator-friend-message-session";
import { mergeFriendMessageHistory } from "@/lib/creator-friend-message-history";
import { AuthenticatedOwnerFence, type OwnerScopedRead } from "@/lib/authenticated-owner-fence";
import {
  confirmCreatorFriendMessage, getCreatorFriendMessageNotice,
  listCreatorFriendMessagePage, sendCreatorFriendMessage,
  type CreatorFriendMessage, type CreatorFriendMessageCursor, type CreatorFriendMessageNotice,
} from "@/lib/supabase/creator-friend-messages";
import { subscribeToMyNotificationChanges } from "@/lib/supabase/in-app-notifications";
import { createBrowserSupabaseClient } from "@/lib/supabase/browser";
import { runWithOwnerAccess } from "@/lib/supabase/owner-access";
import { withBoardReadTimeout } from "@/lib/creator-board-read-timeout";

type LoadState = "loading" | "ready" | "error" | "unavailable";
type FriendHeader = {
  profileId: string;
  handle: string;
  displayName: string;
  portraitUrl: string | null;
};

type MessagePreview = {
  messageId: string | null;
  body: string;
  status: "sending" | "sent" | "unconfirmed";
};

function errorCode(cause: unknown) {
  return typeof cause === "object" && cause !== null && "code" in cause
    ? cause.code : null;
}

function isAccessDenied(cause: unknown): boolean {
  const code = errorCode(cause);
  return code === "42501" || code === "28000";
}

function messageFailure(cause: unknown, uncertain: boolean): string {
  const code = errorCode(cause);
  if (code === "54000") return "You’ve sent several messages recently. Wait a moment, then try again.";
  if (code === "22023") return "Write a message of 1–4,000 characters.";
  if (code === "23505") return "This message conflicts with a previous send.";
  return uncertain
    ? "The send result is uncertain. Retry the same message to confirm it."
    : "The message could not be sent. Your draft is still here.";
}

const conversationReadFailure = "Messages could not load. Check your connection and try again.";
// Finish a stalled read before the 15-second reconciliation poll starts another.
const friendReadTimeoutMs = 10000;

export function CreatorFriendConversation({
  threadId, userId, friend, reportsReady = false, messageNotice = null,
}: {
  threadId: string; userId: string; friend: FriendHeader; reportsReady?: boolean;
  messageNotice?: { notificationId: string; messageId: string } | null;
}) {
  const client = useMemo(() => createBrowserSupabaseClient(), []);
  const expectedOwnerId = userId.toLowerCase();
  const noticeKey = messageNotice
    ? `${messageNotice.notificationId.toLowerCase()}:${messageNotice.messageId.toLowerCase()}` : null;
  const ownerFence = useRef(new AuthenticatedOwnerFence());
  const [authSessionOwnerId, setAuthSessionOwnerId] = useState<string | null | undefined>(undefined);
  const authMatchesOwner = authSessionOwnerId?.toLowerCase() === expectedOwnerId;
  const storageKey = `cosign:creator-friend-message:${userId}:${threadId}`;
  const draftKey = storageKey + ":draft";
  const session = useMemo(() => new CreatorFriendMessageSession(
    (attempt) => withBoardReadTimeout(runWithOwnerAccess(client, userId,
      (ownerClient) => sendCreatorFriendMessage(ownerClient, attempt)), friendReadTimeoutMs),
    (attempt) => withBoardReadTimeout(runWithOwnerAccess(client, userId,
      (ownerClient) => confirmCreatorFriendMessage(ownerClient, attempt)), friendReadTimeoutMs),
    () => crypto.randomUUID(),
    (attempt) => {
      if (attempt) window.sessionStorage.setItem(storageKey, JSON.stringify(attempt));
      else window.sessionStorage.removeItem(storageKey);
    },
  ), [client, storageKey, userId]);
  const [messages, setMessages] = useState<CreatorFriendMessage[]>([]);
  const [cursor, setCursor] = useState<CreatorFriendMessageCursor | null>(null);
  const [loadState, setLoadState] = useState<LoadState>("loading");
  const [loadingMore, setLoadingMore] = useState(false);
  const [historyReset, setHistoryReset] = useState(false);
  const [refreshing, setRefreshing] = useState(false);
  const [busy, setBusy] = useState(false);
  const [body, setBody] = useState("");
  const [limitNotice, setLimitNotice] = useState(false);
  const [messagePreview, setMessagePreview] = useState<MessagePreview | null>(null);
  const [notice, setNotice] = useState("");
  const [linkedNoticeMessage, setLinkedNoticeMessage] = useState<CreatorFriendMessageNotice | null>(null);
  const [linkedNoticeState, setLinkedNoticeState] = useState<"idle" | "loading" | "ready" | "unavailable" | "error">("idle");
  const [linkedNoticeRetry, setLinkedNoticeRetry] = useState(0);
  const [pending, setPending] = useState(false);
  const [stale, setStale] = useState(false);
  const [announcement, setAnnouncement] = useState("");
  const [unseenMessages, setUnseenMessages] = useState(0);
  const mainRef = useRef<HTMLElement>(null);
  const nearLatestRef = useRef(true);
  const positionedHistoryRef = useRef(false);
  const olderScrollRef = useRef<{ height: number; top: number } | null>(null);
  const linkedNoticeMessageRef = useRef<HTMLLIElement>(null);
  const activeNoticeKeyRef = useRef(noticeKey);
  activeNoticeKeyRef.current = noticeKey;
  const initializedNoticeKeyRef = useRef(noticeKey);
  const requestedNoticeKeyRef = useRef<string | null>(null);
  const noticeGenerationRef = useRef(0);
  const focusedNoticeKeyRef = useRef<string | null>(null);
  const messagesRef = useRef<CreatorFriendMessage[]>([]);
  const conversationKey = `${userId.toLowerCase()}:${threadId.toLowerCase()}:${friend.profileId.toLowerCase()}`;
  const activeConversationKeyRef = useRef(conversationKey);
  activeConversationKeyRef.current = conversationKey;
  const loadStateRef = useRef<LoadState>("loading");
  const hasLoadedOlderRef = useRef(false);
  const receivedDuringVisitRef = useRef(0);
  const sendLockRef = useRef<{ conversationKey: string; token: symbol } | null>(null);
  const olderLockRef = useRef<{ conversationKey: string; token: symbol } | null>(null);
  const refreshGenerationRef = useRef(0);
  const updateLoadState = useCallback((next: LoadState) => {
    loadStateRef.current = next;
    setLoadState(next);
  }, []);
  const canUpdateConversation = useCallback((ownerRead: OwnerScopedRead) =>
    loadStateRef.current !== "unavailable"
    && activeConversationKeyRef.current === conversationKey
    && ownerFence.current.isCurrent(ownerRead, expectedOwnerId), [conversationKey, expectedOwnerId]);
  const revokeConversationAccess = useCallback(() => {
    // Close this mounted thread before an in-flight read or send can restore it.
    updateLoadState("unavailable");
    messagesRef.current = [];
    setMessages([]);
    setCursor(null);
    setBody("");
    setLimitNotice(false);
    setMessagePreview(null);
    setPending(false);
    setAnnouncement("");
    setUnseenMessages(0);
    setHistoryReset(false);
  }, [updateLoadState]);

  useEffect(() => {
    const { data: { subscription } } = client.auth.onAuthStateChange((_event, session) => {
      const nextOwnerId = session?.user.id ?? null;
      const changed = ownerFence.current.setOwner(nextOwnerId);
      setAuthSessionOwnerId(nextOwnerId);
      if (!changed || loadStateRef.current === "unavailable") return;

      // This route can stay mounted while the signed-in account changes.
      // Clear the prior owner's friend details and transcript immediately;
      // every private read/send below is also pinned to the route owner's token.
      messagesRef.current = [];
      setMessages([]);
      setCursor(null);
      setBody("");
      setLimitNotice(false);
      setMessagePreview(null);
      setPending(false);
      setBusy(false);
      setNotice("");
      setStale(false);
      setLoadingMore(false);
      setHistoryReset(false);
      olderLockRef.current = null;
      setRefreshing(false);
      setAnnouncement("");
      setUnseenMessages(0);
      setLinkedNoticeMessage(null);
      setLinkedNoticeState("idle");
      requestedNoticeKeyRef.current = null;
      noticeGenerationRef.current += 1;
      focusedNoticeKeyRef.current = null;
      receivedDuringVisitRef.current = 0;
      hasLoadedOlderRef.current = false;
      updateLoadState(nextOwnerId?.toLowerCase() === expectedOwnerId ? "loading" : "error");
    });
    return () => subscription.unsubscribe();
  }, [client, expectedOwnerId, updateLoadState]);

  const refresh = useCallback(async () => {
    const ownerRead = ownerFence.current.begin(expectedOwnerId);
    if (!ownerRead || !canUpdateConversation(ownerRead)) return null;
    const refreshGeneration = ++refreshGenerationRef.current;
    let page;
    try {
      page = await withBoardReadTimeout(runWithOwnerAccess(client, userId,
        (ownerClient) => listCreatorFriendMessagePage(ownerClient, threadId, { limit: 30 })), friendReadTimeoutMs);
    } catch (cause) {
      if (!canUpdateConversation(ownerRead) || refreshGeneration !== refreshGenerationRef.current) return null;
      if (!isAccessDenied(cause)) throw cause;
      revokeConversationAccess();
      return null;
    }
    if (!canUpdateConversation(ownerRead) || refreshGeneration !== refreshGenerationRef.current) return null;
    const previous = messagesRef.current;
    const known = new Set(previous.map((message) => message.message_id));
    const incoming = page.messages.filter((message) =>
      !message.sent_by_me && !known.has(message.message_id));
    if (loadStateRef.current === "ready" && incoming.length > 0) {
      receivedDuringVisitRef.current += incoming.length;
      if (!nearLatestRef.current) setUnseenMessages((count) => count + incoming.length);
      setAnnouncement(
        `${incoming.length} new message${incoming.length === 1 ? "" : "s"} from ${friend.displayName}. ` +
        `${receivedDuringVisitRef.current} received since opening this chat.`,
      );
    }
    const overlaps = page.messages.some((message) => known.has(message.message_id));
    const historyGap = previous.length > 0 && !overlaps;
    const merged = historyGap ? page.messages : mergeFriendMessageHistory(page.messages, previous);
    if (historyGap) {
      // The new head no longer touches loaded history. Restart paging from it
      // rather than presenting a discontinuous conversation or an old cursor.
      olderLockRef.current = null;
      olderScrollRef.current = null;
      hasLoadedOlderRef.current = false;
      setLoadingMore(false);
      setHistoryReset(Boolean(page.nextCursor));
    }
    messagesRef.current = merged;
    setMessages(merged);
    setMessagePreview((current) => current?.messageId
      && merged.some((message) => message.message_id === current.messageId)
      ? null : current);
    if (!hasLoadedOlderRef.current) setCursor(page.nextCursor);
    setStale(false);
    updateLoadState("ready");
    return page;
  }, [canUpdateConversation, client, expectedOwnerId, friend.displayName,
    revokeConversationAccess, threadId, updateLoadState, userId]);

  useEffect(() => {
    if (!authMatchesOwner || loadStateRef.current === "unavailable") return;
    let active = true;
    messagesRef.current = [];
    updateLoadState("loading");
    hasLoadedOlderRef.current = false;
    nearLatestRef.current = true;
    positionedHistoryRef.current = false;
    olderScrollRef.current = null;
    receivedDuringVisitRef.current = 0;
    setMessages([]);
    setCursor(null);
    setBody("");
    setLimitNotice(false);
    setMessagePreview(null);
    setPending(false);
    setBusy(false);
    setNotice("");
    setStale(false);
    setLoadingMore(false);
    setHistoryReset(false);
    olderLockRef.current = null;
    setRefreshing(false);
    setAnnouncement("");
    setUnseenMessages(0);
    try {
      const saved = window.sessionStorage.getItem(storageKey);
      if (saved) {
        const attempt = JSON.parse(saved) as CreatorFriendMessageAttempt;
        if (attempt.threadId !== threadId || attempt.profileId !== friend.profileId) {
          throw new Error("Wrong conversation.");
        }
        session.restorePending(attempt);
        setBody(attempt.body);
        setMessagePreview({ messageId: attempt.messageId, body: attempt.body, status: "unconfirmed" });
        setPending(true);
        setNotice("An unconfirmed message is saved with its original ID. Retry to check its status.");
      } else {
        const draft = window.sessionStorage.getItem(draftKey);
        if (draft && Array.from(draft).length <= 4000) setBody(draft);
      }
    } catch {
      try { window.sessionStorage.removeItem(storageKey); } catch { /* Storage may be unavailable. */ }
    }
    void refresh().catch(() => {
      if (active && loadStateRef.current !== "unavailable") updateLoadState("error");
    });
    return () => { active = false; };
  }, [authMatchesOwner, draftKey, friend.profileId, refresh, session, storageKey, threadId, updateLoadState]);

  useLayoutEffect(() => {
    const transcript = mainRef.current;
    if (!transcript || loadState !== "ready") return;
    const olderScroll = olderScrollRef.current;
    if (olderScroll) {
      olderScrollRef.current = null;
      transcript.scrollTop = olderScroll.top + transcript.scrollHeight - olderScroll.height;
    } else if (!messageNotice && (!positionedHistoryRef.current || nearLatestRef.current)) {
      transcript.scrollTop = transcript.scrollHeight;
    }
    positionedHistoryRef.current = true;
  }, [loadState, messageNotice, messages]);

  useEffect(() => {
    if (initializedNoticeKeyRef.current === noticeKey) return;
    initializedNoticeKeyRef.current = noticeKey;
    requestedNoticeKeyRef.current = null;
    noticeGenerationRef.current += 1;
    focusedNoticeKeyRef.current = null;
    setLinkedNoticeMessage(null);
    setLinkedNoticeState("idle");
  }, [noticeKey]);

  useEffect(() => {
    if (!messageNotice || !noticeKey || !authMatchesOwner || loadState !== "ready") return;
    const requestKey = `${noticeKey}:${linkedNoticeRetry}`;
    if (requestedNoticeKeyRef.current === requestKey) return;
    const ownerRead = ownerFence.current.begin(expectedOwnerId);
    if (!ownerRead) return;
    requestedNoticeKeyRef.current = requestKey;
    const generation = ++noticeGenerationRef.current;
    const isCurrent = () => generation === noticeGenerationRef.current
      && activeNoticeKeyRef.current === noticeKey
      && canUpdateConversation(ownerRead);
    setLinkedNoticeState("loading");
    void withBoardReadTimeout(runWithOwnerAccess(client, userId, (ownerClient) => getCreatorFriendMessageNotice(ownerClient, {
      notificationId: messageNotice.notificationId,
      profileId: friend.profileId,
      messageId: messageNotice.messageId,
    })), friendReadTimeoutMs).then((result) => {
      if (!isCurrent()) return;
      if (!result) {
        setLinkedNoticeMessage(null);
        setLinkedNoticeState("unavailable");
        return;
      }
      setLinkedNoticeMessage(result);
      setLinkedNoticeState("ready");
    }).catch(() => {
      if (!isCurrent()) return;
      setLinkedNoticeMessage(null);
      setLinkedNoticeState("error");
    });
  }, [authMatchesOwner, canUpdateConversation, client, expectedOwnerId, friend.profileId,
    linkedNoticeRetry, loadState, messageNotice, noticeKey, userId]);

  // Effects reset the old lookup after a URL change. Hide its result during
  // the render before that reset, without remounting an in-flight send.
  const currentNotice = initializedNoticeKeyRef.current === noticeKey;
  const visibleLinkedNoticeMessage = currentNotice ? linkedNoticeMessage : null;

  useEffect(() => {
    if (!noticeKey || linkedNoticeState !== "ready" || !visibleLinkedNoticeMessage
        || focusedNoticeKeyRef.current === noticeKey) return;
    const target = linkedNoticeMessageRef.current;
    const transcript = mainRef.current;
    if (!target || !transcript) return;
    focusedNoticeKeyRef.current = noticeKey;
    const targetRect = target.getBoundingClientRect();
    const transcriptRect = transcript.getBoundingClientRect();
    transcript.scrollTo({
      top: transcript.scrollTop + targetRect.top - transcriptRect.top
        - (transcript.clientHeight - targetRect.height) / 2,
      behavior: window.matchMedia("(prefers-reduced-motion: reduce)").matches ? "auto" : "smooth",
    });
    target.focus({ preventScroll: true });
  }, [visibleLinkedNoticeMessage, linkedNoticeState, messages, noticeKey]);

  const conversationUnavailable = loadState === "unavailable";
  useEffect(() => {
    if (!authMatchesOwner || conversationUnavailable) return;
    let active = true;
    let debounceTimer: number | null = null;
    const refreshVisibleThread = () => {
      if (!active || document.visibilityState !== "visible"
          || navigator.onLine === false || debounceTimer !== null) return;
      debounceTimer = window.setTimeout(() => {
        debounceTimer = null;
        void refresh().catch(() => {
          if (!active) return;
          if (loadStateRef.current === "loading") updateLoadState("error");
          else setStale(true);
        });
      }, 140);
    };
    const onVisibilityChange = () => {
      if (document.visibilityState === "visible") refreshVisibleThread();
    };
    const unsubscribe = subscribeToMyNotificationChanges(
      client, userId, refreshVisibleThread, refreshVisibleThread,
      refreshVisibleThread, refreshVisibleThread,
    );
    // Keep a low-frequency recovery path for reconnects or missed broadcasts.
    const fallbackTimer = window.setInterval(() => {
      if (document.visibilityState === "visible" && document.hasFocus() !== false
          && navigator.onLine !== false) {
        refreshVisibleThread();
      }
    }, 15000);
    document.addEventListener("visibilitychange", onVisibilityChange);
    window.addEventListener("focus", refreshVisibleThread);
    window.addEventListener("pageshow", refreshVisibleThread);
    window.addEventListener("online", refreshVisibleThread);
    return () => {
      active = false;
      if (debounceTimer !== null) window.clearTimeout(debounceTimer);
      window.clearInterval(fallbackTimer);
      unsubscribe();
      document.removeEventListener("visibilitychange", onVisibilityChange);
      window.removeEventListener("focus", refreshVisibleThread);
      window.removeEventListener("pageshow", refreshVisibleThread);
      window.removeEventListener("online", refreshVisibleThread);
    };
  }, [authMatchesOwner, client, conversationUnavailable, refresh, updateLoadState, userId]);

  useEffect(() => {
    if (!messagePreview) return;
    const transcript = mainRef.current;
    if (!transcript) return;
    transcript.scrollTo({
      top: transcript.scrollHeight,
      behavior: window.matchMedia("(prefers-reduced-motion: reduce)").matches ? "auto" : "smooth",
    });
  }, [messagePreview]);

  async function loadMore() {
    const ownerRead = ownerFence.current.begin(expectedOwnerId);
    if (!ownerRead || !canUpdateConversation(ownerRead) || !cursor || loadingMore
        || olderLockRef.current?.conversationKey === conversationKey) return;
    const token = Symbol("creator-friend-older-messages");
    olderLockRef.current = { conversationKey, token };
    setLoadingMore(true);
    try {
      const page = await withBoardReadTimeout(runWithOwnerAccess(client, userId,
        (ownerClient) => listCreatorFriendMessagePage(ownerClient, threadId, {
          before: cursor, limit: 30,
        })), friendReadTimeoutMs);
      if (olderLockRef.current?.token !== token || !canUpdateConversation(ownerRead)) return;
      const merged = mergeFriendMessageHistory(messagesRef.current, page.messages);
      if (mainRef.current) {
        olderScrollRef.current = { height: mainRef.current.scrollHeight, top: mainRef.current.scrollTop };
      }
      messagesRef.current = merged;
      setMessages(merged);
      setMessagePreview((current) => current?.messageId
        && merged.some((message) => message.message_id === current.messageId) ? null : current);
      hasLoadedOlderRef.current = true;
      setHistoryReset(false);
      setCursor(page.nextCursor);
      setNotice("");
    } catch (cause) {
      if (olderLockRef.current?.token !== token || !canUpdateConversation(ownerRead)) return;
      if (isAccessDenied(cause)) revokeConversationAccess();
      else setNotice(conversationReadFailure);
    } finally {
      if (olderLockRef.current?.token === token) {
        olderLockRef.current = null;
        if (canUpdateConversation(ownerRead)) setLoadingMore(false);
      }
    }
  }

  async function send(retry: boolean) {
    // The page has already resolved this friend thread; the send RPC rechecks
    // authorization, so delivery and its optimistic preview do not depend on history.
    const ownerRead = ownerFence.current.begin(expectedOwnerId);
    if (!ownerRead || !canUpdateConversation(ownerRead) || !authMatchesOwner || busy
        || sendLockRef.current?.conversationKey === conversationKey) return;
    const sendToken = Symbol("creator-friend-message-send");
    // React state commits after this handler yields. Reserve the conversation
    // synchronously so Enter + a fast button tap cannot start overlapping sends.
    sendLockRef.current = { conversationKey, token: sendToken };
    setBusy(true);
    setNotice("");
    const savedAttempt = retry ? session.pendingAttempt : null;
    const messageBody = savedAttempt?.body ?? body.trim();
    setMessagePreview({
      messageId: savedAttempt?.messageId ?? null,
      body: messageBody,
      status: "sending",
    });
    try {
      const sendRequest = retry
        ? session.retryPending()
        : session.sendNew(friend.profileId, threadId, body);
      const attempt = session.pendingAttempt;
      if (attempt) {
        setMessagePreview({ messageId: attempt.messageId, body: attempt.body, status: "sending" });
      }
      const messageId = await sendRequest;
      if (!canUpdateConversation(ownerRead)) return;
      setPending(false);
      setBody("");
      setLimitNotice(false);
      setMessagePreview(messagesRef.current.some((message) => message.message_id === messageId)
        ? null : { messageId, body: messageBody, status: "sent" });
      try { window.sessionStorage.removeItem(draftKey); } catch { /* The confirmed message remains server-backed. */ }
      try {
        const page = await refresh();
        if (!canUpdateConversation(ownerRead)) return;
        if (page && !messagesRef.current.some((message) => message.message_id === messageId)) {
          if (page.nextCursor) {
            setMessagePreview((current) => current?.messageId === messageId ? null : current);
            setNotice("Message sent. Load older messages to see it.");
          } else {
            setNotice("Message sent. Refresh the conversation to see it.");
          }
        }
      }
      catch {
        if (!canUpdateConversation(ownerRead)) return;
        setStale(true);
        setNotice("Message sent. Refresh the conversation to see it.");
      }
    } catch (cause) {
      if (!canUpdateConversation(ownerRead)) return;
      if (isAccessDenied(cause)) {
        revokeConversationAccess();
        return;
      }
      const attempt = session.pendingAttempt;
      const uncertain = attempt !== null;
      setPending(uncertain);
      setMessagePreview(uncertain && attempt
        ? { messageId: attempt.messageId, body: attempt.body, status: "unconfirmed" }
        : null);
      setNotice(messageFailure(cause, uncertain));
    } finally {
      if (sendLockRef.current?.token === sendToken) sendLockRef.current = null;
      if (canUpdateConversation(ownerRead)) setBusy(false);
    }
  }

  if (conversationUnavailable) return <div className="friend-chat">
    <header className="friend-chat__header">
      <Link href="/app/creator/community" aria-label="Back to Creator community">‹</Link>
      <h1>Friend conversation</h1>
    </header>
    <div className="friend-chat__main">
      <p className="friend-chat__status" role="alert">This friend conversation is no longer available.</p>
    </div>
  </div>;

  const initials = friend.displayName.trim().split(/\s+/).slice(0, 2)
    .map((part) => part[0] ?? "").join("").toUpperCase() || "?";
  const linkedNoticeIsInHistory = visibleLinkedNoticeMessage !== null
    && messages.some((message) => message.message_id === visibleLinkedNoticeMessage.message_id);

  return <div className="friend-chat">
    {authMatchesOwner ? <header className="friend-chat__header">
      <Link href={`/app/creator/community/friends/${encodeURIComponent(friend.profileId)}`}
        aria-label={`Back to ${friend.displayName}’s profile`}>‹</Link>
      <span className="friend-chat__avatar" aria-hidden="true">
        {friend.portraitUrl ? <img src={friend.portraitUrl} alt=""/> : initials}
      </span>
      <div><h1>{friend.displayName}</h1><span>@{friend.handle} · Friend</span></div>
      <button type="button" className="friend-chat__refresh" disabled={refreshing}
        aria-label={refreshing ? "Updating conversation" : "Refresh conversation"}
        onClick={() => {
          const ownerRead = ownerFence.current.begin(expectedOwnerId);
          if (!ownerRead || !canUpdateConversation(ownerRead)) return;
          setRefreshing(true);
          void refresh().then(() => {
            if (canUpdateConversation(ownerRead)) setNotice("");
          }, () => {
            if (canUpdateConversation(ownerRead)) setNotice(conversationReadFailure);
          }).finally(() => {
            if (canUpdateConversation(ownerRead)) setRefreshing(false);
          });
        }}><span className="friend-chat__refresh-label">{refreshing ? "Updating…" : "Refresh"}</span>
        <svg className="friend-chat__refresh-icon" aria-hidden="true" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round">
          <path d="M20 7v5h-5M4 17v-5h5"/><path d="M5.6 9a7 7 0 0 1 11.6-2.4L20 12M4 12l2.8 5.4A7 7 0 0 0 18.4 15"/>
        </svg>
      </button>
    </header> : <header className="friend-chat__header">
      <Link href="/app/creator/community" aria-label="Back to Creator community">‹</Link>
      <div><h1>Friend conversation</h1><span>Private to the signed-in Creator</span></div>
    </header>}
    {authMatchesOwner && <p className="visually-hidden" aria-live="polite" aria-atomic="true">{announcement}</p>}
    <main ref={mainRef} className="friend-chat__main" tabIndex={-1} aria-label="Conversation messages" onScroll={(event) => {
      const transcript = event.currentTarget;
      nearLatestRef.current = transcript.scrollHeight - transcript.scrollTop - transcript.clientHeight < 72;
      if (nearLatestRef.current) setUnseenMessages(0);
    }}>
      {authMatchesOwner ? <p className="friend-chat__privacy">Private between you and {friend.displayName}. Deal information and analytics are not shared here.</p>
        : <p className="friend-chat__status" role="status">
          {authSessionOwnerId === undefined ? "Checking conversation access…"
            : authSessionOwnerId === null
              ? <>Sign in with the conversation owner account. <Link href="/auth?mode=signin">Sign in</Link></>
              : <>This conversation belongs to a different signed-in account. <Link href="/auth?mode=signin">Switch account</Link></>}
        </p>}
      {authMatchesOwner && stale && <p className="friend-chat__stale" role="status">Showing the last loaded messages. Reconnect to refresh.</p>}
      {authMatchesOwner && loadState === "loading" && <p className="friend-chat__status" role="status">Loading your conversation…</p>}
      {authMatchesOwner && loadState === "error" && <div className="friend-chat__status" role="alert">
        <p>This friend conversation could not load.</p>
        <button type="button" onClick={() => {
          const ownerRead = ownerFence.current.begin(expectedOwnerId);
          if (!ownerRead || !canUpdateConversation(ownerRead)) return;
          updateLoadState("loading");
          void refresh().catch(() => {
            if (canUpdateConversation(ownerRead)) updateLoadState("error");
          });
        }}>Try again</button>
      </div>}
      {authMatchesOwner && currentNotice && messageNotice && linkedNoticeState === "loading"
        && <p className="friend-chat__status" role="status">Opening the message from your notification…</p>}
      {authMatchesOwner && currentNotice && messageNotice && linkedNoticeState === "unavailable"
        && <p className="friend-chat__notice" role="status">This message is no longer available for this conversation.</p>}
      {authMatchesOwner && currentNotice && messageNotice && linkedNoticeState === "error"
        && <div className="friend-chat__notice" role="alert">
          <p>The linked message couldn’t be confirmed. Your conversation is still available.</p>
          <button type="button" onClick={() => setLinkedNoticeRetry((value) => value + 1)}>
            Retry message lookup
          </button>
        </div>}
      {authMatchesOwner && loadState !== "ready" && messagePreview && <ol className="friend-chat__messages"
        aria-label={`Message status with ${friend.displayName}`}>
        <li className="friend-chat__message is-mine" role="status">
          <span>You · {messagePreview.status === "sending" ? "Sending…"
            : messagePreview.status === "sent" ? "Sent · syncing" : "Not confirmed · retry available"}</span>
          <p>{messagePreview.body}</p>
        </li>
      </ol>}
      {authMatchesOwner && loadState === "ready" && <>
        {historyReset && cursor && <p className="friend-chat__status" role="status">
          New messages arrived. Load older messages to continue through the conversation.
        </p>}
        {cursor && <button type="button" className="friend-chat__older"
          disabled={loadingMore} onClick={() => void loadMore()}>
          {loadingMore ? "Loading…" : "Load older messages"}
        </button>}
        {messages.length === 0 && !messagePreview && <p className="friend-chat__status">
          This is the start of your conversation. Say hello when you’re ready.
        </p>}
        <ol className="friend-chat__messages" aria-label={`Messages with ${friend.displayName}`}
          aria-live="off">
          {visibleLinkedNoticeMessage && !linkedNoticeIsInHistory && <li
            key={`notice:${visibleLinkedNoticeMessage.message_id}`}
            ref={linkedNoticeMessageRef}
            tabIndex={-1}
            className="friend-chat__message friend-chat__message--notification-target">
            <span>Opened from notification · {friend.displayName}</span>
            <p>{visibleLinkedNoticeMessage.body}</p>
            <time dateTime={visibleLinkedNoticeMessage.sent_at}>
              {new Date(visibleLinkedNoticeMessage.sent_at).toLocaleString()}
            </time>
            {reportsReady && <ContentSafetyReport userId={userId}
              target={{ kind: "friend_message", id: visibleLinkedNoticeMessage.message_id, contextId: threadId }} />}
          </li>}
          {[...messages].reverse().map((message) => <li key={message.message_id}
            ref={visibleLinkedNoticeMessage?.message_id === message.message_id ? linkedNoticeMessageRef : undefined}
            tabIndex={visibleLinkedNoticeMessage?.message_id === message.message_id ? -1 : undefined}
            className={[
              "friend-chat__message",
              message.sent_by_me ? "is-mine" : "",
              visibleLinkedNoticeMessage?.message_id === message.message_id
                ? "friend-chat__message--notification-target" : "",
            ].filter(Boolean).join(" ")}>
            <span>{message.sent_by_me ? "You" : friend.displayName}
              {visibleLinkedNoticeMessage?.message_id === message.message_id ? " · Opened from notification" : ""}</span>
            <p>{message.body}</p>
            <time dateTime={message.sent_at}>{new Date(message.sent_at).toLocaleString()}</time>
            {reportsReady && !message.sent_by_me && <ContentSafetyReport userId={userId}
              target={{ kind: "friend_message", id: message.message_id, contextId: threadId }} />}
          </li>)}
          {messagePreview && <li className="friend-chat__message is-mine" role="status">
            <span>You · {messagePreview.status === "sending" ? "Sending…"
              : messagePreview.status === "sent" ? "Sent" : "Not confirmed · retry available"}</span>
            <p>{messagePreview.body}</p>
          </li>}
        </ol>
      </>}
    </main>
    {authMatchesOwner && <div className="friend-chat__bottom">
      {unseenMessages > 0 && <button type="button" className="friend-chat__new-messages"
        onClick={() => {
          mainRef.current?.scrollTo({ top: mainRef.current.scrollHeight, behavior: "auto" });
          mainRef.current?.focus({ preventScroll: true });
          nearLatestRef.current = true;
          setUnseenMessages(0);
        }}>{unseenMessages} new message{unseenMessages === 1 ? "" : "s"} ↓</button>}
      {notice && <p className="friend-chat__notice" role="status">{notice}</p>}
      {limitNotice && <p className="friend-chat__notice" role="status">That text wasn’t added. Messages can be up to 4,000 characters.</p>}
      <form aria-busy={busy || loadState === "loading"}
        onSubmit={(event) => { event.preventDefault(); void send(pending); }}>
        <label className="visually-hidden" htmlFor="friend-chat-body">Message {friend.displayName}</label>
        <textarea id="friend-chat-body" value={body}
          aria-describedby="friend-chat-count"
          disabled={pending || busy} rows={2} placeholder="Write a message"
          onKeyDown={(event) => {
            if (event.key !== "Enter" || event.shiftKey || event.repeat
                || event.nativeEvent.isComposing
                || window.matchMedia("(pointer: coarse)").matches
                || (!pending && !body.trim())) return;
            event.preventDefault();
            void send(pending);
          }}
          onChange={(event) => {
            const value = event.target.value;
            if (Array.from(value).length > 4000) {
              setLimitNotice(true);
              return;
            }
            setLimitNotice(false);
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
      {!pending && <p className="friend-chat__keyboard-hint" aria-hidden="true">
        Enter to send · Shift+Enter for a new line
      </p>}
    </div>}
  </div>;
}
