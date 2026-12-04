"use client";

import Link from "next/link";
import { useRouter } from "next/navigation";
import { useEffect, useMemo, useRef, useState } from "react";
import { DeskNavigation } from "@/components/desks/desk-navigation";
import {
  CreatorInstagramPerformanceSection,
  CreatorYouTubePerformanceSection,
} from "@/components/desks/creator-platform-performance";
import { WorkspacePageHeading } from "@/components/desks/workspace-page-heading";
import { createBrowserSupabaseClient } from "@/lib/supabase/browser";
import { getSupabaseConfig } from "@/lib/supabase/config";
import { runWithOwnerAccess } from "@/lib/supabase/owner-access";
import { withBoardReadTimeout } from "@/lib/creator-board-read-timeout";
import {
  type CreatorInstagramPerformanceAccount,
  loadMyCreatorInstagramPerformance,
  loadMyCreatorPerformance,
  loadMyCreatorYouTubePerformance,
  type CreatorPerformanceAccount,
  type CreatorYouTubePerformanceAccount,
} from "@/lib/supabase/creator-performance";
import { parseTikTokWebAuthorizationURL } from "@/lib/tiktok-web-connection.mjs";
import styles from "./creator-performance.module.css";

type Feedback = { kind: "status" | "error"; text: string } | null;
type PerformanceCompletion = "connected" | "cancelled" | "failed" | null;

const wholeNumber = new Intl.NumberFormat("en-US", { maximumFractionDigits: 0 });

function formatDate(value: string | null) {
  if (!value || !Number.isFinite(Date.parse(value))) return "Not yet refreshed";
  return new Intl.DateTimeFormat("en-US", {
    dateStyle: "medium",
    timeStyle: "short",
  }).format(new Date(value));
}

function errorCode(error: unknown): string | null {
  if (!error || typeof error !== "object") return null;
  const context = (error as { context?: unknown }).context;
  if (context && typeof context === "object" && "clone" in context
      && typeof (context as Response).clone === "function") {
    return "http_error";
  }
  return null;
}

function messageForError(error: unknown) {
  switch (errorCode(error)) {
    case "http_error": return "TikTok data couldn’t refresh. Check the connection and try again.";
    default: return "Performance data couldn’t load. Try again in a moment.";
  }
}

export function CreatorPerformance({
  userId,
  identityName,
  initialAccounts,
  initialYouTubeAccounts,
  initialInstagramAccounts,
  initialLoadFailed,
  initialYouTubeLoadFailed,
  initialInstagramLoadFailed,
  completion,
  youtubeCompletion,
  youtubeDailyPostsAvailable,
  available,
  appearance,
}: {
  userId: string;
  identityName: string;
  initialAccounts: CreatorPerformanceAccount[];
  initialYouTubeAccounts: CreatorYouTubePerformanceAccount[];
  initialInstagramAccounts: CreatorInstagramPerformanceAccount[];
  initialLoadFailed: boolean;
  initialYouTubeLoadFailed: boolean;
  initialInstagramLoadFailed: boolean;
  completion: PerformanceCompletion;
  youtubeCompletion: { state: string; result: "connected" | "multiple_channels" | "cancelled" | "failed" } | null;
  youtubeDailyPostsAvailable: boolean;
  available: { tiktok: boolean; youtube: boolean; instagram: boolean };
  appearance: "light" | "dark" | "system";
}) {
  const client = useMemo(() => createBrowserSupabaseClient(), []);
  const router = useRouter();
  const [accounts, setAccounts] = useState(initialAccounts);
  const [loadFailed, setLoadFailed] = useState(initialLoadFailed);
  const [youtubeSnapshot, setYouTubeSnapshot] = useState({accounts: initialYouTubeAccounts, failed: initialYouTubeLoadFailed});
  const [instagramSnapshot, setInstagramSnapshot] = useState({accounts: initialInstagramAccounts, failed: initialInstagramLoadFailed});
  const [busyConnectionID, setBusyConnectionID] = useState<string | "connect" | null>(null);
  const [feedback, setFeedback] = useState<Feedback>(null);
  const [sessionOwner, setSessionOwner] = useState<string | null>(null);
  const [sessionChecked, setSessionChecked] = useState(false);
  const redirecting = useRef(false);
  const sessionGeneration = useRef(0);
  const restoreNeeded = useRef(false);
  const restoring = useRef(false);
  const actionLock = useRef<symbol | null>(null);

  useEffect(() => {
    let active = true;
    const expectedOwner = userId.toLowerCase();
    const { data: { subscription } } = client.auth.onAuthStateChange((_event, session) => {
      if (!active) return;
      if (session?.user.id.toLowerCase() === expectedOwner) {
        redirecting.current = false;
        if (restoreNeeded.current) {
          if (restoring.current) return;
          restoring.current = true;
          setSessionChecked(false);
          const generation = sessionGeneration.current;
          // Auth callbacks must return before starting another Supabase call.
          queueMicrotask(() => {
            void runWithOwnerAccess(client, userId, (ownerClient) => Promise.allSettled([
              withBoardReadTimeout(loadMyCreatorPerformance(ownerClient)),
              withBoardReadTimeout(loadMyCreatorYouTubePerformance(ownerClient)),
              withBoardReadTimeout(loadMyCreatorInstagramPerformance(ownerClient)),
            ])).then(([tiktok, youtube, instagram]) => {
              if (!active || generation !== sessionGeneration.current) return;
              setAccounts(tiktok.status === "fulfilled" ? tiktok.value : []);
              setLoadFailed(tiktok.status === "rejected");
              setYouTubeSnapshot({accounts: youtube.status === "fulfilled" ? youtube.value : [], failed: youtube.status === "rejected"});
              setInstagramSnapshot({accounts: instagram.status === "fulfilled" ? instagram.value : [], failed: instagram.status === "rejected"});
              restoreNeeded.current = false;
              restoring.current = false;
              setSessionOwner(expectedOwner);
              setSessionChecked(true);
            }, () => {
              if (!active || generation !== sessionGeneration.current) return;
              setLoadFailed(true);
              setYouTubeSnapshot({accounts: [], failed: true});
              setInstagramSnapshot({accounts: [], failed: true});
              restoring.current = false;
              setSessionOwner(expectedOwner);
              setSessionChecked(true);
            });
          });
          return;
        }
        setSessionOwner(session.user.id);
        setSessionChecked(true);
        return;
      }
      sessionGeneration.current++;
      restoreNeeded.current = true;
      restoring.current = false;
      actionLock.current = null;
      setAccounts([]);
      setYouTubeSnapshot({accounts: [], failed: true});
      setInstagramSnapshot({accounts: [], failed: true});
      setFeedback(null);
      setBusyConnectionID(null);
      setSessionOwner(null);
      setSessionChecked(true);
      if (redirecting.current) return;
      redirecting.current = true;
      const next = `${window.location.pathname}${window.location.search}`;
      router.replace(`/auth?mode=signin&next=${encodeURIComponent(next)}`);
    });
    return () => {
      active = false;
      sessionGeneration.current++;
      actionLock.current = null;
      subscription.unsubscribe();
    };
  }, [client, router, userId]);

  useEffect(() => {
    if (completion === "connected") {
      setFeedback({ kind: "status", text: "TikTok connected. Refresh to load your latest video metrics." });
    } else if (completion === "cancelled") {
      setFeedback({ kind: "status", text: "TikTok setup was cancelled. No account settings were changed." });
    } else if (completion === "failed") {
      setFeedback({ kind: "error", text: "TikTok setup could not be completed. Your existing account data is unchanged." });
    }
  }, [completion]);

  async function currentOwner() {
    const { data, error } = await client.auth.getUser();
    if (error || data.user?.id.toLowerCase() !== userId.toLowerCase()) {
      router.replace(`/auth?mode=signin&next=${encodeURIComponent(window.location.pathname)}`);
      throw new Error("auth_required");
    }
  }

  async function reloadAccounts(generation: number) {
    const next = await runWithOwnerAccess(client, userId, loadMyCreatorPerformance);
    if (generation !== sessionGeneration.current) return false;
    setAccounts(next);
    setLoadFailed(false);
    restoreNeeded.current = false;
    return true;
  }

  async function enablePerformance() {
    if (!available.tiktok || busyConnectionID || actionLock.current) return;
    const token = Symbol("tiktok-performance-connect");
    const generation = sessionGeneration.current;
    actionLock.current = token;
    setBusyConnectionID("connect");
    setFeedback(null);
    try {
      await currentOwner();
      if (generation !== sessionGeneration.current || actionLock.current !== token) return;
      const { data, error } = await runWithOwnerAccess(client, userId, (ownerClient) =>
        ownerClient.functions.invoke("tiktok-connection", {
          body: { action: "start_performance", surface: "web" },
        }));
      if (generation !== sessionGeneration.current || actionLock.current !== token) return;
      if (error) throw error;
      const { url } = getSupabaseConfig();
      const start = parseTikTokWebAuthorizationURL(
        data, url, Date.now(), ["user.info.basic", "video.list"],
      );
      if (!start) throw new Error("invalid_response");
      window.location.assign(start.authorizationURL);
    } catch (error) {
      if (generation !== sessionGeneration.current || actionLock.current !== token) return;
      setFeedback({ kind: "error", text: error instanceof Error && error.message === "auth_required"
        ? "Sign in again before connecting TikTok."
        : "TikTok couldn’t start the performance permission flow. Try again later." });
      setBusyConnectionID(null);
      actionLock.current = null;
    }
  }

  async function refreshPerformance(connectionID: string) {
    if (!available.tiktok || busyConnectionID || actionLock.current) return;
    const token = Symbol("tiktok-performance-refresh");
    const generation = sessionGeneration.current;
    actionLock.current = token;
    setBusyConnectionID(connectionID);
    setFeedback(null);
    try {
      await currentOwner();
      if (generation !== sessionGeneration.current || actionLock.current !== token) return;
      const { data, error } = await runWithOwnerAccess(client, userId, (ownerClient) =>
        ownerClient.functions.invoke("creator-performance", {
          body: { action: "refresh", connection_id: connectionID },
        }));
      if (generation !== sessionGeneration.current || actionLock.current !== token) return;
      if (error) throw error;
      if (!data || typeof data !== "object" || data.ok !== true || data.platform !== "tiktok"
          || data.reporting_period !== "lifetime_snapshot"
          || !Number.isSafeInteger(data.video_count) || data.video_count < 0
          || typeof data.feed_coverage_complete !== "boolean"
          || typeof data.refreshed_at !== "string" || !Number.isFinite(Date.parse(data.refreshed_at))) {
        throw new Error("invalid_response");
      }
      if (!await reloadAccounts(generation) || actionLock.current !== token) return;
      setFeedback({
        kind: "status",
        text: data.feed_coverage_complete
          ? `Updated lifetime metrics for ${data.video_count} recent TikTok videos.`
          : `Updated ${data.video_count} recent TikTok videos. More posts may be outside the latest-100 feed window.`,
      });
    } catch (error) {
      if (generation !== sessionGeneration.current || actionLock.current !== token) return;
      const code = errorCode(error);
      setFeedback({
        kind: "error",
        text: code === "http_error"
          ? "TikTok didn’t return performance data. Confirm the requested permission is still enabled."
          : error instanceof Error && error.message === "auth_required"
            ? "Sign in again before refreshing performance data."
            : "Performance data couldn’t refresh. Try again in a moment.",
      });
    } finally {
      if (actionLock.current === token) {
        actionLock.current = null;
        setBusyConnectionID(null);
      }
    }
  }

  if (!sessionChecked || sessionOwner?.toLowerCase() !== userId.toLowerCase()) {
    return <div className={`${styles.shell} role-desk role-desk--creator role-desk--${appearance}`}>
      <main className={styles.main} role={sessionChecked ? "alert" : "status"}>
        {sessionChecked ? "Your sign-in changed. Sign in again to view performance." : "Checking your sign-in…"}
      </main>
    </div>;
  }

  return <div className={`${styles.shell} role-desk role-desk--creator role-desk--${appearance}`}>
    <header className={`${styles.topbar} role-desk__header`}>
      <Link href="/" aria-label="Cosign home"><img src="/cosign-wordmark-aligned.png" alt="Cosign"/></Link>
      <span className="role-desk__role">Creator Office</span>
    </header>
    <main className={`${styles.main} role-desk__main`} aria-labelledby="creator-performance-title">
      <Link className={styles.back} href="/app/creator/office"><span aria-hidden="true">←</span> Creator Office</Link>
      <WorkspacePageHeading id="creator-performance-title" className={styles.heading}
        title="Performance"/>

      {feedback && <p className={feedback.kind === "error" ? styles.error : styles.status}
        role={feedback.kind === "error" ? "alert" : "status"}>{feedback.text}</p>}
      {!available.tiktok && <p className={styles.status}>TikTok performance controls are unavailable right now.</p>}

      {loadFailed ? <section className={styles.stateCard} role="alert">
        <p className={styles.kicker}>Performance data</p>
        <h2>Couldn’t load your accounts</h2>
        <p>Your TikTok connection status and metrics haven’t been changed.</p>
        <button className={styles.secondary} type="button" onClick={() => {
          setLoadFailed(true);
          const generation = sessionGeneration.current;
          void reloadAccounts(generation).catch(() => {
            if (generation === sessionGeneration.current) setLoadFailed(true);
          });
        }}>Try again</button>
      </section> : accounts.length === 0 ? <section className={`${styles.stateCard} ${styles.disconnected}`}>
        <h2>No TikTok account connected</h2>
        {available.tiktok && <><p>Connect TikTok to see metrics from your recent public videos.</p>
        <button className={styles.primary} type="button" disabled={busyConnectionID === "connect"}
          onClick={() => void enablePerformance()}>
          {busyConnectionID === "connect" ? "Opening TikTok…" : "Connect TikTok and enable metrics"}
        </button></>}
      </section> : <div className={styles.accountList}>
        {accounts.map((account) => <PerformanceAccount key={account.connection_id}
          account={account} busy={busyConnectionID !== null} available={available.tiktok}
          onEnable={enablePerformance} onRefresh={() => void refreshPerformance(account.connection_id)}/>) }
      </div>}

      <section className={styles.dataNotes} aria-label="Performance data details">
        <article className={styles.noteCard}>
          <span className={styles.noteIcon}><PerformanceIcon kind="permission"/></span>
          <div><h2>Your permission and data</h2>
            <p>Cosign requests TikTok access only after you authorize it. Remove access at any time from Social accounts.</p></div>
        </article>
        <article className={styles.noteCard}>
          <span className={styles.noteIcon}><PerformanceIcon kind="limits"/></span>
          <div><h2>Data limits</h2>
            <p>TikTok reports lifetime counts, YouTube reports each video over a recent 28-day window, and Instagram provides current follower and post counts. These measures use different reporting periods and aren’t comparable totals.</p></div>
        </article>
      </section>

      <div className={styles.platformSections}>
        <CreatorYouTubePerformanceSection userId={userId}
          available={available.youtube}
          dailyPostsAvailable={youtubeDailyPostsAvailable}
          initialAccounts={youtubeSnapshot.accounts}
          initialLoadFailed={youtubeSnapshot.failed}
          completion={youtubeCompletion}/>
        <CreatorInstagramPerformanceSection userId={userId}
          available={available.instagram}
          initialAccounts={instagramSnapshot.accounts}
          initialLoadFailed={instagramSnapshot.failed}/>
      </div>
    </main>
    <DeskNavigation role="creator" current="Office" ready={{ Office: true }} identityName={identityName}/>
  </div>;
}

function PerformanceIcon({ kind }: { kind: "permission" | "limits" }) {
  return <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.7"
    strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
    {kind === "permission"
      ? <><path d="M12 3 20 6.5v5.1c0 4.5-3 7.8-8 9.4-5-1.6-8-4.9-8-9.4V6.5L12 3Z"/><path d="M12 8v4"/><path d="M12 15.5h.01"/></>
      : <><path d="M4 20V11"/><path d="M10 20V5"/><path d="M16 20v-8"/><path d="M22 20H2"/></>}
  </svg>;
}

function PerformanceAccount({ account, busy, available, onEnable, onRefresh }: {
  account: CreatorPerformanceAccount;
  busy: boolean;
  available: boolean;
  onEnable: () => void;
  onRefresh: () => void;
}) {
  if (!account.has_video_list_scope) return <section className={styles.stateCard}>
    <p className={styles.kicker}>TikTok account</p>
    <h2>{account.provider_display_name || "Connected account"}</h2>
    <p>{available ? "Performance sharing is off. Authorize TikTok’s video-list permission to retrieve metrics." : "Performance sharing is off."}</p>
    {available && <button className={styles.primary} type="button" disabled={busy} onClick={onEnable}>
      {busy ? "Opening TikTok…" : "Allow performance data"}
    </button>}
  </section>;

  const totals = account.videos.reduce((sum, video) => ({
    views: sum.views + BigInt(video.view_count),
    likes: sum.likes + BigInt(video.like_count),
    comments: sum.comments + BigInt(video.comment_count),
    shares: sum.shares + BigInt(video.share_count),
  }), {
    views: BigInt(0), likes: BigInt(0), comments: BigInt(0), shares: BigInt(0),
  });

  return <section className={styles.accountCard}>
    <div className={styles.accountHeading}>
      <div><p className={styles.kicker}>TikTok · lifetime snapshots</p>
        <h2>{account.provider_display_name || "Connected account"}</h2></div>
      {available && <button className={styles.secondary} type="button" disabled={busy} onClick={onRefresh}>
        {busy ? "Refreshing…" : "Refresh data"}
      </button>}
    </div>
    <p className={styles.updated}>Last updated {formatDate(account.last_success_at)}</p>
    {account.videos.length === 0 ? <p className={styles.empty}>No saved video metrics yet.</p>
      : <>
        <dl className={styles.metrics}>
          {([
            ["Views", totals.views], ["Likes", totals.likes],
            ["Comments", totals.comments], ["Shares", totals.shares],
          ] as [string, bigint][]).map(([label, value]) =>
            <div key={label}><dt>{label}</dt><dd>{wholeNumber.format(value)}</dd></div>)}
        </dl>
        <div className={styles.videoList}>
          <div className={styles.videoListHeading}><h3>Recent videos</h3><span>{account.videos.length} of up to 100</span></div>
          {account.sync_state === "partial" && <p className={styles.empty}>
            TikTok returned more posts than this feed window contains. Totals use only the latest 100 returned posts.
          </p>}
          {account.videos.slice(0, 12).map((video) => <a className={styles.videoRow} key={video.content_id}
            href={video.content_url} target="_blank" rel="noreferrer">
            <span><strong>{new Intl.DateTimeFormat("en-US", { dateStyle: "medium" }).format(new Date(video.content_created_at))}</strong>
              <small>Updated {formatDate(video.retrieved_at)}</small></span>
            <span className={styles.videoMetrics}>{wholeNumber.format(video.view_count)} views · {wholeNumber.format(video.like_count)} likes</span>
            <span aria-hidden="true">↗</span>
          </a>)}
        </div>
      </>}
  </section>;
}
