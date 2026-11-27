"use client";

import { createContext, useCallback, useContext, useEffect, useMemo, useRef, useState, type ReactNode } from "react";
import { useRouter } from "next/navigation";
import { createBrowserSupabaseClient } from "@/lib/supabase/browser";
import { claimMyCreatorStreakCheckIn, type CreatorStreakSnapshot } from "@/lib/creator-streak";

const retryDelayMs = 30_000;

export type CreatorLoginStreakState =
  | { status: "loading" }
  | { status: "error" }
  | { status: "ready"; snapshot: CreatorStreakSnapshot };

type CreatorLoginStreakContextValue = {
  state: CreatorLoginStreakState;
  retry: () => void;
};

const CreatorLoginStreakContext = createContext<CreatorLoginStreakContextValue | null>(null);

export function useCreatorLoginStreak() {
  return useContext(CreatorLoginStreakContext);
}

/** Claims once for the authenticated Creator workspace and shares the result with its streak cards. */
export function CreatorProgressionBootstrap({ userId, children }: { userId: string; children: ReactNode }) {
  const [state, setState] = useState<CreatorLoginStreakState>({ status: "loading" });
  const claimRef = useRef<(force?: boolean) => void>(() => undefined);
  const router = useRouter();
  const retry = useCallback(() => claimRef.current(true), []);
  const value = useMemo(() => ({ state, retry }), [state, retry]);

  useEffect(() => {
    let active = true;
    let pending = false;
    let sessionMatchesOwner = false;
    let refreshRequested = false;
    let lastAttemptAt = 0;
    let retryTimer: number | null = null;
    let generation = 0;
    const client = createBrowserSupabaseClient();
    const expectedOwnerId = userId.toLowerCase();

    const invalidateOwnerSession = () => {
      if (refreshRequested) return;
      refreshRequested = true;
      sessionMatchesOwner = false;
      generation++;
      pending = false;
      if (retryTimer !== null) {
        window.clearTimeout(retryTimer);
        retryTimer = null;
      }
      setState({ status: "error" });
      router.refresh();
    };

    const claim = async (force = false) => {
      if (!active || pending || (!force && Date.now() - lastAttemptAt < retryDelayMs)) return;
      pending = true;
      lastAttemptAt = Date.now();
      const request = ++generation;
      // Keep the last confirmed snapshot on screen during reconnect/revalidation.
      setState((current) => current.status === "ready" ? current : { status: "loading" });
      try {
        const { data: before, error: beforeError } = await client.auth.getUser();
        if (!active || request !== generation) return;
        if (beforeError || before.user?.id.toLowerCase() !== expectedOwnerId) {
          invalidateOwnerSession();
          return;
        }
        sessionMatchesOwner = true;
        refreshRequested = false;

        const snapshot = await claimMyCreatorStreakCheckIn(client, expectedOwnerId);
        if (!active || request !== generation) return;
        const { data: after, error: afterError } = await client.auth.getUser();
        if (!active || request !== generation) return;
        if (afterError || after.user?.id.toLowerCase() !== expectedOwnerId) {
          invalidateOwnerSession();
          return;
        }
        setState({ status: "ready", snapshot });
        if (retryTimer !== null) {
          window.clearTimeout(retryTimer);
          retryTimer = null;
        }
      } catch {
        if (active && request === generation) {
          setState((current) => current.status === "ready" ? current : { status: "error" });
        }
        // Retry once in-page, then again on reconnect or when the page returns.
        if (active && request === generation && retryTimer === null) {
          retryTimer = window.setTimeout(() => {
            retryTimer = null;
            if (document.visibilityState === "visible" && navigator.onLine) {
              void claim(true);
            }
          }, retryDelayMs);
        }
      } finally {
        if (request === generation) pending = false;
      }
    };
    claimRef.current = (force = false) => { void claim(force); };

    const { data: { subscription } } = client.auth.onAuthStateChange((event, session) => {
      if (event === "INITIAL_SESSION") return;
      const nextOwnerId = session?.user.id.toLowerCase() ?? null;
      if (nextOwnerId !== expectedOwnerId) {
        invalidateOwnerSession();
        return;
      }
      if (!sessionMatchesOwner) {
        sessionMatchesOwner = true;
        refreshRequested = false;
        void claim(true);
      }
    });

    const retryWhenAvailable = () => {
      if (document.visibilityState === "visible" && navigator.onLine) void claim(true);
    };
    void claim();
    window.addEventListener("online", retryWhenAvailable);
    document.addEventListener("visibilitychange", retryWhenAvailable);
    return () => {
      active = false;
      generation++;
      claimRef.current = () => undefined;
      subscription.unsubscribe();
      if (retryTimer !== null) window.clearTimeout(retryTimer);
      window.removeEventListener("online", retryWhenAvailable);
      document.removeEventListener("visibilitychange", retryWhenAvailable);
    };
  }, [router, userId]);

  return <CreatorLoginStreakContext.Provider value={value}>{children}</CreatorLoginStreakContext.Provider>;
}
