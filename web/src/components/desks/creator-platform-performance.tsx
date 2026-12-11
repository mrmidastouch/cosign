"use client";

import Link from "next/link";
import { useRouter } from "next/navigation";
import { useEffect, useMemo, useRef, useState } from "react";
import { createBrowserSupabaseClient } from "@/lib/supabase/browser";
import { runWithOwnerAccess } from "@/lib/supabase/owner-access";
import {
  loadMyCreatorInstagramPerformance,
  loadMyCreatorYouTubePerformance,
  refreshCreatorPerformance,
  type CreatorInstagramPerformanceAccount,
  type CreatorYouTubePerformanceAccount,
} from "@/lib/supabase/creator-performance";
import { getSupabaseConfig } from "@/lib/supabase/config";
import { parseYouTubeChannelOptions, parseYouTubeWebAuthorization, parseYouTubeWebCompletion } from "@/lib/youtube-web-connection.mjs";
import styles from "./creator-performance.module.css";

type OAuthCompletion = { state: string; result: "connected" | "multiple_channels" | "cancelled" | "failed" } | null;
type Feedback = { kind: "status" | "error"; text: string } | null;
const wholeNumber = new Intl.NumberFormat("en-US", { maximumFractionDigits: 0 });
const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;

function formatDate(value: string | null) {
  if (!value || !Number.isFinite(Date.parse(value))) return "Not yet refreshed";
  return new Intl.DateTimeFormat("en-US", { dateStyle: "medium", timeStyle: "short" }).format(new Date(value));
}

function cleanOAuthQuery() {
  const url = new URL(window.location.href);
  url.searchParams.delete("youtube_result");
  url.searchParams.delete("youtube_state");
  return `${url.pathname}${url.search}${url.hash}`;
}

export function CreatorYouTubePerformanceSection({
  userId, initialAccounts, initialLoadFailed, completion, available, dailyPostsAvailable = false,
}: {
  userId: string;
  initialAccounts: CreatorYouTubePerformanceAccount[];
  initialLoadFailed: boolean;
  completion: OAuthCompletion;
  available: boolean;
  dailyPostsAvailable?: boolean;
}) {
  const client = useMemo(() => createBrowserSupabaseClient(), []);
  const router = useRouter();
  const [accounts, setAccounts] = useState(initialAccounts);
  const [loadFailed, setLoadFailed] = useState(initialLoadFailed);
  const [busyConnectionID, setBusyConnectionID] = useState<string | "connect" | null>(null);
  const [busyRefreshKind, setBusyRefreshKind] = useState<"report" | "posts" | null>(null);
  const [feedback, setFeedback] = useState<Feedback>(null);
  const [channelOptions, setChannelOptions] = useState<{ id: string; name: string }[] | null>(null);
  const [pendingChannel, setPendingChannel] = useState<string | null>(null);
  const handledOAuthState = useRef<string | null>(null);
  const selectionInFlight = useRef(false);
  const refreshInFlight = useRef(false);
  const connectInFlight = useRef<symbol | null>(null);
  const connectGeneration = useRef(0);
  const refreshToken = useRef<symbol | null>(null);
  const selectionToken = useRef<symbol | null>(null);

  async function currentOwner(isCurrent: () => boolean = () => true) {
    const { data, error } = await client.auth.getUser();
    if (!isCurrent()) throw new Error("stale_session");
    if (error || data.user?.id.toLowerCase() !== userId.toLowerCase()) {
      router.replace(`/auth?mode=signin&next=${encodeURIComponent(window.location.pathname)}`);
      throw new Error("auth_required");
    }
  }

  async function reload(generation = connectGeneration.current) {
    const next = await runWithOwnerAccess(client, userId, loadMyCreatorYouTubePerformance);
    if (generation !== connectGeneration.current) return false;
    setAccounts(next);
    setLoadFailed(false);
    return true;
  }

  async function selectionReceipt(state: string, channelID: string) {
    return runWithOwnerAccess(client, userId, async (ownerClient) => {
      const response = await ownerClient.functions.invoke("youtube-connection", {
        body: { action: "selection_receipt", state, channel_id: channelID },
      });
      if (response.error) {
        if (response.error.context instanceof Response && response.error.context.status === 409) {
          const body = await response.error.context.clone().json().catch(() => null);
          if (body?.error === "selection_mismatch") return { kind: "mismatch" as const };
        }
        throw response.error;
      }
      if (!parseYouTubeWebCompletion(response.data, state)) throw new Error("invalid_completion");
      return { kind: "matched" as const, data: response.data };
    });
  }

  async function resolveSelectionMismatch(storageKey: string, generation = connectGeneration.current) {
    window.sessionStorage.removeItem(storageKey);
    setChannelOptions(null);
    setPendingChannel(null);
    setLoadFailed(true);
    setFeedback({ kind: "error", text: "Another channel was connected in another tab. Review your connected account before continuing." });
    router.replace(cleanOAuthQuery(), { scroll: false });
    await reload(generation).catch(() => {
      if (generation === connectGeneration.current) setLoadFailed(true);
    });
  }

  async function connect() {
    if (!available || busyConnectionID || connectInFlight.current || refreshInFlight.current || selectionInFlight.current) return;
    const token = Symbol("youtube-connect");
    const generation = connectGeneration.current;
    connectInFlight.current = token;
    setBusyConnectionID("connect");
    setFeedback(null);
    try {
      await currentOwner(() => generation === connectGeneration.current && connectInFlight.current === token);
      if (generation !== connectGeneration.current || connectInFlight.current !== token) return;
      const data = await runWithOwnerAccess(client, userId, async (ownerClient) => {
        const response = await ownerClient.functions.invoke("youtube-connection", {
          body: { action: "start", surface: "web" },
        });
        if (response.error) throw response.error;
        return response.data;
      });
      if (generation !== connectGeneration.current || connectInFlight.current !== token) return;
      const { url } = getSupabaseConfig();
      const start = parseYouTubeWebAuthorization(data, url);
      if (!start) throw new Error("invalid_response");
      window.location.assign(start.authorizationURL);
    } catch (error) {
      if (generation !== connectGeneration.current || connectInFlight.current !== token) return;
      const status = error instanceof Error && error.message === "auth_required";
      setFeedback({ kind: "error", text: status
        ? "Sign in again before connecting YouTube."
        : "YouTube couldn’t start its secure connection. Provider setup may still be pending." });
      setBusyConnectionID(null);
      connectInFlight.current = null;
    }
  }

  async function refresh(connectionID: string) {
    if (!available || busyConnectionID || connectInFlight.current || selectionInFlight.current || refreshInFlight.current || !uuidPattern.test(connectionID)) return;
    const token = Symbol("youtube-report-refresh");
    const generation = connectGeneration.current;
    refreshToken.current = token;
    refreshInFlight.current = true;
    setBusyConnectionID(connectionID);
    setBusyRefreshKind("report");
    setFeedback(null);
    try {
      const receipt = await runWithOwnerAccess(client, userId,
        (ownerClient) => refreshCreatorPerformance(ownerClient, "youtube", connectionID));
      if (generation !== connectGeneration.current || refreshToken.current !== token) return;
      if (!await reload(generation) || refreshToken.current !== token) return;
      setFeedback({ kind: "status", text: `Updated the 28-day report for ${receipt.count} YouTube videos.` });
    } catch (error) {
      if (generation !== connectGeneration.current || refreshToken.current !== token) return;
      setFeedback({ kind: "error", text: error instanceof Error && error.message === "auth_required"
        ? "Sign in again before refreshing YouTube analytics."
        : "YouTube analytics couldn’t refresh. Check access and try again." });
    } finally {
      if (refreshToken.current === token) {
        refreshToken.current = null;
        refreshInFlight.current = false;
        setBusyRefreshKind(null);
        setBusyConnectionID(null);
      }
    }
  }

  async function refreshDailyPosts(connectionID: string) {
    if (!available || !dailyPostsAvailable || busyConnectionID || connectInFlight.current || selectionInFlight.current || refreshInFlight.current || !uuidPattern.test(connectionID)) return;
    const token = Symbol("youtube-posts-refresh");
    const generation = connectGeneration.current;
    refreshToken.current = token;
    refreshInFlight.current = true;
    setBusyConnectionID(connectionID);
    setBusyRefreshKind("posts");
    setFeedback(null);
    try {
      const result = await runWithOwnerAccess(client, userId, (ownerClient) =>
        ownerClient.functions.invoke("youtube-campaign-post-sync", {
          body: { action: "refresh_daily_posts", connection_id: connectionID },
        }));
      if (generation !== connectGeneration.current || refreshToken.current !== token) return;
      const data = result.data;
      if (result.error || !data || data.ok !== true || data.platform !== "youtube"
          || !Number.isSafeInteger(data.post_count) || data.post_count < 0 || data.post_count > 200
          || (data.coverage !== "ready" && data.coverage !== "partial")
          || typeof data.refreshed_at !== "string" || !Number.isFinite(Date.parse(data.refreshed_at))) {
        throw new Error("public_posts_refresh_failed");
      }
      setFeedback({ kind: "status", text: data.coverage === "partial"
        ? "Public uploads refreshed. Older videos may be outside the available feed."
        : "Public uploads refreshed. Return to your daily quests to see verified progress." });
    } catch {
      if (generation !== connectGeneration.current || refreshToken.current !== token) return;
      setFeedback({ kind: "error", text: "Public uploads couldn’t refresh. Check channel access and try again." });
    } finally {
      if (refreshToken.current === token) {
        refreshToken.current = null;
        refreshInFlight.current = false;
        setBusyRefreshKind(null);
        setBusyConnectionID(null);
      }
    }
  }

  useEffect(() => {
    let active = true;
    const expectedOwner = userId.toLowerCase();
    const { data: { subscription } } = client.auth.onAuthStateChange((_event, session) => {
      if (!active) return;
      if (session?.user.id.toLowerCase() === expectedOwner) return;
      connectGeneration.current++;
      connectInFlight.current = null;
      refreshToken.current = null;
      refreshInFlight.current = false;
      selectionToken.current = null;
      selectionInFlight.current = false;
      setBusyRefreshKind(null);
      setBusyConnectionID(null);
      setAccounts([]);
      setChannelOptions(null);
      setPendingChannel(null);
      setFeedback(null);
      router.replace(`/auth?mode=signin&next=${encodeURIComponent(window.location.pathname)}`);
    });
    return () => { active = false; connectGeneration.current++; connectInFlight.current = null; refreshToken.current = null; selectionToken.current = null; subscription.unsubscribe(); };
  }, [client, router, userId]);

  useEffect(() => {
    if (!available || !completion || handledOAuthState.current === completion.state) return;
    handledOAuthState.current = completion.state;
    let active = true;
    const generation = connectGeneration.current;
    const isCurrent = () => active && generation === connectGeneration.current;
    void (async () => {
      let clearQuery = false;
      try {
        await currentOwner(isCurrent);
        if (!isCurrent()) return;
        if (completion.result === "cancelled") {
          setFeedback({ kind: "status", text: "Google sign-in was cancelled. Your existing connections are unchanged." });
          clearQuery = true;
        } else if (completion.result === "failed") {
          setFeedback({ kind: "error", text: "YouTube couldn’t be connected. Your existing account data is unchanged." });
          clearQuery = true;
        } else if (completion.result === "multiple_channels") {
          const storageKey = `cosign:youtube-selection:${userId.toLowerCase()}:${completion.state}`;
          let pending: string | null;
          try { pending = window.sessionStorage.getItem(storageKey); }
          catch { throw new Error("storage_unavailable"); }
          if (pending && !/^[A-Za-z0-9_-]{1,64}$/.test(pending)) throw new Error("invalid_selection");
          if (pending) {
            try {
              const receipt = await selectionReceipt(completion.state, pending);
              if (!isCurrent()) return;
              if (receipt.kind === "mismatch") {
                await resolveSelectionMismatch(storageKey, generation);
                return;
              }
              if (receipt.kind === "matched") {
                window.sessionStorage.removeItem(storageKey);
                if (isCurrent()) {
                  setFeedback({ kind: "status", text: "YouTube connected. Continue Creator setup when you’re ready." });
                  clearQuery = true;
                  const next = await runWithOwnerAccess(client, userId, loadMyCreatorYouTubePerformance)
                    .catch(() => { if (isCurrent()) setLoadFailed(true); return null; });
                  if (isCurrent() && next) setAccounts(next);
                }
                return;
              }
            } catch { if (!isCurrent()) return; /* Keep the saved selection for retry. */ }
          }
          const data = await runWithOwnerAccess(client, userId, async (ownerClient) => {
            const response = await ownerClient.functions.invoke("youtube-connection", {
              body: { action: "list_channels", state: completion.state },
            });
            if (response.error?.context instanceof Response && response.error.context.status === 410) {
              return { expired: true };
            }
            if (response.error) throw response.error;
            return response.data;
          });
          if (!isCurrent()) return;
          if (data?.expired === true) {
            window.sessionStorage.removeItem(storageKey);
            if (isCurrent()) setFeedback({ kind: "error", text: "The channel selection expired. Connect YouTube again to continue." });
            clearQuery = true;
            return;
          }
          const options = parseYouTubeChannelOptions(data) as { id: string; name: string }[] | null;
          if (!options || (pending && !options.some((option) => option.id === pending))) throw new Error("invalid_options");
          if (isCurrent()) { setPendingChannel(pending); setChannelOptions(options); }
        } else {
          const data = await runWithOwnerAccess(client, userId, async (ownerClient) => {
            const response = await ownerClient.functions.invoke("youtube-connection", {
              body: { action: "complete", state: completion.state },
            });
            if (response.error) throw response.error;
            return response.data;
          });
          const receipt = parseYouTubeWebCompletion(data, completion.state);
          if (!receipt) throw new Error("invalid_completion");
          if (!isCurrent()) return;
          clearQuery = true;
          setFeedback({ kind: "status", text: "YouTube connected. You can continue setup or refresh your report." });
          let refreshed = false;
          let videoCount = 0;
          try {
            const refreshReceipt = await runWithOwnerAccess(client, userId,
              (ownerClient) => refreshCreatorPerformance(ownerClient, "youtube", receipt.connectionID));
            refreshed = true;
            videoCount = refreshReceipt.count;
          } catch {
            // Keep the confirmed connection; the visible card provides a retry action.
          }
          if (!isCurrent()) return;
          const next = await runWithOwnerAccess(client, userId, loadMyCreatorYouTubePerformance)
            .catch(() => null);
          if (!isCurrent()) return;
          if (!next) { setLoadFailed(true); return; }
          setAccounts(next);
          setLoadFailed(false);
          setFeedback({ kind: refreshed ? "status" : "error", text: refreshed
            ? `YouTube connected. Updated the 28-day report for ${videoCount} videos.`
            : "YouTube connected. Refresh the report when provider access is ready." });
        }
      } catch {
        if (isCurrent()) setFeedback({ kind: "error", text: "Cosign couldn’t confirm the YouTube connection. Refresh this page and try again." });
      } finally {
        if (isCurrent() && clearQuery) router.replace(cleanOAuthQuery(), { scroll: false });
      }
    })();
    return () => {
      active = false;
      if (handledOAuthState.current === completion.state) handledOAuthState.current = null;
    };
  }, [available, client, completion, router, userId]);

  async function selectChannel(channelID: string) {
    if (!completion || completion.result !== "multiple_channels" || busyConnectionID || connectInFlight.current || refreshInFlight.current || selectionInFlight.current
        || !channelOptions?.some((option) => option.id === channelID)
        || (pendingChannel && pendingChannel !== channelID)) return;
    const token = Symbol("youtube-select-channel");
    const generation = connectGeneration.current;
    const isCurrent = () => generation === connectGeneration.current && selectionToken.current === token;
    selectionToken.current = token;
    selectionInFlight.current = true;
    const storageKey = `cosign:youtube-selection:${userId.toLowerCase()}:${completion.state}`;
    try { window.sessionStorage.setItem(storageKey, channelID); }
    catch {
      selectionInFlight.current = false;
      selectionToken.current = null;
      setFeedback({ kind: "error", text: "Browser storage is unavailable. Enable it before choosing a channel." });
      return;
    }
    setPendingChannel(channelID);
    setBusyConnectionID("connect");
    setFeedback(null);
    try {
      let data;
      try {
        data = await runWithOwnerAccess(client, userId, async (ownerClient) => {
          const response = await ownerClient.functions.invoke("youtube-connection", {
            body: { action: "select_channel", state: completion.state, channel_id: channelID },
          });
          if (response.error) throw response.error;
          return response.data;
        });
      } catch {
        if (!isCurrent()) return;
        const receipt = await selectionReceipt(completion.state, channelID);
        if (!isCurrent()) return;
        if (receipt.kind === "mismatch") {
          await resolveSelectionMismatch(storageKey, generation);
          return;
        }
        data = receipt.data;
      }
      if (!isCurrent()) return;
      if (!parseYouTubeWebCompletion(data, completion.state)) throw new Error("invalid_completion");
      window.sessionStorage.removeItem(storageKey);
      setChannelOptions(null);
      setPendingChannel(null);
      setFeedback({ kind: "status", text: "YouTube connected. Continue Creator setup when you’re ready." });
      router.replace(cleanOAuthQuery(), { scroll: false });
      await reload(generation).catch(() => { if (isCurrent()) setLoadFailed(true); });
    } catch {
      if (!isCurrent()) return;
      setFeedback({ kind: "error", text: "The channel selection could not be confirmed. Retry the same channel or refresh this page." });
    } finally {
      if (selectionToken.current === token) {
        selectionToken.current = null;
        selectionInFlight.current = false;
        setBusyConnectionID(null);
      }
    }
  }

  async function cancelChannelSelection() {
    if (!completion || completion.result !== "multiple_channels" || busyConnectionID || connectInFlight.current || refreshInFlight.current || selectionInFlight.current) return;
    const token = Symbol("youtube-cancel-selection");
    const generation = connectGeneration.current;
    const isCurrent = () => generation === connectGeneration.current && selectionToken.current === token;
    selectionToken.current = token;
    selectionInFlight.current = true;
    setBusyConnectionID("connect");
    setFeedback(null);
    try {
      const result = await runWithOwnerAccess(client, userId, async (ownerClient) => {
        const response = await ownerClient.functions.invoke("youtube-connection", {
          body: { action: "cancel", state: completion.state },
        });
        if (response.error) throw response.error;
        return response.data;
      });
      if (!isCurrent()) return;
      if (result?.ok !== true) throw new Error("cancel_unconfirmed");
      window.sessionStorage.removeItem(`cosign:youtube-selection:${userId.toLowerCase()}:${completion.state}`);
      setChannelOptions(null);
      setPendingChannel(null);
      setFeedback({ kind: "status", text: "Channel selection cancelled." });
      router.replace(cleanOAuthQuery(), { scroll: false });
    } catch {
      if (!isCurrent()) return;
      setFeedback({ kind: "error", text: "The cancellation could not be confirmed. Refresh this page to check the connection." });
    } finally {
      if (selectionToken.current === token) {
        selectionToken.current = null;
        selectionInFlight.current = false;
        setBusyConnectionID(null);
      }
    }
  }

  return <section className={styles.platformSection} aria-labelledby="youtube-performance-heading">
    <div className={styles.platformHeading}>
      <div><p className={styles.kicker}>YouTube</p><h2 id="youtube-performance-heading">Channel performance</h2>
        <p>Read-only video metrics from a recent 28-day reporting window.</p></div>
      {available && !loadFailed && accounts.length === 0 && completion?.result !== "multiple_channels" && <button className={styles.primary} type="button"
        disabled={busyConnectionID === "connect"} onClick={() => void connect()}>
        {busyConnectionID === "connect" ? "Opening Google…" : "Connect YouTube"}
      </button>}
    </div>
    {feedback && <p className={feedback.kind === "error" ? styles.error : styles.status}
      role={feedback.kind === "error" ? "alert" : "status"}>{feedback.text}</p>}
    {channelOptions && <section className={styles.stateCard} aria-labelledby="youtube-channel-selection">
      <h3 id="youtube-channel-selection">Choose your YouTube channel</h3>
      <p>{pendingChannel ? "Retry your selected channel to confirm the connection." : "Choose the channel you want to connect."}</p>
      {channelOptions.map((option) => <button className={styles.secondary} key={option.id} type="button"
        disabled={busyConnectionID !== null || Boolean(pendingChannel && pendingChannel !== option.id)}
        onClick={() => void selectChannel(option.id)}>{pendingChannel === option.id ? `Retry ${option.name}` : option.name}</button>)}
      <button className={styles.secondary} type="button" disabled={busyConnectionID !== null}
        onClick={() => void cancelChannelSelection()}>Cancel connection</button>
    </section>}
    {!available && <p className={styles.status}>YouTube performance controls are unavailable right now.</p>}
    {loadFailed ? <section className={styles.stateCard} role="alert">
      <h3>YouTube analytics couldn’t load</h3><p>Your connection and saved report haven’t been changed.</p>
      <button className={styles.secondary} type="button" onClick={() => void reload().catch(() => setLoadFailed(true))}>Try again</button>
    </section> : accounts.length === 0 ? <p className={styles.platformEmpty}>
      {available ? "Connect your channel to request read-only YouTube Analytics access." : "No YouTube channel connected."}
    </p> : <div className={styles.accountList}>{accounts.map((account) => <article className={styles.accountCard}
      key={account.connection_id}>
      <div className={styles.accountHeading}><div><h3>{account.display_handle || "Connected YouTube channel"}</h3>
        <p className={styles.updated}>Last updated {formatDate(account.last_success_at)}</p></div>
        {available && <button className={styles.secondary} type="button" disabled={busyConnectionID !== null}
          onClick={() => void refresh(account.connection_id)}>
          {busyConnectionID === account.connection_id && busyRefreshKind === "report" ? "Refreshing report…" : "Refresh report"}
        </button>}</div>
      {available && dailyPostsAvailable && <button className={styles.secondary} type="button"
        disabled={busyConnectionID !== null} onClick={() => void refreshDailyPosts(account.connection_id)}>
        {busyConnectionID === account.connection_id && busyRefreshKind === "posts"
          ? "Refreshing public uploads…" : "Refresh public uploads for quests"}
      </button>}
      {account.videos.length === 0 ? <p className={styles.empty}>
        {account.failure_code === "token_expired"
          ? "Google access expired. Reconnect this channel, then refresh the report."
          : "YouTube hasn’t returned video metrics for the current reporting period yet."}
      </p> : <>
        <YouTubeVideoResults videos={account.videos}/>
      </>}
    </article>)}</div>}
    <p className={styles.platformFootnote}>Metrics are per video, not a channel-wide total. Cosign cannot upload or change your videos.</p>
  </section>;
}

function YouTubeVideoResults({ videos }: { videos: CreatorYouTubePerformanceAccount["videos"] }) {
  const [visibleCount, setVisibleCount] = useState(12);
  const headingRef = useRef<HTMLHeadingElement>(null);
  const shown = Math.min(visibleCount, videos.length);
  function reveal(count: number) {
    if (count >= videos.length) headingRef.current?.focus();
    setVisibleCount(count);
  }
  return <div className={styles.videoList}>
    <div className={styles.videoListHeading}>
      <h3 ref={headingRef} tabIndex={-1}>Video results</h3><span aria-live="polite">Showing {shown} of {videos.length}</span>
    </div>
    {videos.length === 200 && <p className={styles.empty}>This report includes up to 200 videos.</p>}
    {videos.slice(0, shown).map((video) => <a className={styles.videoRow}
      key={`${video.video_id}:${video.period_end}`} href={video.video_url} target="_blank" rel="noreferrer">
      <span><strong>Video {video.video_id.slice(-5)}</strong>
        <small>{video.period_start} to {video.period_end} · updated {formatDate(video.retrieved_at)}</small></span>
      <span className={styles.videoMetrics}>{wholeNumber.format(video.view_count)} views · {wholeNumber.format(video.like_count)} net likes</span>
      <span aria-hidden="true">↗</span>
    </a>)}
    {shown < videos.length && <div className={styles.videoListActions}>
      <button className={styles.secondary} type="button"
        onClick={() => reveal(Math.min(shown + 12, videos.length))}>
        Show more videos
      </button>
      {videos.length - shown > 12 && <button className={styles.secondary} type="button"
        onClick={() => reveal(videos.length)}>
        Show all {videos.length} videos
      </button>}
    </div>}
  </div>;
}

export function CreatorInstagramPerformanceSection({
  userId, initialAccounts, initialLoadFailed, available,
}: {
  userId: string;
  initialAccounts: CreatorInstagramPerformanceAccount[];
  initialLoadFailed: boolean;
  available: boolean;
}) {
  const client = useMemo(() => createBrowserSupabaseClient(), []);
  const router = useRouter();
  const [accounts, setAccounts] = useState(initialAccounts);
  const [loadFailed, setLoadFailed] = useState(initialLoadFailed);
  const [busyConnectionID, setBusyConnectionID] = useState<string | null>(null);
  const [feedback, setFeedback] = useState<Feedback>(null);
  const refreshLock = useRef<symbol | null>(null);
  const sessionGeneration = useRef(0);

  async function currentOwner() {
    const { data, error } = await client.auth.getUser();
    if (error || data.user?.id.toLowerCase() !== userId.toLowerCase()) {
      router.replace(`/auth?mode=signin&next=${encodeURIComponent(window.location.pathname)}`);
      throw new Error("auth_required");
    }
  }

  async function reload(generation = sessionGeneration.current) {
    const next = await runWithOwnerAccess(client, userId, loadMyCreatorInstagramPerformance);
    if (generation !== sessionGeneration.current) return false;
    setAccounts(next);
    setLoadFailed(false);
    return true;
  }

  async function refresh(connectionID: string) {
    if (!available || busyConnectionID || refreshLock.current || !uuidPattern.test(connectionID)) return;
    const token = Symbol("instagram-performance-refresh");
    const generation = sessionGeneration.current;
    refreshLock.current = token;
    setBusyConnectionID(connectionID);
    setFeedback(null);
    try {
      await currentOwner();
      if (generation !== sessionGeneration.current || refreshLock.current !== token) return;
      await runWithOwnerAccess(client, userId, (ownerClient) =>
        refreshCreatorPerformance(ownerClient, "instagram", connectionID));
      if (generation !== sessionGeneration.current || refreshLock.current !== token) return;
      if (!await reload(generation) || refreshLock.current !== token) return;
      setFeedback({ kind: "status", text: "Instagram profile counts were updated." });
    } catch (error) {
      if (generation !== sessionGeneration.current || refreshLock.current !== token) return;
      setFeedback({ kind: "error", text: error instanceof Error && error.message === "auth_required"
        ? "Sign in again before refreshing Instagram metrics."
        : "Instagram metrics couldn’t refresh. Check account access and try again." });
    } finally {
      if (refreshLock.current === token) {
        refreshLock.current = null;
        setBusyConnectionID(null);
      }
    }
  }

  useEffect(() => {
    let active = true;
    const expectedOwner = userId.toLowerCase();
    const { data: { subscription } } = client.auth.onAuthStateChange((_event, session) => {
      if (!active || session?.user.id.toLowerCase() === expectedOwner) return;
      sessionGeneration.current++;
      refreshLock.current = null;
      setBusyConnectionID(null);
      setAccounts([]);
      setFeedback(null);
      router.replace(`/auth?mode=signin&next=${encodeURIComponent(window.location.pathname)}`);
    });
    return () => { active = false; sessionGeneration.current++; refreshLock.current = null; subscription.unsubscribe(); };
  }, [client, router, userId]);

  return <section className={styles.platformSection} aria-labelledby="instagram-performance-heading">
    <div className={styles.platformHeading}><div><p className={styles.kicker}>Instagram</p>
      <h2 id="instagram-performance-heading">Professional account metrics</h2>
      <p>Current, provider-verified follower and post counts.</p></div></div>
    {feedback && <p className={feedback.kind === "error" ? styles.error : styles.status}
      role={feedback.kind === "error" ? "alert" : "status"}>{feedback.text}</p>}
    {!available && <p className={styles.status}>Instagram performance controls are unavailable right now.</p>}
    {loadFailed ? <section className={styles.stateCard} role="alert">
      <h3>Instagram metrics couldn’t load</h3><p>Your connection and saved metrics haven’t been changed.</p>
      <button className={styles.secondary} type="button" onClick={() => {
        const generation = sessionGeneration.current;
        void reload(generation).catch(() => {
          if (generation === sessionGeneration.current) setLoadFailed(true);
        });
      }}>Try again</button>
    </section> : accounts.length === 0 ? <div className={styles.platformEmpty}>
      <p>{available ? "Connect a professional Instagram account to request its current profile counts." : "No Instagram account connected."}</p>
      {available && <Link className={styles.secondaryLink} href="/app/creator/profile/accounts">Open Social accounts</Link>}
    </div> : <div className={styles.accountList}>{accounts.map((account) => <article className={styles.accountCard}
      key={account.connection_id}>
      <div className={styles.accountHeading}><div><h3>{account.display_handle
        ? `@${account.display_handle.replace(/^@+/, "")}` : "Connected Instagram account"}</h3>
        <p className={styles.updated}>Last updated {formatDate(account.last_success_at)}</p></div>
        {available && <button className={styles.secondary} type="button" disabled={busyConnectionID !== null}
          onClick={() => void refresh(account.connection_id)}>
          {busyConnectionID === account.connection_id ? "Refreshing…" : "Refresh counts"}
        </button>}</div>
      {account.verified && account.follower_count !== null && account.media_count !== null ? <dl className={styles.metrics}>
        <div><dt>Followers</dt><dd>{wholeNumber.format(account.follower_count)}</dd></div>
        <div><dt>Posts</dt><dd>{wholeNumber.format(account.media_count)}</dd></div>
      </dl> : <p className={styles.empty}>{!available ? "No saved verified profile snapshot yet."
        : account.failure_code === "token_expired"
        ? "Instagram access expired. Reconnect it in Social accounts, then refresh here."
        : "No verified profile snapshot yet. Refresh to request the current counts."}</p>}
    </article>)}</div>}
    <p className={styles.platformFootnote}>These are current profile counters, not historical reach, views, or engagement analytics.</p>
  </section>;
}
