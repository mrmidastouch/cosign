"use client";

import { useCallback, useEffect, useLayoutEffect, useMemo, useRef, useState, type ReactNode } from "react";
import Link from "next/link";
import { useProductAnalytics } from "@/components/analytics/product-analytics-provider";
import { BrandPreStartWithdrawal } from "@/components/brand/brand-pre-start-withdrawal";
import { DealReviewPanel } from "@/components/deals/deal-review-panel";
import { ContentSafetyReport } from "@/components/support/content-safety-report";
import { DealMessageSendSession, limitDealMessageInput, type DealMessageAttempt } from "@/lib/deal-message-send-session";
import { canSubmitDealMessage } from "@/lib/deal-message-composer";
import { createBrowserSupabaseClient } from "@/lib/supabase/browser";
import {
  listDealMessagePage, loadDealMessageNotice, loadDealMessageReceipt, loadDealStage, sendDealMessage,
  type DealMessage, type DealMessageCursor, type DealMessageNoticeRecord, type DealMessageNoticeTarget,
} from "@/lib/supabase/deal-messages";
import type { CreatorDealStage } from "@/lib/supabase/creator-deals";
import { subscribeToDealMessageChanges } from "@/lib/supabase/message-invalidations";
import { startVisibleOnlineRefreshPoll } from "@/lib/visible-online-refresh-poll";
import { DealConversationOwnerFence, type DealConversationOwnerRead } from "@/lib/deal-conversation-owner-fence";
import { runWithOwnerAccess } from "@/lib/supabase/owner-access";
import { mergeDealMessageHistory } from "@/lib/deal-message-history";
import { withBoardReadTimeout } from "@/lib/creator-board-read-timeout";

type LoadState = "loading" | "ready" | "error";
type MessagePreview = {
  messageId: string | null;
  body: string;
  status: "sending" | "checking" | "unconfirmed" | "sent";
};
type MessageNoticeStatus = DealMessageNoticeRecord | "loading" | "unsupported" | "unavailable" | "error";

function lostConversationAccess(cause: unknown): boolean {
  return typeof cause === "object" && cause !== null && "code" in cause
    && (cause.code === "42501" || cause.code === "28000" || cause.code === "PGRST116");
}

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
  agreementHref, campaignRoomHref, backLabel, conversationTitle, details, detailsClassName, messageNotice,
  reviewsReady = false, reportsReady = false, appearance = "system" }: {
  dealId: string; userId: string; backHref?: string; expectedWorkspaceId?: string;
  heading?: string; subheading?: string;
  agreementHref?: string; campaignRoomHref?: string; backLabel?: string;
  conversationTitle?: string;
  messageNotice?: DealMessageNoticeTarget & { campaignId: string };
  details?: ReactNode;
  detailsClassName?: string;
  reviewsReady?: boolean;
  reportsReady?: boolean;
  appearance?: "light" | "dark" | "system";
}) {
  const productAnalytics = useProductAnalytics();
  const analyticsRef = useRef(productAnalytics);
  useEffect(() => { analyticsRef.current = productAnalytics; }, [productAnalytics]);
  const client = useMemo(() => createBrowserSupabaseClient(), []);
  const storageKey = `cosign:deal-message:${userId}:${dealId}`;
  const draftKey = `${storageKey}:draft`;
  const session = useMemo(() => new DealMessageSendSession(
    (attempt) => withBoardReadTimeout(runWithOwnerAccess(client, userId,
      (ownerClient) => sendDealMessage(ownerClient, attempt))),
    (id, messageId) => withBoardReadTimeout(runWithOwnerAccess(client, userId,
      (ownerClient) => loadDealMessageReceipt(ownerClient, id, messageId))),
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
  const [historyReset, setHistoryReset] = useState(false);
  const [busy, setBusy] = useState(false);
  const [body, setBody] = useState("");
  const [messagePreview, setMessagePreview] = useState<MessagePreview | null>(null);
  const [notice, setNotice] = useState("");
  const [pending, setPending] = useState(false);
  const [olderLoadError, setOlderLoadError] = useState(false);
  const [historyRefreshFailed, setHistoryRefreshFailed] = useState(false);
  const [refreshingHistory, setRefreshingHistory] = useState(false);
  const [liveRefreshFailed, setLiveRefreshFailed] = useState(false);
  const [accessLost, setAccessLost] = useState(false);
  const accessLostRef = useRef(false);
  const [openedNotice, setOpenedNotice] = useState<{ key: string; status: MessageNoticeStatus } | null>(null);
  const [noticeRetry, setNoticeRetry] = useState(0);
  const noticeElement = useRef<HTMLElement | null>(null);
  const focusedNotice = useRef<string | null>(null);
  const liveRefreshRetryRef = useRef<(() => void) | null>(null);
  const routeKey = `${userId.toLowerCase()}:${dealId.toLowerCase()}:${expectedWorkspaceId?.toLowerCase() ?? ""}`;
  const expectedOwnerId = userId.toLowerCase();
  const ownerFence = useRef(new DealConversationOwnerFence());
  const [authSessionOwnerId, setAuthSessionOwnerId] = useState<string | null | undefined>(undefined);
  const authMatchesOwner = authSessionOwnerId === expectedOwnerId;
  const conversationAvailable = authMatchesOwner && !accessLost;
  const noticeKey = messageNotice
    ? `${routeKey}:${messageNotice.notificationId}:${messageNotice.messageId}` : null;
  const noticeStatus = noticeKey && openedNotice?.key === noticeKey ? openedNotice.status : "loading";
  const notifiedMessage = typeof noticeStatus === "object" ? noticeStatus : null;
  const notifiedInHistory = loadState === "ready" && !!notifiedMessage
    && messages.some((message) => message.message_id === notifiedMessage.message_id);
  const currentRouteKey = useRef(routeKey);
  const messagesRouteKey = useRef(routeKey);
  const messagesRef = useRef<DealMessage[]>([]);
  const cursorRef = useRef<DealMessageCursor | null>(null);
  const messageListRef = useRef<HTMLElement>(null);
  const olderScrollRef = useRef<{ height: number; top: number } | null>(null);
  const messageEndRef = useRef<HTMLDivElement>(null);
  const pendingScrollRef = useRef<ScrollBehavior | null>(null);
  const sendLockRef = useRef<{ routeKey: string; token: symbol } | null>(null);
  const olderLockRef = useRef<{ routeKey: string; token: symbol } | null>(null);
  const refreshGeneration = useRef(0);
  const stageRefreshGeneration = useRef(0);
  currentRouteKey.current = routeKey;
  const archiveAfterWithdrawal = useCallback(() => {
    stageRefreshGeneration.current++;
    setStage("read_only_archive");
  }, []);
  const bindNoticeElement = useCallback((element: HTMLElement | null) => { noticeElement.current = element; }, []);

  const clearRevokedConversation = useCallback(() => {
    accessLostRef.current = true;
    ownerFence.current.invalidateReads();
    setAccessLost(true);
    messagesRef.current = [];
    cursorRef.current = null;
    olderScrollRef.current = null;
    setMessages([]);
    setCursor(null);
    setBody("");
    setMessagePreview(null);
    setOpenedNotice(null);
    setHistoryReset(false);
  }, []);

  useEffect(() => {
    accessLostRef.current = false;
    setAccessLost(false);
    setOpenedNotice(null);
    focusedNotice.current = null;
    messagesRouteKey.current = routeKey;
    messagesRef.current = [];
    cursorRef.current = null;
    olderScrollRef.current = null;
    setMessages([]);
    setCursor(null);
    setStage(null);
    setLoadState("loading");
    setLoadingMore(false);
    setHistoryReset(false);
    olderLockRef.current = null;
    setBusy(false);
    setBody("");
    setPending(false);
    setMessagePreview(null);
    setNotice("");
    setOlderLoadError(false);
    setHistoryRefreshFailed(false);
    setRefreshingHistory(false);
    setLiveRefreshFailed(false);
    pendingScrollRef.current = null;
    stageRefreshGeneration.current++;
  }, [routeKey]);

  useEffect(() => {
    const { data: { subscription } } = client.auth.onAuthStateChange((_event, session) => {
      const changed = ownerFence.current.setOwner(session?.user.id ?? null);
      const nextOwnerId = ownerFence.current.currentOwnerId;
      setAuthSessionOwnerId(nextOwnerId);
      if (!changed) return;

      // A mounted chat can outlive sign-out or an account switch. Clear the
      // private transcript and draft before any late read or send can render.
      refreshGeneration.current++;
      stageRefreshGeneration.current++;
      accessLostRef.current = false;
      setAccessLost(false);
      setOpenedNotice(null);
      focusedNotice.current = null;
      messagesRouteKey.current = "";
      messagesRef.current = [];
      cursorRef.current = null;
      setMessages([]);
      setCursor(null);
      setStage(null);
      setLoadState(nextOwnerId === expectedOwnerId ? "loading" : "error");
      setLoadingMore(false);
      setHistoryReset(false);
      olderLockRef.current = null;
      setBusy(false);
      setBody("");
      setPending(false);
      setMessagePreview(null);
      setNotice("");
      setOlderLoadError(false);
      setHistoryRefreshFailed(false);
      setRefreshingHistory(false);
      setLiveRefreshFailed(false);
    });
    return () => subscription.unsubscribe();
  }, [client, expectedOwnerId]);

  const refresh = useCallback(async (includeStage = false): Promise<DealMessage[] | null> => {
    const ownerRead = ownerFence.current.begin(expectedOwnerId);
    if (!ownerRead || accessLostRef.current) return null;
    const requestedRouteKey = routeKey;
    const requestedGeneration = ++refreshGeneration.current;
    const requestedStageGeneration = includeStage
      ? ++stageRefreshGeneration.current : null;
    const [page, currentStage] = await withBoardReadTimeout(runWithOwnerAccess(
      client, expectedOwnerId, (ownerClient) => Promise.all([
        listDealMessagePage(ownerClient, dealId),
        includeStage ? loadDealStage(ownerClient, dealId, expectedWorkspaceId) : null,
      ]),
    )).catch((cause: unknown) => {
      if (lostConversationAccess(cause) && currentRouteKey.current === requestedRouteKey
          && ownerFence.current.isCurrent(ownerRead, expectedOwnerId)) clearRevokedConversation();
      throw cause;
    });
    if (currentRouteKey.current !== requestedRouteKey
        || !ownerFence.current.isCurrent(ownerRead, expectedOwnerId)) return null;
    if (currentStage && requestedStageGeneration === stageRefreshGeneration.current) {
      setStage(currentStage);
    }
    if (refreshGeneration.current !== requestedGeneration) return null;
    const existingMessages = messagesRouteKey.current === requestedRouteKey
      ? messagesRef.current : [];
    const existingIds = new Set(existingMessages.map((message) => message.message_id));
    const hasNewMessages = page.messages.some((message) => !existingIds.has(message.message_id));
    const list = messageListRef.current;
    const isNearLatest = !list || list.scrollTop + list.clientHeight >= list.scrollHeight - 180;
    if (existingMessages.length === 0 && page.messages.length > 0) {
      pendingScrollRef.current = "auto";
    } else if (hasNewMessages && isNearLatest) {
      pendingScrollRef.current = "smooth";
    }
    const historyGap = existingMessages.length > 0
      && !page.messages.some((message) => existingIds.has(message.message_id));
    const mergedMessages = historyGap ? page.messages : mergeDealMessageHistory(existingMessages, page.messages);
    if (historyGap) {
      olderLockRef.current = null;
      olderScrollRef.current = null;
      setLoadingMore(false);
      setOlderLoadError(false);
      setHistoryReset(Boolean(page.nextCursor));
    }
    const olderHistoryLoaded = !historyGap && existingMessages.length > page.messages.length;
    const nextCursor = olderHistoryLoaded
      ? cursorRef.current ?? page.nextCursor
      : page.nextCursor;
    messagesRouteKey.current = requestedRouteKey;
    messagesRef.current = mergedMessages;
    cursorRef.current = nextCursor;
    setMessages(mergedMessages);
    setCursor(nextCursor);
    setLoadState("ready");
    setMessagePreview((current) => current?.messageId
      && mergedMessages.some((message) => message.message_id === current.messageId)
      ? null : current);
    return mergedMessages;
  }, [clearRevokedConversation, client, dealId, expectedOwnerId, expectedWorkspaceId, routeKey]);

  const markMessageSent = useCallback((messageId: string, messageBody: string) => {
    analyticsRef.current?.track("deal_message_sent", messageId);
    setPending(false);
    setBody("");
    setNotice("");
    try { window.sessionStorage.removeItem(draftKey); } catch { /* The sent message remains server-backed. */ }
    setHistoryRefreshFailed(false);
    setMessagePreview(messagesRef.current.some((message) => message.message_id === messageId)
      ? null : { messageId, body: messageBody, status: "sent" });
  }, [draftKey]);

  useEffect(() => {
    if (!conversationAvailable || !messageNotice || !noticeKey) return;
    const ownerRead = ownerFence.current.begin(expectedOwnerId);
    if (!ownerRead) return;
    const input = { ...messageNotice, dealId };
    const key = noticeKey;
    let active = true;
    let reading = false;
    const current = () => active && currentRouteKey.current === routeKey
      && ownerFence.current.isCurrent(ownerRead, expectedOwnerId);
    async function readNotice() {
      if (!current() || reading || document.visibilityState !== "visible" || !navigator.onLine) return;
      reading = true;
      try {
        const result = await withBoardReadTimeout(runWithOwnerAccess(client, expectedOwnerId, (owner) =>
          loadDealMessageNotice(owner, expectedWorkspaceId
            ? { ...input, role: "brand", workspaceId: expectedWorkspaceId }
            : { ...input, role: "creator" })), 10000);
        if (current()) setOpenedNotice({ key, status: result ?? "unavailable" });
      } catch {
        if (current()) setOpenedNotice({ key, status: "error" });
      } finally { reading = false; }
    }
    const recheck = () => { void readNotice(); };
    recheck();
    const stopPolling = startVisibleOnlineRefreshPoll(recheck);
    window.addEventListener("focus", recheck);
    window.addEventListener("online", recheck);
    document.addEventListener("visibilitychange", recheck);
    return () => {
      active = false;
      stopPolling();
      window.removeEventListener("focus", recheck);
      window.removeEventListener("online", recheck);
      document.removeEventListener("visibilitychange", recheck);
    };
  }, [client, conversationAvailable, dealId, expectedOwnerId, expectedWorkspaceId,
    messageNotice, noticeKey, noticeRetry, routeKey]);

  useEffect(() => {
    if (!conversationAvailable || !noticeKey || noticeStatus === "loading" || loadState === "loading"
        || focusedNotice.current === noticeKey) return;
    const frame = window.requestAnimationFrame(() => {
      if (!noticeElement.current) return;
      focusedNotice.current = noticeKey;
      noticeElement.current.scrollIntoView({ block: "center" });
      noticeElement.current.focus({ preventScroll: true });
    });
    return () => window.cancelAnimationFrame(frame);
  }, [conversationAvailable, loadState, noticeKey, noticeStatus, notifiedInHistory]);

  useLayoutEffect(() => {
    const list = messageListRef.current;
    const position = olderScrollRef.current;
    if (!list || !position) return;
    olderScrollRef.current = null;
    list.scrollTop = position.top + list.scrollHeight - position.height;
  }, [messages]);

  useEffect(() => {
    const behavior = pendingScrollRef.current;
    if (!behavior) return;
    pendingScrollRef.current = null;
    if (noticeKey && focusedNotice.current !== noticeKey) return;
    messageEndRef.current?.scrollIntoView({ behavior, block: "end" });
  }, [loadState, messagePreview, messages, noticeKey]);

  useEffect(() => {
    if (!conversationAvailable) return;
    const ownerRead = ownerFence.current.begin(expectedOwnerId);
    if (!ownerRead) return;
    let active = true;
    let restoredAttempt: DealMessageAttempt | null = null;
    try {
      const saved = window.sessionStorage.getItem(storageKey);
      if (saved) {
        const attempt = JSON.parse(saved);
        if (attempt.dealId !== dealId) throw new Error("Wrong deal.");
        session.restorePending(attempt);
        restoredAttempt = session.pendingAttempt;
        setBody(attempt.body);
        setPending(true);
        setBusy(true);
        setMessagePreview({
          messageId: attempt.messageId,
          body: attempt.body,
          status: "checking",
        });
        setNotice("Checking whether the message reached the conversation…");
      } else {
        const draft = window.sessionStorage.getItem(draftKey);
        if (draft && Array.from(draft).length <= 4000) setBody(draft);
      }
    } catch {
      try {
        window.sessionStorage.removeItem(storageKey);
        window.sessionStorage.removeItem(draftKey);
      } catch { /* Storage unavailable. */ }
    }
    const requestedRouteKey = routeKey;
    const isCurrent = () => active && currentRouteKey.current === requestedRouteKey
      && ownerFence.current.isCurrent(ownerRead, expectedOwnerId);
    const initialRefresh = refresh(true);
    const initialRefreshGeneration = refreshGeneration.current;
    void initialRefresh.catch(() => {
      if (isCurrent()
          && refreshGeneration.current === initialRefreshGeneration) setLoadState("error");
    });
    if (restoredAttempt) {
      const attempt = restoredAttempt;
      async function checkRestoredMessage() {
        try {
          const confirmed = await session.confirmPendingByRead();
          if (!isCurrent()) return;
          if (confirmed) {
            markMessageSent(confirmed, attempt.body);
            return;
          }
          setMessagePreview({ messageId: attempt.messageId, body: attempt.body, status: "unconfirmed" });
          setNotice("An unconfirmed message is ready to retry with its original ID.");
        } catch (cause) {
          if (!isCurrent()) return;
          const stillPending = Boolean(session.pendingAttempt);
          setPending(stillPending);
          setMessagePreview(stillPending
            ? { messageId: attempt.messageId, body: attempt.body, status: "unconfirmed" } : null);
          setNotice(sendError(cause, stillPending));
        } finally {
          if (isCurrent()) setBusy(false);
        }
      }
      void checkRestoredMessage();
    }
    return () => { active = false; };
  }, [conversationAvailable, dealId, draftKey, expectedOwnerId, markMessageSent, refresh, routeKey, session, storageKey]);

  useEffect(() => {
    if (!conversationAvailable) return;
    const subscribedRouteKey = routeKey;
    let active = true;
    let timer: number | null = null;
    let refreshInFlight = false;
    let refreshQueued = false;

    const refreshWhenCurrent = async () => {
      if (!active || currentRouteKey.current !== subscribedRouteKey
          || document.visibilityState !== "visible" || navigator.onLine === false) return;
      if (refreshInFlight) {
        refreshQueued = true;
        return;
      }
      refreshInFlight = true;
      try {
        // Deal stage controls whether this composer is writable. Reconcile it
        // with the same refresh used for realtime and fallback updates.
        const refreshedMessages = await refresh(true);
        if (active && refreshedMessages !== null
            && currentRouteKey.current === subscribedRouteKey) {
          setLiveRefreshFailed(false);
        }
      } catch {
        if (active && currentRouteKey.current === subscribedRouteKey) {
          setLiveRefreshFailed(true);
          setLoadState((current) => current === "loading" ? "error" : current);
        }
      } finally {
        refreshInFlight = false;
        if (refreshQueued) {
          refreshQueued = false;
          scheduleRefresh();
        }
      }
    };

    const scheduleRefresh = () => {
      if (!active || currentRouteKey.current !== subscribedRouteKey
          || document.visibilityState !== "visible" || navigator.onLine === false
          || timer !== null) return;
      timer = window.setTimeout(() => {
        timer = null;
        void refreshWhenCurrent();
      }, 160);
    };
    const onVisibilityChange = () => {
      if (document.visibilityState === "visible") scheduleRefresh();
    };
    const stopFallbackPolling = startVisibleOnlineRefreshPoll(scheduleRefresh);
    liveRefreshRetryRef.current = scheduleRefresh;

    const unsubscribe = subscribeToDealMessageChanges(
      client, dealId, scheduleRefresh, scheduleRefresh, scheduleRefresh,
    );
    window.addEventListener("focus", scheduleRefresh);
    window.addEventListener("pageshow", scheduleRefresh);
    window.addEventListener("online", scheduleRefresh);
    document.addEventListener("visibilitychange", onVisibilityChange);
    return () => {
      active = false;
      if (timer !== null) window.clearTimeout(timer);
      stopFallbackPolling();
      if (liveRefreshRetryRef.current === scheduleRefresh) {
        liveRefreshRetryRef.current = null;
      }
      unsubscribe();
      window.removeEventListener("focus", scheduleRefresh);
      window.removeEventListener("pageshow", scheduleRefresh);
      window.removeEventListener("online", scheduleRefresh);
      document.removeEventListener("visibilitychange", onVisibilityChange);
    };
  }, [client, conversationAvailable, dealId, refresh, routeKey]);

  async function loadMore() {
    const ownerRead = ownerFence.current.begin(expectedOwnerId);
    if (!ownerRead || accessLostRef.current || !cursor || loadingMore
        || olderLockRef.current?.routeKey === routeKey) return;
    const requestedRouteKey = routeKey;
    const token = Symbol("deal-older-messages");
    olderLockRef.current = { routeKey: requestedRouteKey, token };
    setLoadingMore(true);
    setOlderLoadError(false);
    try {
      const page = await withBoardReadTimeout(runWithOwnerAccess(client, expectedOwnerId,
        (ownerClient) => listDealMessagePage(ownerClient, dealId, { before: cursor })));
      if (olderLockRef.current?.token !== token || currentRouteKey.current !== requestedRouteKey
          || !ownerFence.current.isCurrent(ownerRead, expectedOwnerId)) return;
      const mergedMessages = mergeDealMessageHistory(messagesRef.current, page.messages);
      const list = messageListRef.current;
      if (list) olderScrollRef.current = { height: list.scrollHeight, top: list.scrollTop };
      messagesRef.current = mergedMessages;
      cursorRef.current = page.nextCursor;
      setMessages(mergedMessages);
      setCursor(page.nextCursor);
      setHistoryReset(false);
      setMessagePreview((current) => current?.messageId
        && page.messages.some((message) => message.message_id === current.messageId)
        ? null : current);
    } catch (cause) {
      if (olderLockRef.current?.token === token && currentRouteKey.current === requestedRouteKey
          && ownerFence.current.isCurrent(ownerRead, expectedOwnerId)) {
        if (lostConversationAccess(cause)) clearRevokedConversation();
        else setOlderLoadError(true);
      }
    } finally {
      if (olderLockRef.current?.token === token) {
        olderLockRef.current = null;
        if (currentRouteKey.current === requestedRouteKey
            && ownerFence.current.isCurrent(ownerRead, expectedOwnerId)) setLoadingMore(false);
      }
    }
  }

  async function reloadHistory() {
    const ownerRead = ownerFence.current.begin(expectedOwnerId);
    if (!ownerRead || accessLostRef.current || refreshingHistory) return;
    const requestedRouteKey = routeKey;
    setRefreshingHistory(true);
    setHistoryRefreshFailed(false);
    try {
      await refresh(true);
      if (currentRouteKey.current === requestedRouteKey
          && ownerFence.current.isCurrent(ownerRead, expectedOwnerId)) setNotice("");
    } catch {
      if (currentRouteKey.current === requestedRouteKey
          && ownerFence.current.isCurrent(ownerRead, expectedOwnerId)) {
        setHistoryRefreshFailed(true);
        setNotice("Message sent, but the conversation could not refresh.");
      }
    } finally {
      if (currentRouteKey.current === requestedRouteKey
          && ownerFence.current.isCurrent(ownerRead, expectedOwnerId)) setRefreshingHistory(false);
    }
  }

  async function refreshConfirmedMessage(ownerRead: DealConversationOwnerRead, requestedRouteKey: string) {
    try {
      await refresh(true);
    } catch {
      if (currentRouteKey.current === requestedRouteKey
          && ownerFence.current.isCurrent(ownerRead, expectedOwnerId)) {
        setHistoryRefreshFailed(true);
        setNotice("Message sent, but the conversation could not refresh.");
      }
    }
  }

  async function send(retry: boolean) {
    // The send RPC performs its own participant authorization. History is
    // useful for display and retry reconciliation, but should not block a send.
    const ownerRead = ownerFence.current.begin(expectedOwnerId);
    if (!ownerRead || accessLostRef.current) return;
    const requestedRouteKey = routeKey;
    if (busy || sendLockRef.current?.routeKey === requestedRouteKey) return;
    const sendToken = Symbol("deal-message-send");
    // React's busy state is not committed synchronously. Reserve this route
    // before the first await so two submit events cannot race into sendNew().
    sendLockRef.current = { routeKey: requestedRouteKey, token: sendToken };
    const retryAttempt = retry ? session.pendingAttempt : null;
    const messageBody = retryAttempt?.body ?? body.trim();
    setBusy(true);
    setNotice("");
    setHistoryRefreshFailed(false);
    if (messageBody) {
      setMessagePreview({
        messageId: retryAttempt?.messageId ?? null,
        body: messageBody,
        status: "sending",
      });
      pendingScrollRef.current = "smooth";
    }
    try {
      const messageId = retry
        ? await session.retryPending()
        : await session.sendNew(dealId, body);
      if (currentRouteKey.current !== requestedRouteKey
          || !ownerFence.current.isCurrent(ownerRead, expectedOwnerId)) return;
      markMessageSent(messageId, messageBody);
      await refreshConfirmedMessage(ownerRead, requestedRouteKey);
    } catch (cause) {
      if (currentRouteKey.current !== requestedRouteKey
          || !ownerFence.current.isCurrent(ownerRead, expectedOwnerId)) return;
      if (lostConversationAccess(cause)) {
        clearRevokedConversation();
        return;
      }
      const pendingAttempt = session.pendingAttempt;
      if (pendingAttempt) {
        setPending(true);
        setMessagePreview({
          messageId: pendingAttempt.messageId,
          body: pendingAttempt.body,
          status: "checking",
        });
        setNotice("Checking whether the message reached the conversation…");
        try {
          // Confirm the exact send independently of what is visible in history.
          const confirmedMessageId = await session.confirmPendingByRead();
          if (currentRouteKey.current !== requestedRouteKey
              || !ownerFence.current.isCurrent(ownerRead, expectedOwnerId)) return;
          if (confirmedMessageId) {
            markMessageSent(confirmedMessageId, pendingAttempt.body);
            await refreshConfirmedMessage(ownerRead, requestedRouteKey);
            return;
          }
        } catch (receiptCause) {
          if (currentRouteKey.current !== requestedRouteKey
              || !ownerFence.current.isCurrent(ownerRead, expectedOwnerId)) return;
          if (lostConversationAccess(receiptCause)) {
            clearRevokedConversation();
            return;
          }
          if (!session.pendingAttempt) {
            setPending(false);
            setMessagePreview(null);
            setNotice("This message ID conflicts with content already in the conversation.");
            return;
          }
          // A failed read leaves the exact attempt pinned for explicit retry.
        }
        setPending(true);
        setMessagePreview({
          messageId: pendingAttempt.messageId,
          body: pendingAttempt.body,
          status: "unconfirmed",
        });
        setNotice(sendError(cause, true));
      } else {
        setPending(false);
        setMessagePreview(null);
        setNotice(sendError(cause, false));
      }
      if (typeof cause === "object" && cause !== null && "code" in cause
          && cause.code === "55000") setStage("read_only_archive");
    } finally {
      if (sendLockRef.current?.token === sendToken) sendLockRef.current = null;
      if (currentRouteKey.current === requestedRouteKey
          && ownerFence.current.isCurrent(ownerRead, expectedOwnerId)) setBusy(false);
    }
  }

  const readOnly = stage === "completed" || stage === "read_only_archive";
  return <><div className={`deal-chat deal-chat--${appearance}`}>
    <header className="deal-chat__header">
      <Link href={backHref}
        className={backLabel ? "deal-chat__back--labelled" : undefined}
        aria-label={backLabel || "Back to conversations"}>
        {backLabel
          ? <><span aria-hidden="true">←</span><span>{backLabel}</span></>
          : "‹"}
      </Link>
      <div><strong role="heading" aria-level={1}>{conversationAvailable ? heading : "Deal conversation"}</strong>
        {conversationAvailable && <span>{subheading}</span>}</div>
      {conversationAvailable && campaignRoomHref && <Link className="deal-chat__campaign-room" href={campaignRoomHref}>
        Campaign room
      </Link>}
      {conversationAvailable && agreementHref && <Link className="deal-chat__agreement" href={agreementHref}>
        Agreement <span aria-hidden="true">↗</span>
      </Link>}
    </header>
    <main ref={messageListRef} className="deal-chat__main" aria-busy={authSessionOwnerId === undefined || (conversationAvailable && loadState === "loading")}>
      {conversationAvailable && conversationTitle && <h2 className="deal-chat__title">{conversationTitle}</h2>}
      {!accessLost && authMatchesOwner !== true && <p className="deal-chat__status" role="status" aria-live="polite">
        {authSessionOwnerId === undefined ? "Checking conversation access…"
          : authSessionOwnerId === null
            ? "Sign in with the account that owns this conversation."
            : "This conversation belongs to a different signed-in account."}
      </p>}
      {accessLost && <div className="deal-chat__status" role="alert">
        <p>Conversation access changed.</p>
        <button type="button" onClick={() => window.location.reload()}>Reload conversation</button>
      </div>}
      {conversationAvailable && noticeKey && !notifiedInHistory &&
        <section className="deal-chat__message-target" tabIndex={-1} ref={bindNoticeElement}
          aria-label="Message from notification" data-notified-message={notifiedMessage ? true : undefined}>
          {notifiedMessage ? <div className="deal-chat__message deal-chat__message--notified">
            <span>Message from notification</span>
            <p>{notifiedMessage.body}</p>
            <time dateTime={notifiedMessage.sent_at}>{new Date(notifiedMessage.sent_at).toLocaleString()}</time>
            {reportsReady && <ContentSafetyReport userId={userId}
              target={{ kind: "deal_message", id: notifiedMessage.message_id, contextId: dealId }} />}
          </div> : noticeStatus === "loading" ? <p role="status">Opening message…</p>
            : noticeStatus === "unsupported" ? <p role="status">Find this message in the conversation history.</p>
              : noticeStatus === "unavailable" ? <p role="status">Message unavailable.</p>
                : <div className="deal-chat__status" role="alert">
                  <p>Couldn’t open this message.</p>
                  <button type="button" onClick={() => {
                    focusedNotice.current = null;
                    setOpenedNotice({ key: noticeKey, status: "loading" });
                    setNoticeRetry((retry) => retry + 1);
                  }}>Try again</button>
                </div>}
        </section>}
      {conversationAvailable && liveRefreshFailed && <div className="deal-chat__status" role="alert">
        <p>Conversation updates could not load.</p>
        <button type="button" onClick={() => {
          setLiveRefreshFailed(false);
          liveRefreshRetryRef.current?.();
        }}>
          Try again
        </button>
      </div>}
      {conversationAvailable && loadState === "loading" && <p className="deal-chat__status" role="status" aria-live="polite">Loading conversation…</p>}
      {conversationAvailable && loadState === "error" && <div className="deal-chat__status" role="alert">
        <p>This conversation could not load.</p>
        <button type="button" onClick={() => {
          setLoadState("loading");
          setHistoryRefreshFailed(false);
          const requestedRouteKey = routeKey;
          void refresh(true).catch(() => {
            if (currentRouteKey.current === requestedRouteKey) setLoadState("error");
          });
        }}>Try again</button>
      </div>}
      {conversationAvailable && loadState !== "ready" && messagePreview && <ol className="deal-chat__messages" aria-label="Deal messages">
        <li className="deal-chat__message is-mine deal-chat__message--local"
          aria-live="polite"
          aria-label={`Your message, ${messagePreview.status === "sending"
            ? "sending" : messagePreview.status === "checking" ? "checking delivery"
              : messagePreview.status === "unconfirmed"
                ? "not confirmed" : "sent"}`}>
          <span>You · {messagePreview.status === "sending" ? "Sending…"
            : messagePreview.status === "checking" ? "Checking delivery…"
              : messagePreview.status === "unconfirmed" ? "Not confirmed" : "Sent"}</span>
          <p>{messagePreview.body}</p>
        </li>
      </ol>}
      {conversationAvailable && loadState === "ready" && <>
        {historyReset && cursor && <p className="deal-chat__status" role="status">
          New messages arrived. Load older messages to continue through the conversation.
        </p>}
        {olderLoadError && <div className="deal-chat__status" role="alert">
          <p>Older messages could not load.</p>
          <button type="button" disabled={loadingMore}
            aria-label="Retry loading older messages" onClick={() => void loadMore()}>
            {loadingMore ? "Loading…" : "Try again"}
          </button>
        </div>}
        {cursor && !olderLoadError && <button type="button" className="deal-chat__older"
          disabled={loadingMore} aria-busy={loadingMore}
          aria-label={loadingMore ? "Loading older messages" : "Load older messages"}
          onClick={() => void loadMore()}>
          {loadingMore ? "Loading…" : "Load older messages"}
        </button>}
        {messages.length === 0 && !messagePreview
          ? <p className="deal-chat__status" role="status">{readOnly
            ? "No messages in this conversation."
            : "No messages yet. Send a message to start the conversation."}</p>
          : <ol className="deal-chat__messages" aria-label="Deal messages">
          {[...messages].reverse().map((message) => {
            const selected = message.message_id === notifiedMessage?.message_id;
            return <li key={message.message_id} ref={selected ? bindNoticeElement : undefined}
              tabIndex={selected ? -1 : undefined} aria-label={selected ? "Message from notification" : undefined}
              data-notified-message={selected || undefined}
              className={`deal-chat__message${message.sent_by_me ? " is-mine" : ""}${selected ? " deal-chat__message--notified" : ""}`}>
            <span>{message.sent_by_me ? "You" : message.sender_role === "brand" ? "Brand" : "Creator"}</span>
            <p>{message.body}</p>
            <time dateTime={message.sent_at}>
              {new Date(message.sent_at).toLocaleString()}
            </time>
            {reportsReady && !message.sent_by_me && <ContentSafetyReport userId={userId}
              target={{ kind: "deal_message", id: message.message_id, contextId: dealId }} />}
            </li>;
          })}
          {messagePreview && <li
            className="deal-chat__message is-mine deal-chat__message--local"
            aria-live="polite"
            aria-label={`Your message, ${messagePreview.status === "sending"
              ? "sending" : messagePreview.status === "checking" ? "checking delivery"
                : messagePreview.status === "unconfirmed"
                  ? "not confirmed" : "sent"}`}>
            <span>You · {messagePreview.status === "sending" ? "Sending…"
              : messagePreview.status === "checking" ? "Checking delivery…"
                : messagePreview.status === "unconfirmed" ? "Not confirmed" : "Sent"}</span>
            <p>{messagePreview.body}</p>
          </li>}
        </ol>}
      </>}
      <div ref={messageEndRef} aria-hidden="true" />
    </main>
    <div className="deal-chat__bottom">
      {conversationAvailable && notice && <div className="deal-chat__status" role="alert">
        <p>{notice}</p>
        {historyRefreshFailed && <button type="button" disabled={refreshingHistory}
          onClick={() => void reloadHistory()}>
          {refreshingHistory ? "Refreshing…" : "Refresh conversation"}
        </button>}
      </div>}
      {accessLost ? null : authMatchesOwner !== true ? authSessionOwnerId !== undefined && <p className="deal-chat__read-only">
        <Link href="/auth?mode=signin">Sign in to the conversation owner account</Link>
      </p> : readOnly && !pending ? <p className="deal-chat__read-only">This conversation is read-only.</p>
        : <form aria-busy={busy}
          onSubmit={(event) => { event.preventDefault(); void send(pending); }}>
          <label htmlFor="deal-chat-body" className="visually-hidden">Message</label>
          <textarea id="deal-chat-body" value={body}
            aria-describedby="deal-chat-message-limit" disabled={pending || busy}
            rows={2} placeholder="Write a message"
            onKeyDown={(event) => {
              if (event.key !== "Enter" || event.shiftKey || event.repeat
                  || event.nativeEvent.isComposing
                  || window.matchMedia("(pointer: coarse)").matches
                  || (!pending && !body.trim())) return;
              event.preventDefault();
              void send(pending);
            }}
            onChange={(event) => {
              const value = limitDealMessageInput(event.target.value);
              setBody(value);
              try {
                if (value) window.sessionStorage.setItem(draftKey, value);
                else window.sessionStorage.removeItem(draftKey);
              } catch { /* Draft persistence is best effort. */ }
            }} />
          <button type="submit" disabled={!canSubmitDealMessage(body, pending, busy)}>
            {busy ? messagePreview?.status === "checking" ? "Checking…" : "Sending…"
              : pending ? "Retry same message" : "Send"}
          </button>
          <span id="deal-chat-message-limit" className="visually-hidden">
            Messages can contain up to 4,000 characters.
          </span>
        </form>}
      {conversationAvailable && !readOnly && !pending && <p className="deal-chat__keyboard-hint" aria-hidden="true">
        Enter to send · Shift+Enter for a new line
      </p>}
    </div>
  </div>{conversationAvailable && details && <aside className={detailsClassName} aria-label="Deal details">
    {expectedWorkspaceId && <BrandPreStartWithdrawal
      dealId={dealId} userId={userId} workspaceId={expectedWorkspaceId} onWithdrawn={archiveAfterWithdrawal} />}
    {details}
    {reviewsReady && expectedWorkspaceId && stage === "completed" &&
      <DealReviewPanel key={routeKey} dealId={dealId} userId={userId} role="brand" />}
  </aside>}</>;
}
