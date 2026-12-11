"use client";

import Link from "next/link";
import { useCallback, useEffect, useMemo, useRef, useState } from "react";
import { createBrowserSupabaseClient } from "@/lib/supabase/browser";
import {
  loadDailyFeaturedCreatorsForOwner,
  type DailyFeaturedCreator,
} from "@/lib/supabase/daily-featured-creators";
import styles from "./creator-office.module.css";

type LoadState =
  | { kind: "loading" }
  | { kind: "loaded"; creators: DailyFeaturedCreator[] }
  | { kind: "failed" };

export function CreatorDailyFeaturedCreators({ userId }: { userId: string }) {
  return <DailyFeaturedCreatorsForOwner key={userId} userId={userId}/>;
}

function DailyFeaturedCreatorsForOwner({ userId }: { userId: string }) {
  const client = useMemo(() => createBrowserSupabaseClient(), []);
  const [state, setState] = useState<LoadState>({ kind: "loading" });
  const generation = useRef(0);
  const loadedUtcDay = useRef<string | null>(null);
  const inFlightUtcDay = useRef<string | null>(null);

  const load = useCallback(async () => {
    const request = ++generation.current;
    const requestedUtcDay = new Date().toISOString().slice(0, 10);
    inFlightUtcDay.current = requestedUtcDay;
    setState({ kind: "loading" });
    try {
      const creators = await loadDailyFeaturedCreatorsForOwner(client, userId);
      if (generation.current !== request) return;
      loadedUtcDay.current = requestedUtcDay;
      setState({ kind: "loaded", creators });
    } catch {
      if (generation.current !== request) return;
      setState({ kind: "failed" });
    } finally {
      if (generation.current === request) inFlightUtcDay.current = null;
    }
  }, [client, userId]);

  const refreshForUtcDayChange = useCallback(() => {
    if (document.visibilityState !== "visible") return;
    const today = new Date().toISOString().slice(0, 10);
    if (loadedUtcDay.current && loadedUtcDay.current !== today && inFlightUtcDay.current !== today) {
      void load();
    }
  }, [load]);

  useEffect(() => {
    void load();
    return () => { generation.current += 1; };
  }, [load]);

  useEffect(() => {
    document.addEventListener("visibilitychange", refreshForUtcDayChange);
    window.addEventListener("focus", refreshForUtcDayChange);
    return () => {
      document.removeEventListener("visibilitychange", refreshForUtcDayChange);
      window.removeEventListener("focus", refreshForUtcDayChange);
    };
  }, [refreshForUtcDayChange]);

  useEffect(() => {
    refreshForUtcDayChange();
  }, [refreshForUtcDayChange, state]);

  return <section className={styles.dailyFeaturedSection} aria-labelledby="daily-featured-creators-title"
    aria-busy={state.kind === "loading"}>
    <div className={styles.dailyFeaturedHeading}>
      <div>
        <h2 id="daily-featured-creators-title">Featured today</h2>
      </div>
      <p>Up to three published profiles rotate daily. Popularity and paid placement don’t affect selection.</p>
    </div>

    {state.kind === "loading" && <p className={styles.dailyFeaturedStatus} role="status">
      Loading today’s featured profiles…
    </p>}

    {state.kind === "failed" && <div className={styles.dailyFeaturedFailure} role="alert">
      <p>Today’s featured profiles couldn’t load.</p>
      <button type="button" onClick={() => { void load(); }}>Try again</button>
    </div>}

    {state.kind === "loaded" && state.creators.length === 0 && <div className={styles.dailyFeaturedEmpty} role="status">
      <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.6"
        strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
        <path d="m12 3 2.7 5.5 6.1.9-4.4 4.3 1 6.1-5.4-2.9-5.4 2.9 1-6.1-4.4-4.3 6.1-.9z"/>
      </svg>
      <p>No Creator profiles are featured today. Check back tomorrow.</p>
    </div>}

    {state.kind === "loaded" && state.creators.length > 0 && <ol className={styles.dailyFeaturedList}>
      {state.creators.map((creator, index) => {
        const rawContext = creator.niches[0] || creator.experience || creator.campaignTypes[0] || creator.bio?.trim() || null;
        const context = rawContext?.replace(/_/g, " ").replace(/\s+/g, " ").trim();
        return <li key={creator.handle}>
          <span className={styles.dailyFeaturedNumber} aria-hidden="true">{String(index + 1).padStart(2, "0")}</span>
          <div className={styles.dailyFeaturedIdentity}>
            <h3>{creator.displayName}</h3>
            <p>@{creator.handle}</p>
          </div>
          {context && <p className={styles.dailyFeaturedContext}>{context.slice(0, 72)}</p>}
          <Link className={styles.dailyFeaturedLink} href={`/profiles/${encodeURIComponent(creator.handle)}`}>
            View profile <span aria-hidden="true">→</span>
          </Link>
        </li>;
      })}
    </ol>}
  </section>;
}
