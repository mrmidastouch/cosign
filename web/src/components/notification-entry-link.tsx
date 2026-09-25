"use client";

import { useEffect, useMemo, useState } from "react";
import Link from "next/link";
import { createBrowserSupabaseClient } from "@/lib/supabase/browser";
import {
  countMyUnreadNotifications, type NotificationRole,
} from "@/lib/supabase/in-app-notifications";

export function NotificationEntryLink({ role, href }: {
  role: NotificationRole; href: string;
}) {
  const client = useMemo(() => createBrowserSupabaseClient(), []);
  const [unread, setUnread] = useState<number | null>(null);

  useEffect(() => {
    let active = true;
    let sequence = 0;
    const refresh = () => {
      const current = ++sequence;
      void countMyUnreadNotifications(client, role).then((count) => {
        if (active && current === sequence) setUnread(count);
      }, () => {
        if (active && current === sequence) setUnread(null);
      });
    };
    const onVisibility = () => {
      if (document.visibilityState === "visible") refresh();
    };
    refresh();
    window.addEventListener("focus", refresh);
    document.addEventListener("visibilitychange", onVisibility);
    return () => {
      active = false;
      window.removeEventListener("focus", refresh);
      document.removeEventListener("visibilitychange", onVisibility);
    };
  }, [client, role]);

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
