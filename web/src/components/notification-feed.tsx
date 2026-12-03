"use client";

import type { ReactNode } from "react";
import { useEffect, useMemo, useRef, useState } from "react";
import Link from "next/link";
import { useRouter } from "next/navigation";
import { WorkspacePageHeading } from "@/components/desks/workspace-page-heading";
import { useProductAnalytics } from "@/components/analytics/product-analytics-provider";
import { createBrowserSupabaseClient } from "@/lib/supabase/browser";
import { OwnerSessionMismatchError, runWithOwnerAccess } from "@/lib/supabase/owner-access";
import { compareIsoTimestamps } from "@/lib/iso-timestamp";
import { refreshLoadedPages } from "@/lib/refresh-loaded-pages";
import { startVisibleOnlineRefreshPoll } from "@/lib/visible-online-refresh-poll";
import { withBoardReadTimeout } from "@/lib/creator-board-read-timeout";
import styles from "./notification-feed.module.css";
import {
  countMyUnreadNotifications, listMyNotificationPage,
  isCompletionDisputeNotification, mergeNotificationPageRows, notificationDestination,
  markMyNotificationRead, markMyVisibleNotificationsRead,
  subscribeToMyNotificationChanges,
  type InAppNotification, type NotificationCursor, type NotificationRole,
} from "@/lib/supabase/in-app-notifications";

function oldestNotificationCursor(rows: InAppNotification[]): NotificationCursor | null {
  const last = rows.at(-1);
  return last ? { createdAt: last.created_at, notificationId: last.notification_id } : null;
}

function compareNotificationCursors(left: NotificationCursor, right: NotificationCursor): number {
  const time = compareIsoTimestamps(left.createdAt, right.createdAt);
  if (time === null) throw new Error("The notification timestamp is invalid.");
  if (time !== 0) return time;
  const leftId = left.notificationId.toLowerCase();
  const rightId = right.notificationId.toLowerCase();
  return leftId < rightId ? -1 : leftId > rightId ? 1 : 0;
}

function eventCopy(event: InAppNotification["event_type"], role: NotificationRole): string {
  if (event === "creator_friend_message") return "New friend message";
  if (event === "friend_request") return "Friend request";
  if (event === "friend_accepted") return "Friend request accepted";
  if (event === "circle_invite") return "Circle invitation";
  if (event === "circle_mention") return "You were mentioned in a Circle";
  if (event === "circle_join_request") return "New Circle join request";
  if (event === "circle_join_approved") return "Your Circle request was approved";
  if (event === "circle_join_declined") return "Your Circle request was declined";
  if (event === "campaign_post_linked") return "Creator linked a campaign post";
  if (event === "payment_available") return "Payment available in your Wallet";
  if (event === "creator_payout_paid") return "Payout completed";
  if (event === "creator_payout_failed") return "Payout needs attention";
  if (event === "private_message") {
    return role === "creator" ? "New Brand message" : "New private reply";
  }
  if (event === "brand_outreach") return "Brand invitation";
  if (event === "contract_withdrawn_prestart") return "Offer withdrawn before work started";
  if (event === "application_accepted") return "Your application was accepted";
  if (event === "contract_for_review") return "Agreement ready for review";
  if (event === "creator_contract_signed") return "Creator signed the agreement";
  if (event === "campaign_due_soon") return "Campaign deadline is coming up";
  if (event === "campaign_deadline") return "Applications close soon";
  if (event === "application_under_review") return "Application under review";
  if (event === "application_passed") return "Application decision";
  if (event === "application_withdrawn") return "Creator withdrew an application";
  if (event === "completion_submitted") return "Completion ready for review";
  if (event === "completion_approved") return "Your completion was approved";
  if (event === "campaign_outreach_response") return "Creator responded to your offer";
  if (event === "completion_disputed") return "Brand disputed completion";
  if (event === "dispute_response_received") return "Creator responded to the dispute";
  if (event === "dispute_resolved") return "Cosign resolved the dispute";
  if (event === "support_ticket_reply") return "Support replied";
  if (event === "new_application") return "New campaign applicant";
  if (event === "deliverable_submitted") return "A Creator submitted a deliverable";
  if (event === "revision_requested") return "Brand requested a revision";
  if (event === "deliverable_approved") return "Deliverable approved";
  if (event === "campaign_announcement") return "Campaign announcement";
  return "New campaign room message";
}

export function NotificationFeed(props: {
  role: NotificationRole; userId: string; backHref: string; preferencesHref?: string;
  appearance?: "light" | "dark" | "system";
  workspaceHeader?: ReactNode;
  navigation?: ReactNode;
}) {
  return <NotificationFeedInstance key={`${props.role}:${props.userId}`} {...props}/>;
}

function NotificationFeedInstance({ role, userId, backHref, preferencesHref, appearance = "system",
  workspaceHeader, navigation }: {
  role: NotificationRole; backHref: string; preferencesHref?: string;
  userId: string;
  appearance?: "light" | "dark" | "system";
  workspaceHeader?: ReactNode;
  navigation?: ReactNode;
}) {
  const productAnalytics = useProductAnalytics();
  const client = useMemo(() => createBrowserSupabaseClient(), []);
  const router = useRouter();
  const [rows, setRows] = useState<InAppNotification[]>([]);
  const [cursor, setCursor] = useState<NotificationCursor | null>(null);
  const [state, setState] = useState<"loading" | "ready" | "error" | "more" | "more_error">("loading");
  const [unread, setUnread] = useState<number | null>(null);
  const [openingId, setOpeningId] = useState<string | null>(null);
  const [markingReadId, setMarkingReadId] = useState<string | null>(null);
  const [markingLoadedRead, setMarkingLoadedRead] = useState(false);
  const [loadedReadFailedCount, setLoadedReadFailedCount] = useState<number | null>(null);
  const [readErrorId, setReadErrorId] = useState<string | null>(null);
  const [retry, setRetry] = useState(0);
  const [refreshFailed, setRefreshFailed] = useState(false);
  const generation = useRef(0);
  const refreshGeneration = useRef(0);
  const loadedThrough = useRef<NotificationCursor | null>(null);
  const hasLoaded = useRef(false);
  const loadingMore = useRef(false);
  const reading = useRef(false);
  const feedActions = useRef<{ scheduleRefresh: () => void; invalidateOwner: () => void } | null>(null);

  useEffect(() => {
    let active = true;
    let sessionMatchesOwner = false;
    let sessionInvalidated = false;
    const current = ++generation.current;
    let scheduledRefresh: number | null = null;
    let unsubscribe = () => {};
    let stopFallbackPolling = () => {};
    let refreshSourcesStarted = false;

    const clearForSessionChange = () => {
      if (sessionInvalidated) return;
      sessionInvalidated = true;
      sessionMatchesOwner = false;
      generation.current++;
      refreshGeneration.current++;
      loadedThrough.current = null;
      hasLoaded.current = false;
      loadingMore.current = false;
      reading.current = false;
      if (scheduledRefresh !== null) {
        window.clearTimeout(scheduledRefresh);
        scheduledRefresh = null;
      }
      unsubscribe();
      stopFallbackPolling();
      setRows([]);
      setCursor(null);
      setUnread(null);
      setOpeningId(null);
      setMarkingReadId(null);
      setMarkingLoadedRead(false);
      setLoadedReadFailedCount(null);
      setReadErrorId(null);
      setRefreshFailed(false);
      setState("error");
      router.replace("/");
    };

    async function refresh(initial = false) {
      if (!active || !sessionMatchesOwner || loadingMore.current || reading.current
          || document.visibilityState !== "visible") return;
      const request = ++refreshGeneration.current;
      const isCurrent = () => active && sessionMatchesOwner && current === generation.current
        && request === refreshGeneration.current;
      const through = loadedThrough.current;
      if (initial && !hasLoaded.current) setState("loading");
      try {
        const [pageResult, countResult] = await runWithOwnerAccess(client, userId, (ownerClient) => Promise.allSettled([
          refreshLoadedPages<InAppNotification, NotificationCursor>(
            1,
            async (before) => {
              const page = await withBoardReadTimeout(listMyNotificationPage(ownerClient, role, { before }));
              return { items: page.notifications, nextCursor: page.nextCursor };
            },
            (notification) => notification.notification_id, isCurrent,
            through ? { cursor: through, compare: compareNotificationCursors } : undefined,
          ),
          withBoardReadTimeout(countMyUnreadNotifications(ownerClient, role)),
        ]));
        if (!isCurrent()) return;
        if (pageResult.status === "fulfilled" && pageResult.value) {
          const { items, nextCursor } = pageResult.value;
          loadedThrough.current = oldestNotificationCursor(items);
          setRows((previous) => mergeNotificationPageRows(previous, items));
          setCursor(nextCursor);
          setRefreshFailed(false);
          setState((previous) => previous === "more_error" && nextCursor ? previous : "ready");
          hasLoaded.current = true;
        } else if (hasLoaded.current) {
          setRefreshFailed(true);
        } else {
          setState("error");
        }
        setUnread(countResult.status === "fulfilled" ? countResult.value : null);
      } catch (cause) {
        if (!isCurrent()) return;
        if (cause instanceof OwnerSessionMismatchError) clearForSessionChange();
        else if (hasLoaded.current) setRefreshFailed(true);
        else setState("error");
      }
    }

    const scheduleRefresh = () => {
      if (!active || !sessionMatchesOwner || document.visibilityState !== "visible"
          || scheduledRefresh !== null) return;
      scheduledRefresh = window.setTimeout(() => {
        scheduledRefresh = null;
        if (active && sessionMatchesOwner && document.visibilityState === "visible") {
          void refresh();
        }
      }, 100);
    };
    const onVisibilityChange = () => {
      if (document.visibilityState === "visible") scheduleRefresh();
    };
    const startRefreshSources = () => {
      if (refreshSourcesStarted || !sessionMatchesOwner) return;
      refreshSourcesStarted = true;
      unsubscribe = subscribeToMyNotificationChanges(
        client, userId, scheduleRefresh, scheduleRefresh, scheduleRefresh,
      );
      stopFallbackPolling = startVisibleOnlineRefreshPoll(scheduleRefresh);
    };
    feedActions.current = { scheduleRefresh, invalidateOwner: clearForSessionChange };
    const { data: { subscription: authSubscription } } = client.auth.onAuthStateChange(
      (event, session) => {
        if (event === "INITIAL_SESSION") {
          if (session?.user.id.toLowerCase() !== userId.toLowerCase()) {
            clearForSessionChange();
            return;
          }
          sessionMatchesOwner = true;
          startRefreshSources();
          queueMicrotask(() => { void refresh(true); });
          return;
        }
        if (session?.user.id.toLowerCase() !== userId.toLowerCase()) {
          clearForSessionChange();
          return;
        }
        if (!sessionMatchesOwner) return;
        startRefreshSources();
        scheduleRefresh();
      },
    );
    window.addEventListener("focus", scheduleRefresh);
    window.addEventListener("pageshow", scheduleRefresh);
    window.addEventListener("online", scheduleRefresh);
    document.addEventListener("visibilitychange", onVisibilityChange);
    return () => {
      active = false;
      generation.current++;
      feedActions.current = null;
      authSubscription.unsubscribe();
      refreshGeneration.current++;
      if (scheduledRefresh !== null) window.clearTimeout(scheduledRefresh);
      stopFallbackPolling();
      unsubscribe();
      window.removeEventListener("focus", scheduleRefresh);
      window.removeEventListener("pageshow", scheduleRefresh);
      window.removeEventListener("online", scheduleRefresh);
      document.removeEventListener("visibilitychange", onVisibilityChange);
    };
  }, [client, role, retry, userId]);

  async function loadMore() {
    if (!cursor || loadingMore.current || reading.current) return;
    const current = generation.current;
    // An explicit page request takes precedence over a background refresh.
    refreshGeneration.current++;
    loadingMore.current = true;
    setState("more");
    try {
      const page = await runWithOwnerAccess(client, userId, (ownerClient) =>
        withBoardReadTimeout(listMyNotificationPage(ownerClient, role, { before: cursor })));
      if (current !== generation.current) return;
      loadedThrough.current = oldestNotificationCursor(page.notifications) ?? loadedThrough.current;
      setRows((previous) => {
        const seen = new Set(previous.map((row) => row.notification_id));
        return [...previous, ...page.notifications.filter((row) =>
          !seen.has(row.notification_id))];
      });
      setCursor(page.nextCursor);
      setState("ready");
    } catch (cause) {
      if (current !== generation.current) return;
      if (cause instanceof OwnerSessionMismatchError) feedActions.current?.invalidateOwner();
      else setState("more_error");
    } finally {
      if (current === generation.current) {
        loadingMore.current = false;
        // Reconcile any live events (or a refresh superseded by this page)
        // after the explicit page request has settled.
        feedActions.current?.scheduleRefresh();
      }
    }
  }

  function beginReadAction(): boolean {
    if (reading.current || loadingMore.current) return false;
    reading.current = true;
    refreshGeneration.current++;
    return true;
  }

  function finishReadAction(current: number) {
    if (current !== generation.current) return;
    reading.current = false;
    feedActions.current?.scheduleRefresh();
  }

  async function open(row: InAppNotification) {
    if (!beginReadAction()) return;
    const request = generation.current;
    productAnalytics?.track("notification_opened");
    setOpeningId(row.notification_id);
    try {
      if (!row.read_at) {
        try {
          const readAt = await runWithOwnerAccess(client, userId, (ownerClient) =>
            withBoardReadTimeout(markMyNotificationRead(ownerClient, row.notification_id)));
          if (request !== generation.current) return;
          setRows((previous) => previous.map((item) =>
            item.notification_id === row.notification_id
              ? { ...item, read_at: readAt } : item));
          setUnread((previous) => previous === null ? null : Math.max(0, previous - 1));
        } catch (cause) {
          if (request === generation.current && cause instanceof OwnerSessionMismatchError) {
            feedActions.current?.invalidateOwner();
            return;
          }
          // Navigation remains available; the server badge will reconcile.
        }
      }
      if (request !== generation.current) return;
      router.push(notificationDestination(row, role), {
        scroll: row.event_type !== "campaign_post_linked" && row.event_type !== "private_message"
          && !isCompletionDisputeNotification(row.event_type),
      });
    } finally {
      if (request === generation.current) setOpeningId(null);
      finishReadAction(request);
    }
  }

  async function markRead(row: InAppNotification) {
    if (row.read_at || !beginReadAction()) return;
    const request = generation.current;
    setMarkingReadId(row.notification_id);
    setReadErrorId(null);
    try {
      const readAt = await runWithOwnerAccess(client, userId, (ownerClient) =>
        withBoardReadTimeout(markMyNotificationRead(ownerClient, row.notification_id)));
      if (request !== generation.current) return;
      setRows((previous) => previous.map((item) =>
        item.notification_id === row.notification_id && !item.read_at
          ? { ...item, read_at: readAt } : item));
      setUnread((previous) => previous === null ? null : Math.max(0, previous - 1));
    } catch (cause) {
      if (request !== generation.current) return;
      if (cause instanceof OwnerSessionMismatchError) feedActions.current?.invalidateOwner();
      else setReadErrorId(row.notification_id);
    } finally {
      if (request === generation.current) setMarkingReadId(null);
      finishReadAction(request);
    }
  }

  async function markLoadedRead() {
    const unreadRows = rows.filter((row) => !row.read_at);
    if (unreadRows.length === 0 || !beginReadAction()) return;
    const current = generation.current;
    setMarkingLoadedRead(true);
    setLoadedReadFailedCount(null);
    try {
      const { result, count } = await runWithOwnerAccess(client, userId, async (ownerClient) => {
        const result = await markMyVisibleNotificationsRead(
          ownerClient, role, unreadRows.map((row) => row.notification_id), () => current === generation.current,
        );
        const count = result.read.length > 0 && current === generation.current
          ? await withBoardReadTimeout(countMyUnreadNotifications(ownerClient, role)).catch(() => null) : null;
        return { result, count };
      });
      if (current !== generation.current) return;
      const readAtByID = new Map(result.read.map(({ notificationId, readAt }) =>
        [notificationId, readAt]));
      setRows((previous) => previous.map((row) => {
        const readAt = readAtByID.get(row.notification_id);
        return readAt && !row.read_at ? { ...row, read_at: readAt } : row;
      }));
      if (result.read.length > 0) setUnread(count);
      setLoadedReadFailedCount(result.failed.length || null);
    } catch (cause) {
      if (current !== generation.current) return;
      if (cause instanceof OwnerSessionMismatchError) feedActions.current?.invalidateOwner();
      else setLoadedReadFailedCount(unreadRows.length);
    } finally {
      if (current === generation.current) setMarkingLoadedRead(false);
      finishReadAction(current);
    }
  }

  const changingReadState = openingId !== null || markingReadId !== null || markingLoadedRead;
  const loadedUnreadCount = rows.reduce((count, row) => count + Number(!row.read_at), 0);
  const markLoadedAction = loadedUnreadCount > 0 && state !== "loading" && state !== "error"
    ? <button type="button" className="notification-feed__mark-read"
      disabled={changingReadState || state === "more"}
      aria-label={`Mark ${loadedUnreadCount} loaded notifications as read`}
      onClick={() => void markLoadedRead()}>
      {markingLoadedRead ? "Marking…"
        : loadedReadFailedCount ? "Retry remaining" : "Mark loaded as read"}
    </button>
    : null;
  const usesWorkspaceShell = Boolean(workspaceHeader && navigation);
  const rootClassName = [
    "notification-feed",
    `notification-feed--${appearance}`,
    styles.theme,
    usesWorkspaceShell ? `role-desk role-desk--${role} role-desk--${appearance} notification-feed--workspace` : "",
  ].filter(Boolean).join(" ");

  return <div className={rootClassName}>
    {workspaceHeader}
    <header className="notification-feed__header">
      {usesWorkspaceShell ? <div className="notification-feed__header-inner">
        <Link href={backHref} className="notification-feed__back-link">
          <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.8"
            strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
            <path d="m15 18-6-6 6-6"/>
          </svg>
          <span>Back</span>
        </Link>
        <WorkspacePageHeading title={`${role === "creator" ? "Creator" : "Brand"} notifications`}
          description={unread === null ? "Unread count unavailable" : `${unread} unread`}
          actions={<>
            {preferencesHref && <Link href={preferencesHref} className="notification-feed__preferences">Preferences</Link>}
            {markLoadedAction}
          </>}/>
      </div> : <div className="notification-feed__header-inner">
        <Link href={backHref} aria-label="Back">‹</Link>
        <WorkspacePageHeading eyebrow="Notifications"
          title={`${role === "creator" ? "Creator" : "Brand"} notifications`}
          description={unread === null ? "Unread count unavailable" : `${unread} unread`}
          actions={preferencesHref && <Link href={preferencesHref} className="notification-feed__preferences">Preferences</Link>}/>
      </div>}
    </header>
    <main className="notification-feed__main">
      {!usesWorkspaceShell && markLoadedAction && <div
        className="notification-feed__batch-actions">
        {markLoadedAction}
      </div>}
      {loadedReadFailedCount !== null && <p className="notification-feed__batch-error"
        role="status" aria-live="polite">
        Couldn’t mark {loadedReadFailedCount} notification
        {loadedReadFailedCount === 1 ? "" : "s"} as read. Retry the remaining unread items.
      </p>}
      {state === "loading" && <p className="notification-feed__status">Loading notifications…</p>}
      {state === "error" && <div className="notification-feed__status" role="alert">
        <p>Notifications could not load.</p>
        <button type="button" onClick={() => {
          setState("loading");
          setRetry((value) => value + 1);
        }}>Try again</button>
      </div>}
      {refreshFailed && state !== "error" && <div className="notification-feed__status" role="alert">
        <p>Notifications couldn’t refresh. Showing the last loaded list.</p>
        <button type="button" disabled={changingReadState || state === "more"} onClick={() => {
          setRefreshFailed(false);
          setRetry((value) => value + 1);
        }}>Try again</button>
      </div>}
      {state !== "loading" && state !== "error" && rows.length === 0 &&
        <p className="notification-feed__status">No notifications yet.</p>}
      {state !== "loading" && state !== "error" && <ol className="notification-feed__list">
        {rows.map((row) => <li key={row.notification_id}
          className={row.read_at ? "notification-feed__item" : "notification-feed__item has-unread"}>
          <button type="button" className="notification-feed__row"
            disabled={changingReadState || state === "more"}
            onClick={() => void open(row)}>
            <span className="notification-feed__dot" aria-hidden="true" />
            <span className="notification-feed__body">
              <strong>{eventCopy(row.event_type, role)}</strong>
              <span>{row.event_type === "creator_friend_message"
                ? "Open your private friend conversation"
                : row.event_type === "friend_request"
                ? "Review the request"
                : row.event_type === "friend_accepted"
                ? "View your friends"
                : row.event_type === "circle_invite"
                ? "Review and respond to your Circle invitation"
                : row.event_type === "circle_mention"
                  ? "Open the message"
                : row.event_type === "circle_join_request"
                  ? "Review the request"
                : row.event_type === "circle_join_approved"
                  ? "Open the Circle"
                : row.event_type === "circle_join_declined"
                  ? "Browse Circles"
                : row.event_type === "campaign_post_linked"
                  ? "Review the linked post"
                : row.event_type === "payment_available" || row.event_type === "creator_payout_paid"
                    || row.event_type === "creator_payout_failed"
                  ? "Open your Wallet"
                : row.event_type === "private_message"
                ? "Open the message"
                : row.event_type === "brand_outreach"
                  ? "Review and respond to the invitation in Deals"
                : row.event_type === "campaign_outreach_response"
                  ? "Open the deal conversation"
                : row.event_type === "contract_withdrawn_prestart"
                  ? "Open the archived conversation"
                : row.event_type === "contract_for_review"
                  ? "Review and sign the agreement"
                : row.event_type === "creator_contract_signed"
                  ? "The completed agreement is ready to review"
                : row.event_type === "campaign_due_soon"
                  ? "An active campaign deadline is within 24 hours. Open the deal to review your work."
                : row.event_type === "campaign_deadline"
                  ? "Applications for one of your campaigns close within 24 hours. Review applicants before the listing closes."
                : row.event_type === "new_application"
                  ? "Review the application"
                : row.event_type === "application_withdrawn"
                  ? "Review the updated application"
                : row.event_type === "application_under_review"
                  ? "View campaign"
                : row.event_type === "application_passed"
                  ? "You weren’t selected for this campaign"
                : row.event_type === "completion_submitted"
                  ? "Review the Creator’s completed work"
                : row.event_type === "completion_approved"
                  ? "Open your deal conversation"
                : isCompletionDisputeNotification(row.event_type)
                  ? "Open the completion dispute"
                : row.event_type === "support_ticket_reply"
                  ? "Open your support case"
                : row.event_type === "deliverable_submitted"
                  ? "Review the submitted link"
                : row.event_type === "revision_requested"
                  ? "Open the deliverable and see Brand feedback"
                : row.event_type === "deliverable_approved"
                  ? "Open the approved deliverable"
                : "Open the campaign room"}</span>
              <time dateTime={row.created_at}>
                {new Date(row.created_at).toLocaleString()}
              </time>
            </span>
            <span className="visually-hidden">{row.read_at ? "Read" : "Unread"}</span>
          </button>
          {!row.read_at && <button type="button" className="notification-feed__mark-read"
            disabled={changingReadState || state === "more"}
            aria-label={readErrorId === row.notification_id
              ? `Retry marking ${eventCopy(row.event_type, role)} as read`
              : `Mark ${eventCopy(row.event_type, role)} as read`}
            onClick={() => void markRead(row)}>
            {markingReadId === row.notification_id ? "Saving…"
              : readErrorId === row.notification_id ? "Retry" : "Mark read"}
          </button>}
        </li>)}
      </ol>}
      {cursor && state !== "error" && <button type="button"
        className="notification-feed__more" disabled={state === "more" || changingReadState}
        onClick={() => void loadMore()}>
        {state === "more" ? "Loading more…" : state === "more_error"
          ? "Retry loading more" : "Load more"}
      </button>}
    </main>
    {navigation}
  </div>;
}
