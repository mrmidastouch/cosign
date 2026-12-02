"use client";

import { useCallback, useEffect, useMemo, useRef, useState } from "react";
import { AuthenticatedOwnerFence } from "@/lib/authenticated-owner-fence";
import { createBrowserSupabaseClient } from "@/lib/supabase/browser";
import { OwnerSessionMismatchError, runWithOwnerAccess } from "@/lib/supabase/owner-access";
import {
  loadMyProductAnalyticsPreference, publishProductAnalyticsPreferenceChange,
  saveMyProductAnalyticsPreference,
  type ProductAnalyticsPreference,
  type ProductAnalyticsRole,
} from "@/lib/supabase/product-analytics";
import styles from "./product-analytics-settings.module.css";

type SaveAttempt = {
  enabled: boolean;
  expectedVersion: number;
  requestId: string;
};

type Services = {
  load: () => Promise<ProductAnalyticsPreference>;
  save: (attempt: SaveAttempt) => Promise<ProductAnalyticsPreference>;
};

type AuthSource = {
  subscribe: (callback: (event: string, userId: string | null) => void) => () => void;
};

type Phase = "checking" | "loading" | "ready" | "error";

function AnalyticsPageHeading() {
  return <header className={styles.heading}>
    <h1 id="product-analytics-title">Usage analytics</h1>
    <p>Help us understand which workspace areas and campaign steps are useful.</p>
  </header>;
}

function isStalePreferenceError(error: unknown) {
  return typeof error === "object" && error !== null && "message" in error
    && typeof error.message === "string"
    && error.message.includes("stale_product_analytics_preference");
}

export function ProductAnalyticsSettings({ userId, role }: {
  userId: string;
  role: ProductAnalyticsRole;
}) {
  const client = useMemo(() => createBrowserSupabaseClient(), []);
  const services = useMemo<Services>(() => ({
    load: () => runWithOwnerAccess(client, userId, (ownerClient) =>
      loadMyProductAnalyticsPreference(ownerClient)),
    save: (attempt) => runWithOwnerAccess(client, userId, (ownerClient) =>
      saveMyProductAnalyticsPreference(ownerClient, attempt)),
  }), [client, userId]);
  const authSource = useMemo<AuthSource>(() => ({
    subscribe(callback) {
      const { data: listener } = client.auth.onAuthStateChange((event, session) => {
        callback(event, session?.user.id ?? null);
      });
      return () => listener.subscription.unsubscribe();
    },
  }), [client]);

  return <AnalyticsPreferenceEditor key={`${userId.toLowerCase()}:${role}`}
    userId={userId} role={role} services={services} authSource={authSource}/>;
}

function AnalyticsPreferenceEditor({ userId, role, services, authSource }: {
  userId: string;
  role: ProductAnalyticsRole;
  services: Services;
  authSource: AuthSource;
}) {
  const expectedUserId = userId.toLowerCase();
  const ownerFence = useMemo(() => new AuthenticatedOwnerFence(), []);
  const authMatchesRef = useRef(false);
  const authInitializedRef = useRef(false);
  const redirectingRef = useRef(false);
  const [saved, setSaved] = useState<ProductAnalyticsPreference | null>(null);
  const [enabled, setEnabled] = useState(false);
  const [attempt, setAttempt] = useState<SaveAttempt | null>(null);
  const [phase, setPhase] = useState<Phase>("checking");
  const [saving, setSaving] = useState(false);
  const [message, setMessage] = useState<string | null>(null);

  const redirectToSignIn = useCallback(() => {
    authMatchesRef.current = false;
    ownerFence.setOwner(null);
    setSaved(null);
    setEnabled(false);
    setAttempt(null);
    setSaving(false);
    setMessage(null);
    setPhase("checking");
    if (redirectingRef.current) return;
    redirectingRef.current = true;
    const next = `${window.location.pathname}${window.location.search}`;
    window.location.replace(`/auth?mode=signin&next=${encodeURIComponent(next)}`);
  }, [ownerFence]);

  const load = useCallback(async () => {
    const read = ownerFence.begin(expectedUserId);
    if (!authMatchesRef.current || !read) return;
    setPhase("loading");
    setMessage(null);
    try {
      const preference = await services.load();
      if (!ownerFence.isCurrent(read, expectedUserId)) return;
      setSaved(preference);
      setEnabled(preference.enabled);
      setAttempt(null);
      setPhase("ready");
    } catch (error) {
      if (!ownerFence.isCurrent(read, expectedUserId)) return;
      if (error instanceof OwnerSessionMismatchError) {
        redirectToSignIn();
        return;
      }
      setPhase("error");
      setMessage("Usage settings are unavailable right now. Try again later.");
    }
  }, [expectedUserId, ownerFence, redirectToSignIn, services]);

  useEffect(() => {
    const unsubscribe = authSource.subscribe((event, activeUserId) => {
      if (event === "INITIAL_SESSION") authInitializedRef.current = true;
      else if (!authInitializedRef.current) return;

      const matchesOwner = activeUserId?.toLowerCase() === expectedUserId;
      if (!matchesOwner) {
        redirectToSignIn();
        return;
      }

      if (authMatchesRef.current) return;
      ownerFence.setOwner(activeUserId);
      authMatchesRef.current = true;
      redirectingRef.current = false;
      // Defer auth-backed work until Supabase releases its auth callback lock.
      queueMicrotask(() => { void load(); });
    });
    return () => {
      authMatchesRef.current = false;
      ownerFence.setOwner(null);
      unsubscribe();
    };
  }, [authSource, expectedUserId, load, ownerFence, redirectToSignIn]);

  const reload = useCallback(async () => {
    if (phase === "loading" || saving || !authMatchesRef.current) return;
    await load();
  }, [load, phase, saving]);

  async function persist(saveAttempt: SaveAttempt) {
    const read = ownerFence.begin(expectedUserId);
    if (!authMatchesRef.current || !read || !saved || phase !== "ready") return;
    setSaving(true);
    setMessage(null);
    try {
      const confirmed = await services.save(saveAttempt);
      if (!ownerFence.isCurrent(read, expectedUserId)) return;
      setSaved(confirmed);
      setEnabled(confirmed.enabled);
      setAttempt(null);
      publishProductAnalyticsPreferenceChange({
        type: "product_analytics_preference_changed",
        userId: expectedUserId,
        role,
        enabled: confirmed.enabled,
      });
      setMessage(confirmed.enabled
        ? "Usage analytics is on. You can turn it off here at any time."
        : "Usage analytics is off, and events stored for your account were removed.");
    } catch (error) {
      if (!ownerFence.isCurrent(read, expectedUserId)) return;
      if (error instanceof OwnerSessionMismatchError) {
        redirectToSignIn();
      } else if (isStalePreferenceError(error)) {
        setAttempt(null);
        await load();
        if (ownerFence.isCurrent(read, expectedUserId)) {
          setMessage("This preference changed on another device. We loaded the latest setting.");
        }
      } else if (typeof error === "object" && error !== null && "code" in error && error.code === "PGRST202") {
        setAttempt(null);
        setMessage("This setting can’t be saved until this environment is updated. Your saved preference has not changed.");
      } else {
        setAttempt(saveAttempt);
        setMessage("We couldn’t confirm this change. Retry to send the same request, or reload the saved setting.");
      }
    } finally {
      if (ownerFence.isCurrent(read, expectedUserId)) setSaving(false);
    }
  }

  function save() {
    if (saving || phase !== "ready" || !saved) return;
    const saveAttempt = attempt ?? {
      enabled,
      expectedVersion: saved.version,
      requestId: crypto.randomUUID(),
    };
    setAttempt(saveAttempt);
    void persist(saveAttempt);
  }

  if (phase === "checking") {
    return <section className={styles.settings} role="status">Checking your sign-in…</section>;
  }
  if (phase === "loading") {
    return <section className={styles.settings} role="status">Loading your preference…</section>;
  }
  if (phase === "error") {
    return <section className={styles.settings} aria-labelledby="product-analytics-title">
      <AnalyticsPageHeading/>
      <p role="alert">{message || "Usage settings are unavailable right now."}</p>
      <button className={styles.secondary} type="button" disabled={saving}
        onClick={() => { void reload(); }}>Reload preference</button>
    </section>;
  }

  const changed = saved !== null && enabled !== saved.enabled;
  return <section className={styles.settings} aria-labelledby="product-analytics-title">
    <AnalyticsPageHeading/>

    <article className={styles.card}>
      <div className={styles.preferenceHeader}>
        <div>
          <h2>Share limited usage events</h2>
          <p>Off by default. Turning this off removes the events stored for your account.</p>
        </div>
        <label className={styles.toggle}>
          <span>Allow usage analytics</span>
          <input type="checkbox" checked={enabled} disabled={saving || attempt !== null}
            onChange={(event) => { setEnabled(event.target.checked); setMessage(null); }}/>
        </label>
      </div>
      <details className={styles.details}>
        <summary>Privacy details</summary>
        <div className={styles.copy}>
          <p>If you opt in, Cosign stores workspace page categories and a small set of completed actions with your account, role, and a temporary browser-session ID. Staff only see grouped results, never individual event records.</p>
          <p>We do not collect message text, campaign or deal IDs, payment details, authentication tokens, raw page URLs, or social performance metrics. Staff can only view grouped results with at least five contributing accounts.</p>
          <p>Usage analytics does not affect Creator discovery or your campaign experience.</p>
        </div>
      </details>
      {message && <p className={styles.message} role="status">{message}</p>}
      <button className={styles.primary} type="button" disabled={saving || !changed}
        onClick={save}>{saving ? "Saving…" : attempt ? "Retry same change" : "Save preference"}</button>
    </article>
  </section>;
}
