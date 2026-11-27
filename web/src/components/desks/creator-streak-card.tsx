"use client";

import { useEffect } from "react";
import { useCreatorLoginStreak } from "@/components/desks/creator-progression-bootstrap";
import { useCreatorProgression } from "@/components/desks/creator-progression-provider";
import styles from "./creator-rank-path.module.css";

function days(value: number): string {
  return `${new Intl.NumberFormat("en-US").format(value)} ${value === 1 ? "day" : "days"}`;
}

function credits(value: number): string {
  return new Intl.NumberFormat("en-US").format(value);
}

export function CreatorStreakCard() {
  const progression = useCreatorProgression();
  const streak = useCreatorLoginStreak();
  const state = streak?.state ?? { status: "error" as const };

  const latestSnapshot = state.status === "ready" ? state.snapshot : null;
  useEffect(() => {
    if (latestSnapshot) void progression?.refresh().catch(() => undefined);
  }, [
    latestSnapshot?.local_date,
    latestSnapshot?.daily_credits_awarded,
    latestSnapshot?.weekly_bonus_credits_awarded,
    progression?.refresh,
  ]);

  const weekProgress = state.status === "ready"
    ? Math.min(100, Math.round(state.snapshot.checkins_this_week / 7 * 100))
    : 0;

  return <section className={`creator-streak-card ${styles.streakCard}`} aria-label="Creator check-in and streak" aria-busy={state.status === "loading"}>
    {state.status === "loading" ? <div className={styles.streakLoading} role="status">
      <span className={styles.streakLoadingLabel}>Checking in…</span>
      <span className={styles.streakLoadingBar} aria-hidden="true"/>
      <span className={styles.streakLoadingStats} aria-hidden="true"><i/><i/></span>
    </div>
      : state.status === "error" ? <div className="creator-streak-card__error" role="alert">
        <span className={styles.streakErrorMark} aria-hidden="true">!</span>
        <div className={styles.streakErrorCopy}>
          <strong>Streak unavailable</strong>
          <p>Check in again when the connection is back.</p>
        </div>
        <button type="button" onClick={streak?.retry} disabled={!streak}>Retry</button>
      </div>
      : <>
        <div className="creator-streak-card__heading" role="status" aria-live="polite">
          <span className={`creator-streak-card__icon ${styles.streakIcon}`} aria-hidden="true">
            <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.7"
              strokeLinecap="round" strokeLinejoin="round" focusable="false">
              <rect x="3.5" y="5" width="17" height="16" rx="2.5"/>
              <path d="M7.5 3.5v3M16.5 3.5v3M3.5 9h17m-12 5 2.3 2.3L17 12"/>
            </svg>
          </span>
        <div className={styles.streakHeadingCopy}>
            <p>Daily check-in</p>
            <h3>Checked in today</h3>
          </div>
        </div>
        <dl className="creator-streak-card__metrics">
          <div className={styles.streakMetricCurrent}><dt>Current streak</dt><dd>{days(state.snapshot.streak_days)}</dd></div>
          <div><dt>Longest streak</dt><dd>{days(state.snapshot.longest_streak_days)}</dd></div>
        </dl>
        <div className={styles.streakWeek}>
          <div className={styles.streakWeekHeading}>
            <span>This week</span>
            <span>{state.snapshot.checkins_this_week} / 7</span>
          </div>
          <div className={styles.streakWeekTrack} role="progressbar" aria-label="Check-ins this week"
            aria-valuemin={0} aria-valuemax={7} aria-valuenow={state.snapshot.checkins_this_week}
            aria-valuetext={`${state.snapshot.checkins_this_week} of 7 check-ins this week`}>
            <span style={{ width: `${weekProgress}%` }}/>
          </div>
        </div>
        {state.snapshot.daily_credits_awarded + state.snapshot.weekly_bonus_credits_awarded > 0 && <div className={`creator-streak-card__reward ${styles.streakReward}`}>
          <strong>+{credits(state.snapshot.daily_credits_awarded + state.snapshot.weekly_bonus_credits_awarded)} Credits</strong>
          <span>added today</span>
          {state.snapshot.weekly_bonus_credits_awarded > 0 && <small>
            {credits(state.snapshot.daily_credits_awarded)} daily + {credits(state.snapshot.weekly_bonus_credits_awarded)} milestone bonus
          </small>}
        </div>}
      </>}
  </section>;
}
