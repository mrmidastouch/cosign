"use client";

import Link from "next/link";
import { useRouter } from "next/navigation";
import { useEffect, useMemo, useRef, useState } from "react";
import { SignOutControl } from "@/components/auth/sign-out-control";
import { DeskNavigation } from "@/components/desks/desk-navigation";
import { CreatorProgressionProvider, useCreatorProgression } from "@/components/desks/creator-progression-provider";
import { CreatorStreakCard } from "@/components/desks/creator-streak-card";
import { CreatorDailyFeaturedPreference } from "@/components/desks/creator-daily-featured-preference";
import { CreatorDailyFeaturedCreators } from "@/components/desks/creator-daily-featured-creators";
import { WorkspacePageHeading } from "@/components/desks/workspace-page-heading";
import type { CreatorProgressionSnapshot } from "@/lib/creator-progression";
import { createBrowserSupabaseClient } from "@/lib/supabase/browser";
import styles from "./creator-office.module.css";

type CreatorOfficeProfile = {
  displayName: string;
  handle: string;
  avatarUrl: string | null;
};

export function CreatorOffice({ userId, profile, progression, appearance, ready }: {
  userId: string;
  profile: CreatorOfficeProfile;
  progression: CreatorProgressionSnapshot | null;
  appearance: "light" | "dark" | "system";
  ready: { desk: boolean; board: boolean; community: boolean; deals: boolean; support: boolean; appearance: boolean; rankPath: boolean; dailyQuests?: boolean };
}) {
  const client = useMemo(() => createBrowserSupabaseClient(), []);
  const router = useRouter();
  const [sessionOwner, setSessionOwner] = useState<string | null>(null);
  const [sessionChecked, setSessionChecked] = useState(false);
  const redirecting = useRef(false);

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
    return <main className={`role-desk role-desk--creator role-desk--${appearance} ${styles.officeMain}`}
      role={sessionChecked ? "alert" : "status"}>
      <p>{sessionChecked
        ? "Your sign-in changed. Sign in again to view Creator Office."
        : "Checking your sign-in…"}</p>
    </main>;
  }

  return <CreatorProgressionProvider mode="progression" userId={userId} progression={progression}>
    <CreatorOfficeContent userId={userId} profile={profile} progression={progression} appearance={appearance} ready={ready}/>
  </CreatorProgressionProvider>;
}

function CreatorOfficeContent({ userId, profile, progression, appearance, ready }: {
  userId: string;
  profile: CreatorOfficeProfile;
  progression: CreatorProgressionSnapshot | null;
  appearance: "light" | "dark" | "system";
  ready: { desk: boolean; board: boolean; community: boolean; deals: boolean; support: boolean; appearance: boolean; rankPath: boolean; dailyQuests?: boolean };
}) {
  const progressionState = useCreatorProgression();
  const router = useRouter();
  const currentProgression = progressionState?.progression ?? progression;

  return <div className={`role-desk role-desk--creator role-desk--${appearance} creator-office creator-office--${appearance} ${styles.officeRoot}`}>
    <header className="role-desk__header">
      <Link href="/" aria-label="Cosign home"><img src="/cosign-wordmark-aligned.png" alt="Cosign"/></Link>
      <span className="role-desk__role">Creator Office</span>
    </header>

    <main className={`role-desk__main ${styles.officeMain}`} aria-labelledby="creator-office-title">
      <WorkspacePageHeading id="creator-office-title" className={styles.officePageHeading}
        title={<>Profile &amp; progress</>}
        actions={<section className={`creator-office__identity ${styles.officeIdentity} ${styles.officeIdentityAction} ${!profile.avatarUrl ? styles.officeIdentityNoAvatar : ""}`} aria-label="Creator profile">
          {profile.avatarUrl && <span className="creator-office__avatar" aria-hidden="true">
            <img src={profile.avatarUrl} alt=""/>
          </span>}
          <div className={`creator-office__identity-copy ${styles.officeIdentityCopy}`}>
            <h2>{profile.displayName || "Creator"}</h2>
            <p>@{profile.handle}</p>
          </div>
          <Link className={`creator-office__text-link ${styles.officeTextLink}`} href="/app/creator/profile/edit">Edit profile</Link>
        </section>}/>

      <section className={`role-desk__section creator-office__progression-section ${styles.officeProgressionSection}`} aria-labelledby="creator-office-progress-title">
        <div className={`role-desk__section-title ${styles.officeSectionHeading}`}>
          <div><h2 id="creator-office-progress-title">Credits and rank</h2></div>
        </div>
        <div className={`creator-office__progression-wrap ${styles.officeProgressionWrap}`}>
          {currentProgression
            ? <CreatorProgressionCard progression={currentProgression}/>
            : <section className={styles.officeProgressionError} role="alert" aria-labelledby="creator-office-progress-error-title">
              <span className={styles.officeProgressionErrorMark} aria-hidden="true">!</span>
              <div>
                <h3 id="creator-office-progress-error-title">Progress couldn’t load</h3>
                <p>Check your connection and try again.</p>
                <button type="button" onClick={() => router.refresh()}>Try again</button>
              </div>
            </section>}
          <CreatorStreakCard/>
        </div>
        <div className={styles.officeShortcuts}>
          {currentProgression && ready.rankPath && <Link className={`creator-office__rank-path-link ${styles.officeProgressLink}`} href="/app/creator/office/rank-path">
            <strong>Rank path</strong>
            <span aria-hidden="true">→</span>
          </Link>}
          <Link className={`creator-office__quest-link ${styles.officeQuestLink}`} href="/app/creator/office/quests">
            <strong>{ready.dailyQuests ? "Daily quests" : "Tasks and rewards"}</strong>
            <span aria-hidden="true">→</span>
          </Link>
        </div>
      </section>

      <CreatorDailyFeaturedCreators userId={userId}/>

      <section className={`role-desk__section ${styles.officeManagement}`} aria-labelledby="creator-office-settings-title">
        <div className={`role-desk__section-title ${styles.officeSectionHeading}`}>
          <div><h2 id="creator-office-settings-title">Account and tools</h2></div>
        </div>
        <CreatorDailyFeaturedPreference userId={userId}/>
        <div className={`creator-office__links ${styles.officeLinks}`} aria-label="Creator account links">
          <Link href="/app/creator/office/performance"><span className={styles.officeLinkIcon}><OfficeIcon name="performance"/></span><span><strong>Creator performance</strong></span><span aria-hidden="true">→</span></Link>
          <Link href="/app/creator/profile/accounts"><span className={styles.officeLinkIcon}><OfficeIcon name="featured"/></span><span><strong>Featured accounts</strong></span><span aria-hidden="true">→</span></Link>
          <Link href="/app/creator/office/referrals"><span className={styles.officeLinkIcon}><OfficeIcon name="credits"/></span><span><strong>Referral program</strong><small>Invite Creators or Brands and track rewards</small></span><span aria-hidden="true">→</span></Link>
          {ready.appearance && <Link href="/settings/appearance?role=creator"><span className={styles.officeLinkIcon}><OfficeIcon name="appearance"/></span><span><strong>Appearance</strong></span><span aria-hidden="true">→</span></Link>}
          <Link href="/app/creator/office/time-zone"><span className={styles.officeLinkIcon}><OfficeIcon name="time"/></span><span><strong>Time zone</strong></span><span aria-hidden="true">→</span></Link>
          <Link className="creator-office__training-locked" href="/app/creator/training" aria-label="Training, locked for now. Open details">
            <span className={styles.officeLinkIcon}><OfficeIcon name="training"/></span>
            <span><strong>Training</strong></span>
            <span className="creator-office__training-lock" aria-hidden="true"><svg viewBox="0 0 16 16" fill="none"><rect x="3.25" y="7" width="9.5" height="7" rx="1.5"/><path d="M5.25 7V5a2.75 2.75 0 0 1 5.5 0v2"/></svg></span>
          </Link>
          {ready.deals && <Link href="/deals"><span className={styles.officeLinkIcon}><OfficeIcon name="history"/></span><span><strong>Work history</strong></span><span aria-hidden="true">→</span></Link>}
          <Link href="/app/creator/office/calendar"><span className={styles.officeLinkIcon}><OfficeIcon name="calendar"/></span><span><strong>Campaign calendar</strong><small>Deadlines from accepted briefs</small></span><span aria-hidden="true">→</span></Link>
          <Link href="/app/creator/office/wallet"><span className={styles.officeLinkIcon}><OfficeIcon name="wallet"/></span><span><strong>Wallet</strong><small>Balance and payout activity</small></span><span aria-hidden="true">→</span></Link>
          <Link href="/settings/account"><span className={styles.officeLinkIcon}><OfficeIcon name="account"/></span><span><strong>Account and data</strong></span><span aria-hidden="true">→</span></Link>
          <Link href="/support"><span className={styles.officeLinkIcon}><OfficeIcon name="community"/></span><span><strong>Cosign community</strong><small>Public Discord support</small></span><span aria-hidden="true">→</span></Link>
          {ready.support && <Link href="/app/support"><span className={styles.officeLinkIcon}><OfficeIcon name="support"/></span><span><strong>Private support</strong></span><span aria-hidden="true">→</span></Link>}
        </div>
      </section>

      <footer className={styles.officeFooter} aria-labelledby="creator-office-signout-title">
        <p id="creator-office-signout-title">Signed in to Cosign</p>
        <SignOutControl destination="/" placement="inline"/>
      </footer>
    </main>

    <DeskNavigation role="creator" current="Office" ready={{
      Desk: ready.desk, Board: ready.board, Community: ready.community,
      Deals: ready.deals, Office: true,
    }} identityName={profile.displayName}/>
  </div>;
}

type OfficeIconName = "performance" | "featured" | "appearance" | "time"
  | "training" | "history" | "calendar" | "wallet" | "account" | "community" | "support" | "credits";

function OfficeIcon({ name }: { name: OfficeIconName }) {
  return <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.7"
    strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
    {name === "performance" && <><path d="M4 19V5M4 19h16"/><path d="m7 15 4-4 3 2 5-6"/></>}
    {name === "featured" && <path d="m12 3 2.7 5.5 6.1.9-4.4 4.3 1 6.1-5.4-2.9-5.4 2.9 1-6.1-4.4-4.3 6.1-.9z"/>}
    {name === "appearance" && <><circle cx="12" cy="12" r="8.5"/><path d="M12 3.5v17M3.5 12h17"/></>}
    {name === "time" && <><circle cx="12" cy="12" r="9"/><path d="M12 7v5l3.5 2"/></>}
    {name === "training" && <><path d="m2.5 8 9.5-5 9.5 5-9.5 5z"/><path d="M5 10v5.5c4 3 10 3 14 0V10M21.5 8v7"/></>}
    {name === "history" && <><path d="M7 4h10l3 3v13H7z"/><path d="M17 4v4h3M10 12h7M10 16h6"/></>}
    {name === "calendar" && <><rect x="3.5" y="5" width="17" height="15.5" rx="2.2"/><path d="M7.5 3.5v3M16.5 3.5v3M3.5 9.5h17M8 13h2M14 13h2M8 16.5h2"/></>}
    {name === "wallet" && <><rect x="3" y="5" width="18" height="14" rx="2.5"/><path d="M3 9h18M16 14h2"/></>}
    {name === "account" && <><circle cx="12" cy="12" r="8.5"/><circle cx="12" cy="9" r="2.5"/><path d="M7.5 18a5 5 0 0 1 9 0"/></>}
    {name === "community" && <><circle cx="9" cy="8" r="3"/><path d="M3 20v-2a6 6 0 0 1 12 0v2M17 8a3 3 0 1 1 0 6M18 16a4 4 0 0 1 3 4"/></>}
    {name === "support" && <><circle cx="12" cy="12" r="9"/><path d="M9.8 9a2.3 2.3 0 1 1 4.1 1.4c-.9 1-1.9 1.1-1.9 2.6M12 16.5h.01"/></>}
    {name === "credits" && <><circle cx="12" cy="12" r="9"/><path d="M15 8.5a4 4 0 1 0 0 7M16.5 10h-7M16.5 14h-7"/></>}
  </svg>;
}

function CreatorProgressionCard({ progression }: { progression: CreatorProgressionSnapshot }) {
  const balance = new Intl.NumberFormat("en-US").format(progression.credits_balance);
  const rankBase = progression.current_rank_credits ?? 0;
  const rankSpan = progression.next_rank_credits === null
    ? 0
    : Math.max(1, progression.next_rank_credits - rankBase);
  const rankProgress = rankSpan === 0 ? 100 : Math.min(100, Math.max(0,
    Math.round((progression.credits_balance - rankBase) / rankSpan * 100)));

  return <section className={`creator-office__progression ${styles.officeBalance}`} aria-label="Verified Creator progress">
    <div className={`creator-office__progression-heading ${styles.officeBalanceHeading}`}>
      <span className={styles.officeBalanceLabel}><OfficeIcon name="credits"/>Cosign Credits</span>
      {progression.rank_configured && progression.current_rank_name
        ? <span className="creator-office__rank-pill">{progression.current_rank_name}</span>
        : null}
    </div>
    <div className={styles.officeBalanceValueRow}>
      <strong className="creator-office__credit-balance">{balance}</strong>
      <span className="creator-office__credit-caption">verified Credits</span>
    </div>
    {progression.rank_configured ? <div className="creator-office__rank-progress">
      <div className={`creator-office__rank-ring ${styles.officeRankRing}`} role="progressbar"
        aria-label="Progress through configured Creator rank path" aria-valuemin={0}
        aria-valuemax={100} aria-valuenow={rankProgress}
        aria-valuetext={`${rankProgress}% through the configured rank path`}
        style={{ background: `conic-gradient(#fff ${rankProgress}%, rgb(255 255 255 / 24%) 0)` }}>
        <strong aria-hidden="true">{rankProgress}%</strong>
      </div>
      <div className={`creator-office__rank-progress-details ${styles.officeRankDetails}`}>
        <div className={`creator-office__rank-progress-copy ${styles.officeRankCopy}`}>
          <strong>{progression.current_rank_name ?? "Rank path"}</strong>
          {progression.next_rank_name && progression.credits_to_next_rank !== null
            ? <span>{new Intl.NumberFormat("en-US").format(progression.credits_to_next_rank)} to {progression.next_rank_name}</span>
            : <span>Highest configured rank reached</span>}
        </div>
        <p>{progression.milestones_total > 0
          ? `${progression.milestones_completed} of ${progression.milestones_total} rank milestones completed`
          : "No earned rank milestones are configured yet."}</p>
        {progression.private_campaign_access
          ? <span className="creator-office__unlock">Private campaign access unlocked</span>
          : null}
      </div>
    </div> : <p className={`creator-office__rank-unconfigured ${styles.officeRankUnconfigured}`}>Ranks aren’t available yet.</p>}
  </section>;
}

export function CreatorOfficeLoadFailure({ appearance }: {
  appearance: "light" | "dark" | "system";
}) {
  return <div className={`role-desk role-desk--${appearance}`}>
    <main className="desk-workspace-chooser creator-office__failure" role="alert">
      <h1>Your Office could not load.</h1>
      <p>Your account was not changed. Reload to check your current server profile.</p>
      <form action="" method="get"><button className="onboarding-start__primary" type="submit">Try again</button></form>
    </main>
  </div>;
}
