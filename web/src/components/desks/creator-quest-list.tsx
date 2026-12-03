"use client";

import Link from "next/link";
import { useRouter } from "next/navigation";
import { useEffect, useMemo, useRef, useState } from "react";
import { DeskNavigation } from "@/components/desks/desk-navigation";
import { WorkspacePageHeading } from "@/components/desks/workspace-page-heading";
import { reconcileDailyQuestSnapshot, refreshMyDailyCreatorQuests, type DailyCreatorQuests } from "@/lib/daily-creator-quests";
import { withBoardReadTimeout } from "@/lib/creator-board-read-timeout";
import type { CreatorQuest } from "@/lib/creator-quests";
import { createBrowserSupabaseClient } from "@/lib/supabase/browser";
import { runWithOwnerAccess } from "@/lib/supabase/owner-access";
import { startVisibleOnlineRefreshPoll } from "@/lib/visible-online-refresh-poll";
import styles from "./creator-quest-list.module.css";

const number = new Intl.NumberFormat("en-US");

type QuestActionReadiness = { board: boolean; community: boolean; deals: boolean; tiktokPerformance: boolean; youtubeDailyPosts: boolean };

function nextAction(taskKey: string, ready: QuestActionReadiness): { href: string; label: string } | null {
  if (taskKey === "profile_publish") return { href: "/app/creator/profile/edit", label: "Edit profile" };
  if ((taskKey === "campaign_application" || taskKey === "campaign_applications") && ready.board) return { href: "/board", label: "Browse campaigns" };
  if ((taskKey === "approved_deliverable" || taskKey === "approved_deliverables" || taskKey === "distinct_brand_replies") && ready.deals) return { href: "/deals", label: "View deals" };
  if (taskKey === "public_posts" && (ready.tiktokPerformance || ready.youtubeDailyPosts)) return {
    href: "/app/creator/office/performance",
    label: ready.tiktokPerformance && ready.youtubeDailyPosts ? "Refresh post data"
      : ready.youtubeDailyPosts ? "Refresh YouTube uploads" : "Refresh TikTok data",
  };
  return null;
}

function TaskGlyph({ taskKey }: { taskKey: string }) {
  if (taskKey === "profile_publish") return <svg viewBox="0 0 24 24" focusable="false">
    <circle cx="9" cy="8" r="3.2"/><path d="M3.8 20v-1.2a5.2 5.2 0 0 1 5.2-5.2h.3a5.2 5.2 0 0 1 5.2 5.2V20M16 7h4M18 5v4"/>
  </svg>;
  if (taskKey === "campaign_application") return <svg viewBox="0 0 24 24" focusable="false">
    <rect x="3.5" y="7" width="17" height="12.5" rx="2.4"/><path d="M8 7V5.8A1.8 1.8 0 0 1 9.8 4h4.4A1.8 1.8 0 0 1 16 5.8V7m-12.5 5h17M10 12v2h4v-2"/>
  </svg>;
  if (taskKey === "approved_deliverable") return <svg viewBox="0 0 24 24" focusable="false">
    <path d="M6 3.8h8l4 4V20H6z"/><path d="M14 4v4h4m-9 5h4m-4 3h2m3.5 1.5 1.4 1.4 3-3.1"/>
  </svg>;
  return <svg viewBox="0 0 24 24" focusable="false"><path d="M12 3.5 14 9l5.5 2-5.5 2-2 5.5-2-5.5-5.5-2L10 9z"/></svg>;
}

function CreditsGlyph() {
  return <svg viewBox="0 0 24 24" focusable="false" aria-hidden="true">
    <ellipse cx="11" cy="6" rx="6.5" ry="2.7"/>
    <path d="M4.5 6v4.1c0 1.5 2.9 2.7 6.5 2.7m6.5-6.8v2.3M4.5 10.1v4.1c0 1.5 2.9 2.7 6.5 2.7m6.5-7.2v.3"/>
    <path d="M18 12.5c-2.5 0-4.5.9-4.5 2v4c0 1.1 2 2 4.5 2s4.5-.9 4.5-2v-4c0-1.1-2-2-4.5-2Z"/>
    <path d="M13.5 14.5c0 1.1 2 2 4.5 2s4.5-.9 4.5-2"/>
  </svg>;
}

function QuestCard({ quest, actionsReady }: { quest: CreatorQuest; actionsReady: QuestActionReadiness }) {
  const completed = quest.completed_count > 0;
  const action = nextAction(quest.task_key, actionsReady);
  return <li className={styles.quest}>
    <div className={styles.questIdentity}>
      <span className={styles.questGlyph} aria-hidden="true"><TaskGlyph taskKey={quest.task_key}/></span>
      <div className={styles.questCopy}>
        <h2>{quest.title}</h2>
        <p>{quest.description}</p>
      </div>
    </div>
    <div className={styles.questProgress}>
      <span className={`${styles.tag} ${quest.repeatable ? styles.repeatable : completed ? styles.complete : styles.pending}`}>
        {quest.repeatable ? "Repeatable" : completed ? "Complete" : "Not complete"}
      </span>
      <span className={styles.completions}>
        <strong>{number.format(quest.completed_count)}</strong><small>verified {quest.completed_count === 1 ? "completion" : "completions"}</small>
      </span>
    </div>
    {quest.reward_credits > 0 && <span className={styles.reward}>
      <span className={styles.rewardMark} aria-hidden="true"><CreditsGlyph/></span>
      <span><strong>{number.format(quest.reward_credits)}</strong><small>Credits {quest.repeatable ? "per completion" : "reward"}</small></span>
    </span>}
    {action && <Link className={styles.actionLink} href={action.href}>{action.label}<span aria-hidden="true">→</span></Link>}
  </li>;
}

export function CreatorQuestList({ userId, quests, dailyQuests: initialDailyQuests, dailyFeatureEnabled = false, dailySnapshotFailed = false, appearance, actionsReady, identityName }: {
  userId: string;
  dailyQuests?: DailyCreatorQuests | null;
  dailyFeatureEnabled?: boolean;
  dailySnapshotFailed?: boolean;
  quests: CreatorQuest[] | null;
  appearance: "light" | "dark" | "system";
  actionsReady: QuestActionReadiness;
  identityName: string;
}) {
  const client = useMemo(() => createBrowserSupabaseClient(), []);
  const router = useRouter();
  const [sessionOwner, setSessionOwner] = useState<string | null>(null);
  const [sessionChecked, setSessionChecked] = useState(false);
  const [dailyQuests, setDailyQuests] = useState(initialDailyQuests ?? null);
  const [dailyReadFailed, setDailyReadFailed] = useState(dailySnapshotFailed);
  const [expiredEnd, setExpiredEnd] = useState<string | null>(null);
  const redirecting = useRef(false);
  const refreshedExpiredEnd = useRef<string | null>(null);
  const ownerGeneration = useRef(0);
  const snapshotGeneration = useRef(0);
  const snapshotOwner = useRef(userId.toLowerCase());
  const themeClass = appearance === "dark" ? styles.dark : appearance === "system" ? styles.system : styles.light;

  useEffect(() => {
    snapshotGeneration.current += 1;
    const owner = userId.toLowerCase();
    const sameOwner = snapshotOwner.current === owner;
    snapshotOwner.current = owner;
    setDailyReadFailed(dailyFeatureEnabled && dailySnapshotFailed);
    // A failed server refresh is not an explicit disabled response. Retain
    // the mounted owner's last verified snapshot, including its expired state.
    setDailyQuests((previous) => reconcileDailyQuestSnapshot(
      previous, initialDailyQuests ?? null, dailySnapshotFailed, sameOwner, dailyFeatureEnabled,
    ));
  }, [initialDailyQuests, dailySnapshotFailed, dailyFeatureEnabled, userId]);

  useEffect(() => {
    let active = true;
    setSessionChecked(false);
    redirecting.current = false;
    const expectedOwner = userId.toLowerCase();
    const { data: { subscription } } = client.auth.onAuthStateChange((_event, session) => {
      if (!active) return;
      if (session?.user.id.toLowerCase() === expectedOwner) {
        redirecting.current = false;
        setSessionOwner(session.user.id);
        setSessionChecked(true);
        return;
      }
      ownerGeneration.current += 1;
      setSessionOwner(null);
      setSessionChecked(true);
      if (redirecting.current) return;
      redirecting.current = true;
      const next = `${window.location.pathname}${window.location.search}`;
      router.replace(`/auth?mode=signin&next=${encodeURIComponent(next)}`);
    });
    return () => { active = false; ownerGeneration.current += 1; subscription.unsubscribe(); };
  }, [client, router, userId]);

  const dailyEndsAt = dailyQuests?.ends_at ?? null;
  useEffect(() => {
    if (!dailyEndsAt || !sessionChecked || sessionOwner?.toLowerCase() !== userId.toLowerCase()) return;
    const end = Date.parse(dailyEndsAt);
    let timer: ReturnType<typeof setTimeout> | undefined;
    let active = true;
    const checkDay = () => {
      if (!active) return;
      const remaining = end - Date.now();
      if (remaining <= 0) {
        setExpiredEnd(dailyEndsAt);
        if (refreshedExpiredEnd.current !== dailyEndsAt) {
          refreshedExpiredEnd.current = dailyEndsAt;
          router.refresh();
        }
        return;
      }
      timer = setTimeout(checkDay, Math.min(remaining, 2_147_483_647));
    };
    const onVisibility = () => {
      if (document.visibilityState !== "visible") return;
      if (Date.now() >= end) checkDay();
    };
    checkDay();
    document.addEventListener("visibilitychange", onVisibility);
    return () => {
      active = false;
      if (timer) clearTimeout(timer);
      document.removeEventListener("visibilitychange", onVisibility);
    };
  }, [dailyEndsAt, router, sessionChecked, sessionOwner, userId]);

  useEffect(() => {
    if (!dailyFeatureEnabled || !sessionChecked || sessionOwner?.toLowerCase() !== userId.toLowerCase()) return;
    let active = true;
    let inFlight = false;
    const refresh = async () => {
      if (!active || inFlight || document.visibilityState !== "visible" || navigator.onLine === false) return;
      inFlight = true;
      const requestOwnerGeneration = ownerGeneration.current;
      const requestSnapshotGeneration = snapshotGeneration.current;
      try {
        const result = await withBoardReadTimeout(runWithOwnerAccess(client, userId, (ownerClient) => refreshMyDailyCreatorQuests(ownerClient)));
        if (!active || ownerGeneration.current !== requestOwnerGeneration
            || snapshotGeneration.current !== requestSnapshotGeneration) return;
        if (result.kind === "failed") { setDailyReadFailed(true); return; }
        setDailyReadFailed(false);
        if (result.kind === "unavailable") { setDailyQuests(null); return; }
        setDailyQuests((previous) => previous && Date.parse(result.quests.ends_at) < Date.parse(previous.ends_at)
          ? previous : result.quests);
      } catch {
        // Keep the last verified snapshot until a later successful read or reset.
        if (active && ownerGeneration.current === requestOwnerGeneration
            && snapshotGeneration.current === requestSnapshotGeneration) setDailyReadFailed(true);
      } finally {
        inFlight = false;
      }
    };
    const onVisibility = () => { if (document.visibilityState === "visible") void refresh(); };
    const onOnline = () => { void refresh(); };
    document.addEventListener("visibilitychange", onVisibility);
    window.addEventListener("online", onOnline);
    const stopPoll = startVisibleOnlineRefreshPoll(() => { void refresh(); });
    return () => {
      active = false;
      stopPoll();
      document.removeEventListener("visibilitychange", onVisibility);
      window.removeEventListener("online", onOnline);
    };
  }, [client, dailyFeatureEnabled, sessionChecked, sessionOwner, userId]);

  if (!sessionChecked || sessionOwner?.toLowerCase() !== userId.toLowerCase()) {
    return <div className={`${styles.shell} ${themeClass} role-desk role-desk--creator role-desk--${appearance}`}>
      <main className={styles.main} role={sessionChecked ? "alert" : "status"}>
        <p>{sessionChecked ? "Your sign-in changed. Sign in again to view your tasks." : "Checking your sign-in…"}</p>
      </main>
    </div>;
  }

  const dailyReadUnavailable = dailyFeatureEnabled && dailyReadFailed && !dailyQuests;
  return <div className={`${styles.shell} ${themeClass} role-desk role-desk--creator role-desk--${appearance}`}>
    <header className={`${styles.topbar} role-desk__header`}>
      <Link href="/" aria-label="Cosign home"><img src="/cosign-wordmark-aligned.png" alt="Cosign"/></Link>
      <span className="role-desk__role">Creator Office</span>
      <Link className={styles.back} href="/app/creator/office"><span aria-hidden="true">←</span> Back to Office</Link>
    </header>
    <main className={styles.main} aria-labelledby="creator-quests-title">
      <section className={styles.hero} aria-labelledby="creator-quests-title">
        <WorkspacePageHeading id="creator-quests-title" className={styles.heroHeading}
          title={dailyQuests || dailyReadUnavailable ? <>Daily quests</> : <>Tasks &amp; rewards</>}
          description={dailyQuests ? `Your quests reset each day in ${dailyQuests.time_zone}. Only verified work counts.` : "Complete Creator actions to earn Credits. Only verified work counts toward rewards."}/>
      </section>

      {dailyReadUnavailable ? <section className={styles.state} role="alert">
        <div className={styles.stateCopy}>
          <h2>Daily quests couldn’t load</h2>
          <p>Check your connection and try again to see today’s quests.</p>
          <button className={styles.retry} type="button" onClick={() => router.refresh()}>Try again</button>
        </div>
      </section> : dailyQuests && expiredEnd === dailyQuests.ends_at ? <section className={styles.state} role="status">
        <div className={styles.stateCopy}>
          <h2>Today’s quests are refreshing</h2>
          <p>It’s a new day. Refresh to see your current tasks.</p>
          <button className={styles.retry} type="button" onClick={() => router.refresh()}>Refresh quests</button>
        </div>
      </section> : dailyQuests ? <ol className={styles.list} aria-label="Today’s quests">
        {dailyQuests.quests.map((quest) => {
          const action = nextAction(quest.task_key, actionsReady);
          return <li className={styles.quest} key={quest.task_key}>
          <div className={styles.questIdentity}><span className={styles.questGlyph} aria-hidden="true"><TaskGlyph taskKey={quest.task_key}/></span>
            <div className={styles.questCopy}><h2>{quest.title}</h2><p>{quest.category === "side" ? "Today’s side quest" : "Daily quest"}</p></div></div>
          <div className={styles.questProgress}><span className={`${styles.tag} ${quest.completed ? styles.complete : styles.pending}`}>{quest.completed ? "Complete" : "In progress"}</span>
            <span className={styles.completions}><strong>{number.format(quest.progress)} / {number.format(quest.target)}</strong><small>verified progress</small></span></div>
          <span className={styles.reward}><span className={styles.rewardMark} aria-hidden="true"><CreditsGlyph/></span>
            <span><strong>{number.format(quest.reward_credits)}</strong><small>Credits for target</small></span></span>
          {action && <Link className={styles.actionLink} href={action.href}>{action.label}<span aria-hidden="true">→</span></Link>}
        </li>;})}
      </ol> : quests === null ? <section className={styles.state} role="alert" aria-labelledby="creator-quests-state-title">
        <div className={styles.stateCopy}>
          <span className={`${styles.badge} ${styles.badgeUnavailable}`}><span aria-hidden="true"/>Unavailable</span>
          <h2 id="creator-quests-state-title">Quests couldn’t load</h2>
          <p>Check your connection and try again.</p>
          <form action="" method="get"><button className={styles.retry} type="submit">Try again</button></form>
        </div>
      </section> : quests.length === 0 ? <section className={styles.state} role="status" aria-labelledby="creator-quests-state-title">
        <div className={styles.stateCopy}>
          <span className={`${styles.badge} ${styles.badgeEmpty}`}><span aria-hidden="true"/>No quests</span>
          <h2 id="creator-quests-state-title">Nothing to complete yet</h2>
          <p>New quests will appear here when they’re available.</p>
        </div>
      </section> : <ol className={styles.list} aria-label="Available quests">
        {quests.map((quest) => <QuestCard key={quest.task_key} quest={quest} actionsReady={actionsReady}/>)}
      </ol>}
    </main>
    <DeskNavigation role="creator" current="Office" ready={{ Office: true, Board: actionsReady.board, Community: actionsReady.community, Deals: actionsReady.deals }} identityName={identityName}/>
  </div>;
}
