"use client";

import {
  createContext, useCallback, useContext, useEffect, useMemo, useRef, useState,
  type ReactNode,
} from "react";
import { usePathname } from "next/navigation";
import { createBrowserSupabaseClient } from "@/lib/supabase/browser";
import {
  loadMyProductAnalyticsPreference, productAnalyticsRouteKey,
  recordMyProductAnalyticsEvent, subscribeToProductAnalyticsPreferenceChanges,
  type ProductAnalyticsEventName, type ProductAnalyticsRole,
} from "@/lib/supabase/product-analytics";

type ProductAnalyticsContextValue = {
  track: (
    eventName: Exclude<ProductAnalyticsEventName, "workspace_page_viewed">,
    idempotencyKey?: string,
  ) => void;
};

const ProductAnalyticsContext = createContext<ProductAnalyticsContextValue | null>(null);

function randomId() {
  return typeof crypto.randomUUID === "function"
    ? crypto.randomUUID()
    : (() => {
      const bytes = crypto.getRandomValues(new Uint8Array(16));
      bytes[6] = (bytes[6] & 0x0f) | 0x40;
      bytes[8] = (bytes[8] & 0x3f) | 0x80;
      const hex = Array.from(bytes, (value) => value.toString(16).padStart(2, "0")).join("");
      return `${hex.slice(0, 8)}-${hex.slice(8, 12)}-${hex.slice(12, 16)}-${hex.slice(16, 20)}-${hex.slice(20)}`;
    })();
}

function analyticsSessionId(userId: string, role: ProductAnalyticsRole): string {
  const key = `cosign:product-analytics-session:${role}:${userId}`;
  try {
    const current = window.sessionStorage.getItem(key);
    if (current) return current;
    const next = randomId();
    window.sessionStorage.setItem(key, next);
    return next;
  } catch {
    return randomId();
  }
}

export function ProductAnalyticsProvider({
  userId, role, children,
}: {
  userId: string;
  role: ProductAnalyticsRole;
  children: ReactNode;
}) {
  const client = useMemo(() => createBrowserSupabaseClient(), []);
  const pathname = usePathname();
  const ownerKey = `${role}:${userId}`;
  const [preference, setPreference] = useState<{
    ownerKey: string; enabled: boolean; loaded: boolean;
  }>({ ownerKey: "", enabled: false, loaded: false });
  const [session, setSession] = useState<{ ownerKey: string; id: string } | null>(null);
  const lastPageView = useRef<string | null>(null);
  const confirmedConsent = useRef<boolean | null>(null);
  const preferenceGeneration = useRef(0);
  // Operation IDs (message IDs, review request IDs, etc.) are useful for
  // suppressing duplicate analytics after an uncertain response, but must
  // never be sent as analytics event IDs. Keep an opaque random ID per
  // operation in memory instead.
  const analyticsEventIds = useRef(new Map<string, string>());
  const preferenceLoaded = preference.ownerKey === ownerKey && preference.loaded;
  const consented = preferenceLoaded && preference.enabled;
  const sessionId = session?.ownerKey === ownerKey ? session.id : null;

  useEffect(() => {
    setSession({ ownerKey, id: analyticsSessionId(userId, role) });
    setPreference({ ownerKey, enabled: false, loaded: false });
    lastPageView.current = null;
    confirmedConsent.current = null;
    analyticsEventIds.current.clear();
  }, [ownerKey, role, userId]);

  useEffect(() => {
    let active = true;
    const request = ++preferenceGeneration.current;
    void loadMyProductAnalyticsPreference(client)
      .then((preference) => {
        if (active && request === preferenceGeneration.current) {
          confirmedConsent.current = preference.enabled;
          setPreference({ ownerKey, enabled: preference.enabled, loaded: true });
        }
      })
      .catch(() => {
        // An absent migration, expired session, or unavailable preference
        // always fails closed. No event is sent without confirmed consent.
        if (active && request === preferenceGeneration.current) {
          confirmedConsent.current = false;
          setPreference({ ownerKey, enabled: false, loaded: true });
        }
      });
    return () => {
      active = false;
      if (request === preferenceGeneration.current) preferenceGeneration.current++;
    };
  }, [client, ownerKey, role, userId]);

  useEffect(() => subscribeToProductAnalyticsPreferenceChanges(userId, role, (enabled) => {
    preferenceGeneration.current++;
    if (confirmedConsent.current !== enabled) {
      confirmedConsent.current = enabled;
      lastPageView.current = null;
    }
    setPreference({ ownerKey, enabled, loaded: true });
  }), [ownerKey, role, userId]);

  const routeKey = productAnalyticsRouteKey(pathname, role);
  const track = useCallback((
    eventName: Exclude<ProductAnalyticsEventName, "workspace_page_viewed">,
    idempotencyKey?: string,
  ) => {
    if (!preferenceLoaded || !consented || !routeKey || !sessionId) return;
    const operationKey = idempotencyKey ? `${eventName}:${idempotencyKey}` : null;
    let eventId = operationKey ? analyticsEventIds.current.get(operationKey) : undefined;
    if (!eventId) {
      eventId = randomId();
      if (operationKey) {
        analyticsEventIds.current.set(operationKey, eventId);
        // Bound this map for long-lived app sessions.
        if (analyticsEventIds.current.size > 256) {
          const oldestKey = analyticsEventIds.current.keys().next().value;
          if (oldestKey) analyticsEventIds.current.delete(oldestKey);
        }
      }
    }
    void recordMyProductAnalyticsEvent(client, {
      eventId, sessionId, role, eventName, routeKey,
    }).catch(() => {});
  }, [client, consented, preferenceLoaded, role, routeKey, sessionId]);

  useEffect(() => {
    if (!preferenceLoaded || !consented || !routeKey || !sessionId) return;
    const view = `${pathname}:${routeKey}`;
    if (lastPageView.current === view) return;
    lastPageView.current = view;
    void recordMyProductAnalyticsEvent(client, {
      eventId: randomId(), sessionId, role,
      eventName: "workspace_page_viewed", routeKey,
    }).catch(() => {});
  }, [client, consented, pathname, preferenceLoaded, role, routeKey, sessionId]);

  const value = useMemo(() => ({ track }), [track]);
  return <ProductAnalyticsContext.Provider value={value}>{children}</ProductAnalyticsContext.Provider>;
}

export function useProductAnalytics() {
  return useContext(ProductAnalyticsContext);
}
