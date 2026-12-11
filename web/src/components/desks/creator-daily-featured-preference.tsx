"use client";

import { useCallback, useEffect, useMemo, useRef, useState } from "react";
import { createBrowserSupabaseClient } from "@/lib/supabase/browser";
import {
  loadDailyFeaturedPreferenceForOwner,
  saveDailyFeaturedPreferenceForOwner,
} from "@/lib/supabase/daily-featured-preference";
import styles from "./creator-office.module.css";

type PreferenceServices = {
  load: () => Promise<boolean>;
  save: (optedIn: boolean) => Promise<boolean>;
};

type PreferenceState = "loading" | "ready" | "saving" | "error";

export function CreatorDailyFeaturedPreference({ userId }: { userId: string }) {
  const client = useMemo(() => createBrowserSupabaseClient(), []);
  const services = useMemo<PreferenceServices>(() => ({
    load: () => loadDailyFeaturedPreferenceForOwner(client, userId),
    save: (optedIn) => saveDailyFeaturedPreferenceForOwner(client, userId, optedIn),
  }), [client, userId]);
  return <DailyFeaturedPreference key={userId} services={services}/>;
}

export function DailyFeaturedPreference({ services }: { services: PreferenceServices }) {
  const [optedIn, setOptedIn] = useState<boolean | null>(null);
  const [state, setState] = useState<PreferenceState>("loading");
  const [errorKind, setErrorKind] = useState<"load" | "save">("load");
  const [pendingChoice, setPendingChoice] = useState<boolean | null>(null);
  const [message, setMessage] = useState<string | null>(null);
  const operation = useRef(0);

  const load = useCallback(async () => {
    const operationId = ++operation.current;
    setState("loading");
    setErrorKind("load");
    setMessage(null);
    setPendingChoice(null);
    try {
      const value = await services.load();
      if (operation.current !== operationId) return;
      setOptedIn(value);
      setState("ready");
    } catch {
      if (operation.current !== operationId) return;
      setMessage("Your discovery preference couldn’t load.");
      setState("error");
    }
  }, [services]);

  useEffect(() => {
    void load();
    return () => { operation.current += 1; };
  }, [load]);

  const save = useCallback(async (nextChoice: boolean) => {
    if (state === "saving" || optedIn === null) return;
    const operationId = ++operation.current;
    setPendingChoice(nextChoice);
    setState("saving");
    setErrorKind("save");
    setMessage(null);
    try {
      const confirmed = await services.save(nextChoice);
      if (operation.current !== operationId) return;
      setOptedIn(confirmed);
      setPendingChoice(null);
      setMessage(confirmed
        ? "You’re included in the daily Creator rotation. You can change this any time."
        : "You’re opted out of the daily Creator rotation.");
      setState("ready");
      return;
    } catch {
      if (operation.current !== operationId) return;
    }

    // A request can time out after the server has saved it. Read the preference
    // back before deciding whether to report success or offer the same retry.
    try {
      const current = await services.load();
      if (operation.current !== operationId) return;
      setOptedIn(current);
      if (current === nextChoice) {
        setPendingChoice(null);
        setMessage("Your choice was saved. You can change this any time.");
        setState("ready");
        return;
      }
    } catch {
      if (operation.current !== operationId) return;
    }

    if (operation.current !== operationId) return;
    setMessage("We couldn’t confirm this change. Your saved setting is shown; try again to repeat the same choice.");
    setState("error");
  }, [optedIn, services, state]);

  function retry() {
    if (state === "loading" || state === "saving") return;
    if (errorKind === "save" && pendingChoice !== null) {
      void save(pendingChoice);
    } else {
      void load();
    }
  }

  return <section className={styles.featuredPreference} aria-labelledby="daily-featured-title"
    aria-busy={state === "loading" || state === "saving"}>
    <div className={styles.featuredPreferenceCopy}>
      <h3 id="daily-featured-title">Daily featured rotation</h3>
      <p>Published profiles rotate evenly; popularity doesn’t affect placement. You can change your choice at any time.</p>
    </div>
    {state === "loading" && <p className={styles.featuredPreferenceStatus} role="status">Loading your preference…</p>}
    {state === "saving" && <p className={styles.featuredPreferenceStatus} role="status">Saving your choice…</p>}
    {state === "error" && <div className={styles.featuredPreferenceError} role="alert">
      <p>{message}</p>
      <button type="button" onClick={retry}>Try again</button>
    </div>}
    {state === "ready" && optedIn !== null && <div className={styles.featuredPreferenceControl}>
      <span className={styles.featuredPreferenceValue}>{optedIn ? "Opted in" : "Opted out"}</span>
      <button type="button" role="switch" aria-label="Include my published Creator profile in daily featured rotation"
        aria-checked={optedIn}
        className={optedIn ? styles.featuredPreferenceSwitchOn : styles.featuredPreferenceSwitch}
        onClick={() => { void save(!optedIn); }}>
        <span aria-hidden="true"/>
      </button>
    </div>}
    {message && state === "ready" && <p className={styles.featuredPreferenceStatus} role="status" aria-live="polite">{message}</p>}
  </section>;
}
