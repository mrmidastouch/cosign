"use client";

import { useEffect, useMemo, useState } from "react";
import Link from "next/link";
import { useRouter } from "next/navigation";
import { createBrowserSupabaseClient } from "@/lib/supabase/browser";
import {
  countMyUnreadNotifications, subscribeToMyNotificationChanges,
  type NotificationRole,
} from "@/lib/supabase/in-app-notifications";

export function NotificationEntryLink(props: {
  role: NotificationRole; href: string; userId: string;
}) {
  return <NotificationEntryLinkInstance key={`${props.role}:${props.userId}`} {...props}/>;
}

function NotificationEntryLinkInstance({ role, href, userId }: {
  role: NotificationRole; href: string; userId: string;
}) {
  const client = useMemo(() => createBrowserSupabaseClient(), []);
  const router = useRouter();
  const [unread, setUnread] = useState<number | null>(null);

  useEffect(() => {
    let active = true;
    let ownerSessionValid = false;
    let sequence = 0;
    let timer: number | null = null;
    let unsubscribe = () => {};
    const refresh = () => {
      if (!active || !ownerSessionValid || document.visibilityState !== "visible") return;
      const current = ++sequence;
      void countMyUnreadNotifications(client, role).then((count) => {
        if (active && ownerSessionValid && current === sequence) setUnread(count);
      }, () => {
        if (active && ownerSessionValid && current === sequence) setUnread(null);
      });
    };
    const scheduleRefresh = () => {
      if (!active || !ownerSessionValid || document.visibilityState !== "visible"
          || timer !== null) return;
      timer = window.setTimeout(() => {
        timer = null;
        refresh();
      }, 100);
    };
    unsubscribe = subscribeToMyNotificationChanges(
      client, userId, scheduleRefresh, scheduleRefresh, scheduleRefresh,
    );
    const { data: { subscription } } = client.auth.onAuthStateChange((_event, session) => {
      if (session?.user.id.toLowerCase() !== userId.toLowerCase()) {
        ownerSessionValid = false;
        sequence++;
        if (timer !== null) window.clearTimeout(timer);
        timer = null;
        unsubscribe();
        setUnread(null);
        router.replace("/");
        return;
      }
      ownerSessionValid = true;
      scheduleRefresh();
    });
    const onVisibility = () => {
      if (document.visibilityState === "visible") scheduleRefresh();
    };
    window.addEventListener("focus", scheduleRefresh);
    window.addEventListener("pageshow", scheduleRefresh);
    window.addEventListener("online", scheduleRefresh);
    document.addEventListener("visibilitychange", onVisibility);
    return () => {
      active = false;
      ownerSessionValid = false;
      sequence++;
      subscription.unsubscribe();
      unsubscribe();
      if (timer !== null) window.clearTimeout(timer);
      window.removeEventListener("focus", scheduleRefresh);
      window.removeEventListener("pageshow", scheduleRefresh);
      window.removeEventListener("online", scheduleRefresh);
      document.removeEventListener("visibilitychange", onVisibility);
    };
  }, [client, role, router, userId]);

  return <Link className="notification-feed__entry" href={href}
    aria-label={unread === null ? "Notifications"
      : `Notifications, ${unread} unread`}>
    <span>Notifications</span>
    {unread !== null && unread > 0 && <span
      className="notification-feed__entry-count" aria-hidden="true">
      {unread > 99 ? "99+" : unread}
    </span>}
  </Link>;
}
