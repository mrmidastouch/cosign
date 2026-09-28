"use client";

import { useEffect, useMemo, useRef, useState } from "react";
import Link from "next/link";
import { useRouter } from "next/navigation";
import { createBrowserSupabaseClient } from "@/lib/supabase/browser";
import {
  countMyUnreadNotifications, listMyNotificationPage,
  markMyNotificationRead,
  type InAppNotification, type NotificationCursor, type NotificationRole,
} from "@/lib/supabase/in-app-notifications";

function eventCopy(event: InAppNotification["event_type"], role: NotificationRole): string {
  if (event === "creator_friend_message") return "New friend message";
  if (event === "circle_invite") return "Circle invitation";
  if (event === "private_message") {
    return role === "creator" ? "New Brand message" : "New private reply";
  }
  if (event === "application_accepted") return "Your application was accepted";
  if (event === "new_application") return "New campaign applicant";
  if (event === "deliverable_submitted") return "A Creator submitted a deliverable";
  if (event === "revision_requested") return "Brand requested a revision";
  if (event === "deliverable_approved") return "Deliverable approved";
  if (event === "campaign_announcement") return "Campaign announcement";
  return "New campaign room message";
}

export function NotificationFeed({ role, backHref, preferencesHref, appearance = "system" }: {
  role: NotificationRole; backHref: string; preferencesHref?: string;
  appearance?: "light" | "dark" | "system";
}) {
  const client = useMemo(() => createBrowserSupabaseClient(), []);
  const router = useRouter();
  const [rows, setRows] = useState<InAppNotification[]>([]);
  const [cursor, setCursor] = useState<NotificationCursor | null>(null);
  const [state, setState] = useState<"loading" | "ready" | "error" | "more" | "more_error">("loading");
  const [unread, setUnread] = useState<number | null>(null);
  const [openingId, setOpeningId] = useState<string | null>(null);
  const [retry, setRetry] = useState(0);
  const generation = useRef(0);

  useEffect(() => {
    let active = true;
    const current = ++generation.current;
    listMyNotificationPage(client, role).then((page) => {
      if (!active || current !== generation.current) return;
      setRows(page.notifications);
      setCursor(page.nextCursor);
      setState("ready");
    }, () => {
      if (active && current === generation.current) setState("error");
    });
    countMyUnreadNotifications(client, role).then((count) => {
      if (active && current === generation.current) setUnread(count);
    }, () => {
      if (active && current === generation.current) setUnread(null);
    });
    return () => { active = false; };
  }, [client, role, retry]);

  async function loadMore() {
    if (!cursor || state === "more") return;
    const current = generation.current;
    setState("more");
    try {
      const page = await listMyNotificationPage(client, role, { before: cursor });
      if (current !== generation.current) return;
      setRows((previous) => {
        const seen = new Set(previous.map((row) => row.notification_id));
        return [...previous, ...page.notifications.filter((row) =>
          !seen.has(row.notification_id))];
      });
      setCursor(page.nextCursor);
      setState("ready");
    } catch {
      if (current === generation.current) setState("more_error");
    }
  }

  async function open(row: InAppNotification) {
    if (openingId) return;
    setOpeningId(row.notification_id);
    if (!row.read_at) {
      try {
        const readAt = await markMyNotificationRead(client, row.notification_id);
        setRows((previous) => previous.map((item) =>
          item.notification_id === row.notification_id
            ? { ...item, read_at: readAt } : item));
        setUnread((previous) => previous === null ? null : Math.max(0, previous - 1));
      } catch {
        // Navigation remains available; the server badge will reconcile.
      }
    }
    router.push(row.target_path);
    setOpeningId(null);
  }

  return <div className={`notification-feed notification-feed--${appearance}`}>
    <header className="notification-feed__header">
      <Link href={backHref} aria-label="Back">‹</Link>
      <div><h1>{role === "creator" ? "Creator" : "Brand"} notifications</h1>
        <p>{unread === null ? "Unread count unavailable"
          : `${unread} unread`}</p>
      </div>
      {preferencesHref && <Link href={preferencesHref} className="notification-feed__preferences">
        Preferences
      </Link>}
    </header>
    <main className="notification-feed__main">
      {state === "loading" && <p className="notification-feed__status">Loading notifications…</p>}
      {state === "error" && <div className="notification-feed__status" role="alert">
        <p>Notifications could not load.</p>
        <button type="button" onClick={() => {
          setState("loading");
          setRetry((value) => value + 1);
        }}>Try again</button>
      </div>}
      {state !== "loading" && state !== "error" && rows.length === 0 &&
        <p className="notification-feed__status">No notifications yet.</p>}
      {state !== "loading" && state !== "error" && <ol className="notification-feed__list">
        {rows.map((row) => <li key={row.notification_id}>
          <button type="button" className={row.read_at
            ? "notification-feed__row" : "notification-feed__row is-unread"}
            disabled={openingId !== null}
            onClick={() => void open(row)}>
            <span className="notification-feed__dot" aria-hidden="true" />
            <span className="notification-feed__body">
              <strong>{eventCopy(row.event_type, role)}</strong>
              <span>{row.event_type === "creator_friend_message"
                ? "Open your private friend conversation"
                : row.event_type === "circle_invite"
                ? "Review and respond to your Circle invitation"
                : row.event_type === "private_message"
                ? "Open the private conversation"
                : row.event_type === "new_application"
                  ? "Review the application"
                : row.event_type === "deliverable_submitted"
                  ? "Review the submitted link"
                : row.event_type === "revision_requested"
                  ? "Open the deliverable and see Brand feedback"
                : row.event_type === "deliverable_approved"
                  ? "Open the approved deliverable"
                : "Open the campaign room"}</span>
            </span>
            <time dateTime={row.created_at}>
              {new Date(row.created_at).toLocaleString()}
            </time>
            <span className="visually-hidden">{row.read_at ? "Read" : "Unread"}</span>
          </button>
        </li>)}
      </ol>}
      {cursor && state !== "error" && <button type="button"
        className="notification-feed__more" disabled={state === "more"}
        onClick={() => void loadMore()}>
        {state === "more" ? "Loading more…" : state === "more_error"
          ? "Retry loading more" : "Load more"}
      </button>}
    </main>
  </div>;
}
