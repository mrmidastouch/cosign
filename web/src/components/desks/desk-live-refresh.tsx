"use client";

import { useEffect, useMemo, useState, type ReactNode } from "react";
import { useRouter } from "next/navigation";
import { createBrowserSupabaseClient } from "@/lib/supabase/browser";
import { subscribeToMyNotificationChanges } from "@/lib/supabase/in-app-notifications";

/** Gate server-loaded Desk data until the browser session confirms the same owner. */
export function DeskLiveRefresh({ userId, children }: { userId: string; children: ReactNode }) {
  const client = useMemo(() => createBrowserSupabaseClient(), []);
  const router = useRouter();
  const [ownerVerified, setOwnerVerified] = useState(false);

  useEffect(() => {
    let active = true;
    let ownerSessionValid = false;
    let sessionBlocked = false;
    let redirectStarted = false;
    let timer: number | null = null;
    let unsubscribe = () => {};

    const refresh = () => {
      timer = null;
      if (active && ownerSessionValid && document.visibilityState === "visible") {
        router.refresh();
      }
    };
    const scheduleRefresh = () => {
      if (!active || !ownerSessionValid || document.visibilityState !== "visible"
          || timer !== null) return;
      timer = window.setTimeout(refresh, 140);
    };
    const onVisibilityChange = () => {
      if (document.visibilityState === "visible") scheduleRefresh();
    };
    const blockMismatchedSession = () => {
      if (!active || sessionBlocked) return;
      sessionBlocked = true;
      ownerSessionValid = false;
      setOwnerVerified(false);
      if (timer !== null) window.clearTimeout(timer);
      timer = null;
      unsubscribe();
      if (!redirectStarted) {
        redirectStarted = true;
        router.replace("/");
      }
    };
    const onAuthChange = (_event: string, session: { user: { id: string } } | null) => {
      if (session?.user.id.toLowerCase() !== userId.toLowerCase()) {
        blockMismatchedSession();
        return;
      }
    };

    const { data: { subscription } } = client.auth.onAuthStateChange(onAuthChange);
    void client.auth.getUser().then(({ data, error }) => {
      if (!active || sessionBlocked) return;
      if (error || data.user?.id.toLowerCase() !== userId.toLowerCase()) {
        blockMismatchedSession();
        return;
      }
      ownerSessionValid = true;
      setOwnerVerified(true);
      unsubscribe = subscribeToMyNotificationChanges(
        client, userId, scheduleRefresh, scheduleRefresh, scheduleRefresh,
      );
      scheduleRefresh();
    }).catch(blockMismatchedSession);
    window.addEventListener("focus", scheduleRefresh);
    window.addEventListener("pageshow", scheduleRefresh);
    window.addEventListener("online", scheduleRefresh);
    document.addEventListener("visibilitychange", onVisibilityChange);

    return () => {
      active = false;
      ownerSessionValid = false;
      sessionBlocked = true;
      subscription.unsubscribe();
      unsubscribe();
      if (timer !== null) window.clearTimeout(timer);
      window.removeEventListener("focus", scheduleRefresh);
      window.removeEventListener("pageshow", scheduleRefresh);
      window.removeEventListener("online", scheduleRefresh);
      document.removeEventListener("visibilitychange", onVisibilityChange);
    };
  }, [client, router, userId]);

  return ownerVerified
    ? children
    : <div className="desk-unavailable" role="status" aria-live="polite"><p>Checking your account…</p></div>;
}
