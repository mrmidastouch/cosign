"use client";

import Link from "next/link";
import { useRouter } from "next/navigation";
import { useCallback, useEffect, useMemo, useRef, useState } from "react";
import { DeskNavigation } from "@/components/desks/desk-navigation";
import { WorkspacePageHeading } from "@/components/desks/workspace-page-heading";
import {
  calendarRefreshBoundary,
  loadMyCreatorCampaignDeadlinePage,
  type CreatorCampaignDeadline,
  type CreatorCampaignDeadlineCursor,
  type CreatorCampaignDeadlinePage,
} from "@/lib/creator-campaign-calendar";
import { createBrowserSupabaseClient } from "@/lib/supabase/browser";
import { campaignPostPlatformNames } from "@/lib/supabase/campaign-post-tracking";
import { OwnerSessionMismatchError, runWithOwnerAccess } from "@/lib/supabase/owner-access";
import { refreshLoadedPages } from "@/lib/refresh-loaded-pages";
import { withBoardReadTimeout } from "@/lib/creator-board-read-timeout";
import styles from "./creator-campaign-calendar.module.css";

type Appearance = "light" | "dark" | "system";
type LoadFailure = "refresh" | "more" | null;

const dateFormatter = new Intl.DateTimeFormat(undefined, { month: "short", day: "numeric", year: "numeric" });
const timeFormatter = new Intl.DateTimeFormat(undefined, { hour: "numeric", minute: "2-digit" });
const monthFormatter = new Intl.DateTimeFormat(undefined, { month: "short" }).format;

function dayKey(date: Date): string {
  return `${date.getFullYear()}-${date.getMonth()}-${date.getDate()}`;
}

function groupDeadlines(deadlines: CreatorCampaignDeadline[], now: Date) {
  const today = dayKey(now);
  const groups: { label: string; deadlines: CreatorCampaignDeadline[] }[] = [
    { label: "Past due", deadlines: [] },
    { label: "Due today", deadlines: [] },
    { label: "Upcoming", deadlines: [] },
  ];
  for (const deadline of deadlines) {
    const date = new Date(deadline.due_at);
    const due = date.getTime();
    if (due <= now.getTime()) groups[0].deadlines.push(deadline);
    else if (dayKey(date) === today) groups[1].deadlines.push(deadline);
    else groups[2].deadlines.push(deadline);
  }
  return groups.filter((group) => group.deadlines.length > 0);
}

function DeadlineRow({ deadline }: { deadline: CreatorCampaignDeadline }) {
  const date = new Date(deadline.due_at);
  const title = deadline.title?.trim() || "Campaign deadline";
  const trackingAnchor = deadline.post_tracking_eligible
    ? `#creator-post-tracking-${deadline.deal_id}` : "";
  return <li className={styles.deadlineItem}>
    <Link className={styles.deadline} href={`/deals/${encodeURIComponent(deadline.deal_id)}${trackingAnchor}`}
      aria-label={`${title}, ${deadline.brand_display_name}, due ${dateFormatter.format(date)} at ${timeFormatter.format(date)}. Open deal.`}>
      <span className={styles.dateBlock} aria-hidden="true">
        <span>{monthFormatter(date).toUpperCase()}</span>
        <strong>{date.getDate()}</strong>
      </span>
      <span className={styles.copy}>
        <strong>{title}</strong>
        <span>{deadline.brand_display_name} <span aria-hidden="true">·</span> @{deadline.brand_handle}</span>
        <small>{dateFormatter.format(date)} at {timeFormatter.format(date)} local time</small>
        {deadline.post_tracking_platform && <small>
          {deadline.linked_post_count === 0 ? `Match a ${campaignPostPlatformNames[deadline.post_tracking_platform]} post in the deal workspace`
            : `${deadline.linked_post_count} ${deadline.linked_post_count === 1 ? "post" : "posts"} linked`}
        </small>}
      </span>
      <span className={styles.openDeal}>{deadline.post_tracking_eligible ? "Open post tracking" : "Open deal"} <span aria-hidden="true">→</span></span>
    </Link>
  </li>;
}

export function CreatorCampaignCalendar({
  userId,
  identityName,
  appearance,
  initialPage,
  initialLoadFailed,
}: {
  userId: string;
  identityName: string;
  appearance: Appearance;
  initialPage: CreatorCampaignDeadlinePage;
  initialLoadFailed: boolean;
}) {
  return <CreatorCampaignCalendarInstance key={userId.toLowerCase()}
    userId={userId} identityName={identityName} appearance={appearance}
    initialPage={initialPage} initialLoadFailed={initialLoadFailed}/>;
}

function CreatorCampaignCalendarInstance({
  userId,
  identityName,
  appearance,
  initialPage,
  initialLoadFailed,
}: {
  userId: string;
  identityName: string;
  appearance: Appearance;
  initialPage: CreatorCampaignDeadlinePage;
  initialLoadFailed: boolean;
}) {
  const client = useMemo(() => createBrowserSupabaseClient(), []);
  const router = useRouter();
  const [sessionOwner, setSessionOwner] = useState<string | null>(null);
  const [sessionChecked, setSessionChecked] = useState(false);
  const [deadlines, setDeadlines] = useState(initialPage.deadlines);
  const [nextCursor, setNextCursor] = useState(initialPage.nextCursor);
  const [now, setNow] = useState<Date | null>(null);
  const [busy, setBusy] = useState<LoadFailure>(null);
  const [failure, setFailure] = useState<LoadFailure>(initialLoadFailed ? "refresh" : null);
  const requestGeneration = useRef(0);
  const loadedPages = useRef(1);
  const requestInFlight = useRef(false);
  const sessionMatches = useRef(false);
  const redirecting = useRef(false);

  useEffect(() => {
    let active = true;
    const expectedOwner = userId.toLowerCase();
    const redirectToSignIn = () => {
      if (!active || redirecting.current) return;
      redirecting.current = true;
      sessionMatches.current = false;
      setSessionOwner(null);
      setSessionChecked(true);
      setDeadlines([]);
      setNextCursor(null);
      requestGeneration.current += 1;
      requestInFlight.current = false;
      setBusy(null);
      const next = `${window.location.pathname}${window.location.search}`;
      router.replace(`/auth?mode=signin&next=${encodeURIComponent(next)}`);
    };
    const { data: { subscription } } = client.auth.onAuthStateChange((event, session) => {
      if (!active) return;
      const matchesOwner = session?.user.id.toLowerCase() === expectedOwner;
      if (!matchesOwner) {
        redirectToSignIn();
        return;
      }
      if (event === "INITIAL_SESSION" || !sessionMatches.current) {
        redirecting.current = false;
        sessionMatches.current = true;
        setSessionOwner(session!.user.id);
        setSessionChecked(true);
        return;
      }
      setSessionOwner(session!.user.id);
      setSessionChecked(true);
    });
    return () => {
      active = false;
      sessionMatches.current = false;
      requestGeneration.current += 1;
      subscription.unsubscribe();
    };
  }, [client, router, userId]);

  useEffect(() => {
    setNow(new Date());
    const timer = window.setInterval(() => setNow(new Date()), 60_000);
    return () => window.clearInterval(timer);
  }, []);

  const loadPage = useCallback(async (cursor: CreatorCampaignDeadlineCursor | null) => {
    if (!sessionMatches.current || requestInFlight.current) return;
    const generation = ++requestGeneration.current;
    const isCurrent = () => generation === requestGeneration.current && sessionMatches.current;
    requestInFlight.current = true;
    setBusy(cursor ? "more" : "refresh");
    setFailure(null);
    try {
      const page = await withBoardReadTimeout(runWithOwnerAccess(client, userId, async (ownerClient) => {
        if (cursor) return loadMyCreatorCampaignDeadlinePage(ownerClient, cursor);
        const refreshed = await refreshLoadedPages<CreatorCampaignDeadline, CreatorCampaignDeadlineCursor>(
          loadedPages.current, async (before) => {
            const current = await loadMyCreatorCampaignDeadlinePage(ownerClient, before);
            return { items: current.deadlines, nextCursor: current.nextCursor };
          }, (deadline) => deadline.deal_id.toLowerCase(), isCurrent,
          calendarRefreshBoundary(deadlines),
        );
        return refreshed && { deadlines: refreshed.items, nextCursor: refreshed.nextCursor };
      }));
      if (!isCurrent() || !page) return;
      if (cursor) {
        const existing = new Set(deadlines.map((deadline) => deadline.deal_id));
        if (page.deadlines.some((deadline) => existing.has(deadline.deal_id))) {
          throw new Error("duplicate_deadline");
        }
        setDeadlines((current) => [...current, ...page.deadlines]);
        loadedPages.current += 1;
      } else {
        setDeadlines(page.deadlines);
      }
      setNextCursor(page.nextCursor);
      setFailure(null);
    } catch (error) {
      if (!isCurrent()) return;
      if (error instanceof OwnerSessionMismatchError) {
        sessionMatches.current = false;
        setSessionOwner(null);
        setSessionChecked(true);
        setDeadlines([]);
        setNextCursor(null);
        const next = `${window.location.pathname}${window.location.search}`;
        router.replace(`/auth?mode=signin&next=${encodeURIComponent(next)}`);
      } else {
        setFailure(cursor ? "more" : "refresh");
      }
    } finally {
      if (generation === requestGeneration.current) {
        requestInFlight.current = false;
        setBusy(null);
      }
    }
  }, [client, deadlines, router, userId]);

  const groups = useMemo(() => now
    ? groupDeadlines(deadlines, now)
    : deadlines.length ? [{ label: "Deadlines", deadlines }] : [], [deadlines, now]);
  const themeClass = appearance === "dark" ? styles.dark : appearance === "system" ? styles.system : styles.light;

  if (!sessionChecked || sessionOwner?.toLowerCase() !== userId.toLowerCase()) {
    return <div className={`${styles.shell} ${themeClass} role-desk role-desk--creator role-desk--${appearance}`}>
      <header className={`${styles.topbar} role-desk__header`}>
        <Link href="/" aria-label="Cosign home"><img src="/cosign-wordmark-aligned.png" alt="Cosign"/></Link>
        <span className="role-desk__role">Creator Office</span>
      </header>
      <main className={styles.main} role={sessionChecked ? "alert" : "status"}>
        <p>{sessionChecked ? "Your sign-in changed. Sign in again to view your campaign calendar." : "Checking your sign-in…"}</p>
      </main>
    </div>;
  }

  return <div className={`${styles.shell} ${themeClass} role-desk role-desk--creator role-desk--${appearance}`}>
    <header className={`${styles.topbar} role-desk__header role-desk__header--workspace`}>
      <Link href="/" aria-label="Cosign home"><img src="/cosign-wordmark-aligned.png" alt="Cosign"/></Link>
      <span className="role-desk__role">Creator Office</span>
      <Link className={styles.back} href="/app/creator/office"><span aria-hidden="true">←</span> Back to Office</Link>
    </header>
    <main className={styles.main} aria-labelledby="creator-campaign-calendar-title">
      <div className={styles.headingRow}>
        <WorkspacePageHeading id="creator-campaign-calendar-title" className={styles.heading}
          title="Campaign calendar"
          description="Deadlines from your accepted campaign briefs, shown in your local time."/>
        <button className={styles.refresh} type="button" disabled={busy !== null}
          onClick={() => void loadPage(null)}>{busy === "refresh" ? "Refreshing…" : "Refresh"}</button>
      </div>

      {busy && deadlines.length === 0 && <p className={styles.state} role="status">Loading campaign deadlines…</p>}
      {failure === "refresh" && deadlines.length === 0 && <section className={styles.state} role="alert">
        <h2>Campaign deadlines couldn’t load</h2>
        <p>Check your connection and try again. Your account hasn’t been changed.</p>
        <button type="button" disabled={busy !== null} onClick={() => void loadPage(null)}>Try again</button>
      </section>}
      {failure === "refresh" && deadlines.length > 0 && <p className={styles.notice} role="status">
        Couldn’t refresh. Showing the last loaded calendar.
        <button type="button" disabled={busy !== null} onClick={() => void loadPage(null)}>Try again</button>
      </p>}
      {failure === null && deadlines.length === 0 && !busy && <section className={styles.state} role="status">
        <h2>No campaign deadlines yet</h2>
        <p>When an accepted campaign has a deadline, it will appear here.</p>
      </section>}
      {deadlines.length > 0 && <div className={styles.sections}>
        {groups.map((group) => <section className={styles.section} key={group.label} aria-labelledby={`calendar-${group.label.toLowerCase().replaceAll(" ", "-")}`}>
          <div className={styles.sectionHeading}>
            <h2 id={`calendar-${group.label.toLowerCase().replaceAll(" ", "-")}`}>{group.label}</h2>
            <span>{group.deadlines.length}</span>
          </div>
          <ul className={styles.list}>
            {group.deadlines.map((deadline) => <DeadlineRow key={deadline.deal_id} deadline={deadline}/>)}
          </ul>
        </section>)}
      </div>}
      {failure === "more" && <p className={styles.notice} role="alert">More deadlines couldn’t load. Your current list is still available.</p>}
      {nextCursor && <button className={styles.loadMore} type="button" disabled={busy !== null}
        onClick={() => void loadPage(nextCursor)}>
        {busy === "more" ? "Loading more deadlines…" : failure === "more" ? "Try loading more" : "Load more deadlines"}
      </button>}
    </main>
    <DeskNavigation role="creator" current="Office" ready={{ Office: true }} identityName={identityName}/>
  </div>;
}
