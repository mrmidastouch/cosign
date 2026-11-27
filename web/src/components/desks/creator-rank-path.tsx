"use client";

import Link from "next/link";
import { useRouter } from "next/navigation";
import { useEffect, useMemo, useRef, useState } from "react";
import { CreatorProgressionProvider, useCreatorProgression } from "@/components/desks/creator-progression-provider";
import { CreatorStreakCard } from "@/components/desks/creator-streak-card";
import { WorkspacePageHeading } from "@/components/desks/workspace-page-heading";
import type { CreatorRankMilestone, CreatorRankPathSnapshot } from "@/lib/creator-rank-path";
import { createBrowserSupabaseClient } from "@/lib/supabase/browser";
import styles from "./creator-rank-path.module.css";

const number = new Intl.NumberFormat("en-US");
const compactNumber = new Intl.NumberFormat("en-US", { notation: "compact", maximumFractionDigits: 1 });
const ringRadius = 52;

function RankPathChart({
  nextRank,
  progressRatio,
  creditsInProgress,
  progressRange,
  creditsToNextRank,
  balance,
}: {
  nextRank: CreatorRankMilestone;
  progressRatio: number;
  creditsInProgress: number;
  progressRange: number;
  creditsToNextRank: number;
  balance: number;
}) {
  const endRadians = (-90 + progressRatio * 360) * Math.PI / 180;
  const tipX = 64 + ringRadius * Math.cos(endRadians);
  const tipY = 64 + ringRadius * Math.sin(endRadians);
  const progressAngle = progressRatio * 360;
  const progressBackground = `conic-gradient(from -90deg, var(--office-chart-active-start) 0deg, var(--office-chart-active-mid) ${progressAngle * 0.58}deg, var(--office-chart-active-end) ${progressAngle}deg, var(--office-chart-track) ${progressAngle}deg 360deg)`;
  const valueText = `${number.format(creditsInProgress)} of ${number.format(progressRange)} Credits toward ${nextRank.display_name}; ${number.format(creditsToNextRank)} Credits remain. Current balance: ${number.format(balance)} Credits.`;
  const centerValue = compactNumber.format(creditsToNextRank);

  return <div className={styles.progressRing}
    role="progressbar"
    aria-label={`Credits remaining to ${nextRank.display_name}`}
    aria-valuemin={0} aria-valuemax={progressRange} aria-valuenow={creditsInProgress}
    aria-valuetext={valueText}>
    <span className={styles.progressVisual} aria-hidden="true"
      style={{ background: progressBackground }}/>
    {progressRatio > 0 && <span className={styles.progressTipHalo}
      style={{ left: `${tipX / 128 * 100}%`, top: `${tipY / 128 * 100}%` }} aria-hidden="true">
      <span className={styles.progressTip}/>
    </span>}
    <span className={styles.progressRingCenter} aria-hidden="true">
      <strong>{centerValue}</strong>
      <small>Credits left</small>
    </span>
  </div>;
}

export function CreatorRankPath({
  userId,
  snapshot,
  appearance,
}: {
  userId: string;
  snapshot: CreatorRankPathSnapshot | null;
  appearance: "light" | "dark" | "system";
}) {
  const client = useMemo(() => createBrowserSupabaseClient(), []);
  const router = useRouter();
  const [sessionOwner, setSessionOwner] = useState<string | null>(null);
  const [sessionChecked, setSessionChecked] = useState(false);
  const redirecting = useRef(false);
  const themeClass = appearance === "dark" ? styles.dark : appearance === "system" ? styles.system : styles.light;

  useEffect(() => {
    let active = true;
    const expectedOwner = userId.toLowerCase();
    setSessionChecked(false);
    redirecting.current = false;
    const { data: { subscription } } = client.auth.onAuthStateChange((_event, session) => {
      if (!active) return;
      if (session?.user.id.toLowerCase() === expectedOwner) {
        redirecting.current = false;
        setSessionOwner(session.user.id);
        setSessionChecked(true);
        return;
      }

      setSessionOwner(null);
      setSessionChecked(true);
      if (redirecting.current) return;
      redirecting.current = true;
      const next = `${window.location.pathname}${window.location.search}`;
      router.replace(`/auth?mode=signin&next=${encodeURIComponent(next)}`);
    });
    return () => {
      active = false;
      subscription.unsubscribe();
    };
  }, [client, router, userId]);

  if (!sessionChecked || sessionOwner?.toLowerCase() !== userId.toLowerCase()) {
    return <div className={`${styles.shell} ${themeClass} role-desk role-desk--creator role-desk--${appearance}`}>
      <header className={`${styles.topbar} role-desk__header`}>
        <Link href="/" aria-label="Cosign home"><img src="/cosign-wordmark-aligned.png" alt="Cosign"/></Link>
        <span className="role-desk__role">Creator Office</span>
      </header>
      <main className={styles.main} role={sessionChecked ? "alert" : "status"}>
        <p>{sessionChecked
          ? "Your sign-in changed. Sign in again to view Creator progress."
          : "Checking your sign-in…"}</p>
      </main>
    </div>;
  }

  return <CreatorProgressionProvider mode="rank-path" userId={userId} rankPath={snapshot}>
    <CreatorRankPathContent snapshot={snapshot} appearance={appearance}/>
  </CreatorProgressionProvider>;
}

function CreatorRankPathContent({
  snapshot,
  appearance,
}: {
  snapshot: CreatorRankPathSnapshot | null;
  appearance: "light" | "dark" | "system";
}) {
  const [retrying, setRetrying] = useState(false);
  const progressionState = useCreatorProgression();
  const currentSnapshot = progressionState?.rankPath ?? snapshot;
  const themeClass = appearance === "dark" ? styles.dark : appearance === "system" ? styles.system : styles.light;
  const currentRank = currentSnapshot?.rank_path.find((rank) => rank.status === "current") ?? null;
  const nextRank = currentSnapshot?.rank_path.find((rank) => rank.status === "upcoming") ?? null;
  const privateAccessUnlock = currentSnapshot?.private_campaign_access ? null
    : currentSnapshot?.rank_path.find((rank) => rank.status === "upcoming" && rank.private_campaign_access);
  const progressStart = currentRank?.credits_required ?? 0;
  const progressRange = nextRank ? nextRank.credits_required - progressStart : 0;
  const creditsInProgress = currentSnapshot ? Math.max(0, currentSnapshot.credits_balance - progressStart) : 0;
  const progressRatio = currentSnapshot && nextRank && progressRange > 0
    ? Math.min(1, Math.max(0, creditsInProgress / progressRange))
    : null;
  const creditsToNextRank = currentSnapshot && nextRank
    ? nextRank.credits_required - currentSnapshot.credits_balance
    : null;

  return <div className={`${styles.shell} ${themeClass} role-desk role-desk--creator role-desk--${appearance}`}>
    <header className={`${styles.topbar} role-desk__header`}>
      <Link href="/" aria-label="Cosign home"><img src="/cosign-wordmark-aligned.png" alt="Cosign"/></Link>
      <span className="role-desk__role">Creator Office</span>
      <Link className={styles.back} href="/app/creator/office"><span aria-hidden="true">←</span> Back to Office</Link>
    </header>
    <main className={styles.main} aria-labelledby="creator-rank-path-title">
      <section className={styles.hero} aria-labelledby="creator-rank-path-title">
        <div className={styles.heroCopy}>
          <WorkspacePageHeading id="creator-rank-path-title" className={styles.heroHeading}
            eyebrow="Creator progression" title="Your rank path"
            description="Ranks move with Credits recorded from verified activity on Cosign."/>
          <p className={styles.verifiedNote}>
            <svg viewBox="0 0 20 20" aria-hidden="true" focusable="false"><path d="m4.5 10.2 3.4 3.3 7.7-7.7"/></svg>
            Server-verified progress
          </p>
        </div>

        {currentSnapshot ? <section className={styles.progressPanel} aria-label="Current Creator rank progress">
          <div className={styles.balanceHeading}>
            <span className={styles.balanceIcon} aria-hidden="true">
              <svg viewBox="0 0 24 24" focusable="false"><ellipse cx="12" cy="6" rx="7.5" ry="3.5"/><path d="M4.5 6v5c0 1.9 3.4 3.5 7.5 3.5s7.5-1.6 7.5-3.5V6M4.5 11v5c0 1.9 3.4 3.5 7.5 3.5s7.5-1.6 7.5-3.5v-5"/></svg>
            </span>
            <span>Cosign Credits</span>
            {currentRank && nextRank && <span className={styles.currentRankTag}>{currentRank.display_name}</span>}
          </div>
            <strong className={styles.balanceValue}>{number.format(currentSnapshot.credits_balance)}</strong>
          <span className={styles.balanceCaption}>current verified balance</span>

          {nextRank && progressRatio !== null && creditsToNextRank !== null ? <div className={styles.nextRank}>
            <RankPathChart nextRank={nextRank}
              progressRatio={progressRatio} creditsToNextRank={creditsToNextRank}
              balance={currentSnapshot.credits_balance}
              creditsInProgress={creditsInProgress} progressRange={progressRange}/>
            <div className={styles.nextRankCopy}>
              <p className={styles.nextRankEyebrow}>Next rank</p>
              <h2>{nextRank.display_name}</h2>
              <p><strong>{number.format(creditsToNextRank)} Credits to go</strong></p>
              <small>{number.format(progressStart)} to {number.format(nextRank.credits_required)} verified Credits</small>
            </div>
          </div> : currentRank ? <div className={`${styles.nextRank} ${styles.nextRankComplete}`}>
            <span className={styles.progressRing} aria-hidden="true">
              <span className={styles.progressRingCenter}><strong>✓</strong><small>highest rank</small></span>
            </span>
            <div className={styles.nextRankCopy}>
              <p className={styles.nextRankEyebrow}>Highest rank</p>
              <h2>{currentRank.display_name}</h2>
              <p><strong>Highest configured rank reached</strong></p>
            </div>
          </div> : <div className={styles.noRankConfigured} role="status" aria-live="polite">
            <strong>No rank thresholds are configured.</strong>
            <span>Your verified Credits balance is shown above.</span>
          </div>}
        </section> : <section className={styles.error} role="alert" aria-labelledby="creator-rank-error-title">
          <span className={styles.errorIcon} aria-hidden="true">!</span>
          <div><strong id="creator-rank-error-title">Rank progress couldn’t load.</strong>
            <p>Couldn’t fetch your verified balance and rank thresholds. Try again to reload them.</p>
            <form action="" method="get" onSubmit={() => setRetrying(true)}>
              <button className={styles.retry} type="submit" disabled={retrying} aria-busy={retrying}>
                {retrying ? "Loading…" : "Try again"}
              </button>
              {retrying && <span role="status" aria-live="polite">Loading verified rank data.</span>}
            </form></div>
        </section>}
      </section>

      <div className={styles.streak}><CreatorStreakCard/></div>

      {currentSnapshot && currentSnapshot.rank_path.length > 0 && <section className={styles.rankSection} aria-labelledby="creator-rank-list-title">
        <div className={styles.sectionHeader}>
          <div>
            <p className={styles.sectionEyebrow}>Milestones</p>
            <h2 id="creator-rank-list-title">The full path</h2>
          </div>
          <span className={styles.rankCount}>{number.format(currentSnapshot.rank_path.length)} configured ranks</span>
        </div>
        <ol className={styles.list} aria-label="Configured rank path">
          {currentSnapshot.rank_path.map((rank, index) => <li
            className={`${styles.rankRow}${rank.status === "current" ? ` ${styles.currentRank}` : ""}`}
            key={rank.rank_key}
            aria-current={rank.status === "current" ? "step" : undefined}
            aria-label={`${rank.display_name}, ${number.format(rank.credits_required)} verified Credits, ${rank.status === "upcoming" ? "upcoming" : rank.status}`}
          >
            <span className={`${styles.rankBadge} ${styles[`rankBadge_${rank.status}`]}`} aria-hidden="true">
              {rank.status === "earned" ? "✓" : number.format(index + 1)}
            </span>
            <span className={styles.rankCopy}>
              <strong>{rank.display_name}</strong>
              <small>{number.format(rank.credits_required)} verified Credits</small>
              {rank.rank_key === privateAccessUnlock?.rank_key && <small className={styles.unlockNote}>Unlocks private campaign access</small>}
            </span>
            <span className={`${styles.status} ${styles[`status_${rank.status}`]}`}>
              {rank.status === "upcoming" ? "Locked" : rank.status === "current" ? "Current" : "Earned"}
            </span>
          </li>)}
        </ol>
      </section>}

      {currentSnapshot?.private_campaign_access && <p className={styles.access} role="status">
        Private campaign access is active on your account.
      </p>}
    </main>
  </div>;
}
