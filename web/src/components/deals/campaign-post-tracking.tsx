"use client";

import Link from "next/link";
import { useCallback, useEffect, useMemo, useRef, useState } from "react";
import { useRouter } from "next/navigation";
import { createBrowserSupabaseClient } from "@/lib/supabase/browser";
import { isDealReadAccessDenied } from "@/lib/supabase/deal-access";
import { OwnerSessionMismatchError, runWithOwnerAccess } from "@/lib/supabase/owner-access";
import { subscribeToMyNotificationChanges } from "@/lib/supabase/in-app-notifications";
import { startVisibleOnlineRefreshPoll } from "@/lib/visible-online-refresh-poll";
import {
  canRetryCampaignPostLink, clearCampaignPostLink, pinCampaignPostLink, readPendingCampaignPostLinks, recoverCampaignPostLink,
} from "@/lib/campaign-post-link-attempt";
import {
  campaignPostPlatformNames,
  linkMyCreatorCampaignPost,
  listBrandCampaignPostLinks,
  listMyCreatorCampaignPosts,
  readBrandCampaignPostNoticeTarget,
  readCreatorCampaignPostLinkReceipt,
  refreshMyCampaignPostFeed,
  type BrandCampaignPostLink,
  type CampaignPostLinkInput,
  type CampaignPostPlatform,
  type CreatorCampaignPostCandidate,
  type CreatorCampaignPostLinkReceipt,
} from "@/lib/supabase/campaign-post-tracking";
import styles from "./campaign-post-tracking.module.css";

const dateTime = new Intl.DateTimeFormat(undefined, { dateStyle: "medium", timeStyle: "short" });
function messageForError(error: unknown, fallback: string): string {
  return error instanceof OwnerSessionMismatchError
    ? "Your sign-in changed. Sign in again to continue."
    : fallback;
}

function postKey(connectionID: string, contentID: string | null) {
  return `${connectionID}:${contentID}`;
}

export function CreatorCampaignPostTrackingPanel({
  dealID, userID, platform, canLink,
}: { dealID: string; userID: string; platform: CampaignPostPlatform; canLink: boolean }) {
  const client = useMemo(() => createBrowserSupabaseClient(), []);
  const router = useRouter();
  const [verifiedOwner, setVerifiedOwner] = useState<string | null>(null);
  const [candidates, setCandidates] = useState<CreatorCampaignPostCandidate[]>([]);
  const [pending, setPending] = useState<CampaignPostLinkInput[]>([]);
  const [confirmed, setConfirmed] = useState<CreatorCampaignPostLinkReceipt[]>([]);
  const [busy, setBusy] = useState(false);
  const [busyPost, setBusyPost] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [linkError, setLinkError] = useState<string | null>(null);
  const [notice, setNotice] = useState<string | null>(null);
  const generation = useRef(0);
  const linkOperation = useRef<symbol | null>(null);
  const expectedDealID = dealID.toLowerCase();
  const expectedUserID = userID.toLowerCase();
  const ownerReady = verifiedOwner === expectedUserID;
  const scope = useMemo(() => ({ userID: expectedUserID, dealID: expectedDealID, platform }),
    [expectedUserID, expectedDealID, platform]);
  const headingID = `creator-post-tracking-${expectedDealID}`;
  const platformLabel = campaignPostPlatformNames[platform];
  const visible = canLink || (ownerReady && (pending.length > 0 || confirmed.length > 0));

  useEffect(() => {
    if (!visible || window.location.hash !== `#${headingID}`) return;
    // An archived deal may mount this section after the saved request is restored.
    const frame = window.requestAnimationFrame(() => {
      document.getElementById(headingID)?.scrollIntoView({ block: "start" });
    });
    return () => window.cancelAnimationFrame(frame);
  }, [headingID, visible]);

  const acceptReceipt = useCallback((attempt: CampaignPostLinkInput, receipt: CreatorCampaignPostLinkReceipt) => {
    try { clearCampaignPostLink(window.sessionStorage, scope, attempt); } catch { /* Rechecking the same receipt is safe. */ }
    setPending((current) => current.filter((item) => item.requestID !== attempt.requestID));
    setConfirmed((current) => [
      ...current.filter((item) => item.connection_id !== receipt.connection_id
        || item.provider_content_id !== receipt.provider_content_id), receipt,
    ]);
  }, [scope]);

  const reload = useCallback(async () => {
    const current = ++generation.current;
    setBusy(true);
    setBusyPost(null);
    setError(null);
    setNotice(null);
    let saved: CampaignPostLinkInput[] = [];
    try { saved = readPendingCampaignPostLinks(window.sessionStorage, scope); } catch { /* The picker stays usable. */ }
    setPending(saved);
    try {
      if (!canLink && saved.length === 0) return;
      const [feed, receipts] = await runWithOwnerAccess(client, expectedUserID, (ownerClient) => Promise.all([
        canLink ? listMyCreatorCampaignPosts(ownerClient, expectedDealID, platform)
          .then((rows) => ({ rows })).catch((cause: unknown) => ({ cause })) : null,
        Promise.allSettled(saved.map(async (attempt) => ({
          attempt, receipt: await readCreatorCampaignPostLinkReceipt(ownerClient, attempt),
        }))),
      ]));
      if (generation.current !== current) return;
      if (feed && "rows" in feed) setCandidates(feed.rows);
      else if (feed && "cause" in feed) {
        setError(messageForError(feed.cause, "Campaign posts couldn’t load. Refresh and try again."));
      }
      for (const result of receipts) {
        if (result.status === "fulfilled" && result.value.receipt && result.value.receipt !== "unsupported") {
          acceptReceipt(result.value.attempt, result.value.receipt);
        }
      }
    } catch (cause) {
      if (generation.current === current) {
        setError(messageForError(cause, "Campaign posts couldn’t load. Refresh and try again."));
      }
    } finally {
      if (generation.current === current) setBusy(false);
    }
  }, [acceptReceipt, canLink, client, expectedDealID, expectedUserID, platform, scope]);

  useEffect(() => {
    const { data: { subscription } } = client.auth.onAuthStateChange((_event, session) => {
      if (session?.user.id.toLowerCase() !== expectedUserID) {
        generation.current += 1;
        linkOperation.current = null;
        setCandidates([]);
        setPending([]);
        setConfirmed([]);
        setVerifiedOwner(null);
        setBusy(false);
        setBusyPost(null);
        setError(null);
        setLinkError(null);
        setNotice(null);
        router.replace(`/auth?mode=signin&next=${encodeURIComponent(window.location.pathname)}`);
        return;
      }
      setVerifiedOwner(expectedUserID);
    });
    return () => {
      generation.current += 1;
      subscription.unsubscribe();
    };
  }, [client, expectedUserID, router]);

  useEffect(() => {
    if (ownerReady) void reload();
  }, [ownerReady, reload]);

  const refresh = async (connectionID: string) => {
    if (busy || busyPost || !ownerReady || !canLink) return;
    const current = ++generation.current;
    setBusy(true);
    setError(null);
    setNotice(null);
    try {
      const { count, next } = await runWithOwnerAccess(client, expectedUserID, async (ownerClient) => {
        const count = await refreshMyCampaignPostFeed(ownerClient, platform, connectionID, expectedDealID);
        const next = await listMyCreatorCampaignPosts(ownerClient, expectedDealID, platform);
        return { count, next };
      });
      if (generation.current !== current) return;
      setCandidates(next);
      setNotice(`Updated ${count} recent ${platformLabel} posts.`);
    } catch (cause) {
      if (generation.current === current) {
        setError(messageForError(cause, `${platformLabel} posts couldn’t refresh. Check access and try again.`));
      }
    } finally {
      if (generation.current === current) setBusy(false);
    }
  };

  async function settleLink(attempt: CampaignPostLinkInput, mode: "send" | "check" | "retry") {
    if (!ownerReady || busy || linkOperation.current || (!canLink && mode !== "check")) return;
    const token = Symbol("campaign-post-link");
    linkOperation.current = token;
    const current = ++generation.current;
    setBusyPost(postKey(attempt.connectionID, attempt.contentID));
    setLinkError(null);
    setError(null);
    try {
      const read = () => runWithOwnerAccess(client, expectedUserID, (ownerClient) =>
        readCreatorCampaignPostLinkReceipt(ownerClient, attempt));
      const send = () => runWithOwnerAccess(client, expectedUserID, (ownerClient) => {
        if (generation.current !== current) throw new Error("campaign_post_link_superseded");
        return linkMyCreatorCampaignPost(ownerClient, attempt);
      });
      const receipt = mode === "send"
        ? await send().catch(async (cause: unknown) => {
            const saved = await read().catch(() => null);
            if (saved && saved !== "unsupported") return saved;
            throw cause;
          })
        : await recoverCampaignPostLink(attempt, mode, {
            read,
            candidates: () => runWithOwnerAccess(client, expectedUserID, (ownerClient) =>
              listMyCreatorCampaignPosts(ownerClient, expectedDealID, platform)),
            send,
          });
      if (generation.current !== current) return;
      if (typeof receipt === "string") {
        setLinkError(receipt === "ineligible"
          ? "This post is no longer eligible to link. Refresh posts or review the connected account."
          : receipt === "unsupported"
            ? "This environment cannot check saved links yet."
            : "No saved link was found for this request.");
        return;
      }
      acceptReceipt(attempt, receipt);
      if (!canLink) return;
      try {
        const next = await runWithOwnerAccess(client, expectedUserID, (ownerClient) =>
          listMyCreatorCampaignPosts(ownerClient, expectedDealID, platform));
        if (generation.current === current) setCandidates(next);
      } catch (cause) {
        if (generation.current === current) {
          setError(messageForError(cause, "Campaign posts couldn’t load. Refresh and try again."));
        }
      }
    } catch (cause) {
      if (generation.current === current) {
        setLinkError(messageForError(cause, "The link needs confirmation. Check the original request."));
      }
    } finally {
      if (linkOperation.current === token) linkOperation.current = null;
      if (generation.current === current) setBusyPost(null);
    }
  }

  function linkPost(candidate: CreatorCampaignPostCandidate) {
    const contentID = candidate.provider_content_id;
    if (!contentID || candidate.linked_at || !candidate.has_video_list_scope || !candidate.is_in_latest_sync || busy || linkOperation.current
        || !ownerReady || !canLink) return;
    try {
      const attempt = pinCampaignPostLink(window.sessionStorage, scope, candidate.connection_id, contentID);
      const existing = pending.some((item) => item.requestID === attempt.requestID);
      if (!existing) setPending((current) => [...current, attempt]);
      void settleLink(attempt, existing ? "check" : "send");
    } catch {
      setLinkError("Allow session storage to link a post and recover interrupted requests.");
    }
  }

  const accounts = useMemo(() => {
    const grouped = new Map<string, CreatorCampaignPostCandidate[]>();
    for (const candidate of candidates) {
      const group = grouped.get(candidate.connection_id) ?? [];
      group.push(candidate);
      grouped.set(candidate.connection_id, group);
    }
    return [...grouped.entries()].map(([connectionID, rows]) => ({
      connectionID,
      name: rows[0].account_display_name,
      hasScope: rows[0].has_video_list_scope,
      state: rows[0].connection_state,
      syncState: rows[0].sync_state,
      lastSuccessAt: rows[0].last_success_at,
      posts: rows.filter((row) => row.provider_content_id !== null),
    }));
  }, [candidates]);

  if (!visible) return null;
  return <section className={`creator-workspace__section ${styles.panel}`} aria-labelledby={headingID}>
    <div className={styles.heading}>
      <div>
        <h2 id={headingID} className={styles.trackingHeading}>
          {canLink ? `Match your ${platformLabel} post` : `${platformLabel} post links`}
        </h2>
        {canLink && <p>Choose a post from the account selected for this campaign.</p>}
      </div>
      {canLink && <button className={styles.secondaryButton} type="button" disabled={busy || Boolean(busyPost) || !ownerReady}
        onClick={() => void reload()}>{busy ? "Refreshing…" : "Refresh posts"}</button>}
    </div>
    {error && <p className={styles.error} role="alert">{error}</p>}
    {linkError && <p className={styles.error} role="alert">{linkError}</p>}
    {notice && <p className={styles.notice} role="status">{notice}</p>}
    {!ownerReady && <p className={styles.state} role="status">Checking your sign-in…</p>}
    {ownerReady && confirmed.map((receipt) => <div className={styles.notice} role="status"
      key={postKey(receipt.connection_id, receipt.provider_content_id)}>
      <p>{receipt.is_late ? "Post linked. It was published after the campaign deadline." : "Post linked to this campaign."}</p>
      {(!canLink || !candidates.some((post) => post.connection_id === receipt.connection_id
          && post.provider_content_id === receipt.provider_content_id)) &&
        <a href={receipt.provider_content_url} target="_blank" rel="noreferrer">Open linked post <span aria-hidden="true">↗</span></a>}
    </div>)}
    {ownerReady && pending.length > 0 && <ul className={styles.postList} aria-label="Post links awaiting confirmation">
      {pending.map((attempt) => {
        const key = postKey(attempt.connectionID, attempt.contentID);
        const title = candidates.find((post) => postKey(post.connection_id, post.provider_content_id) === key)
          ?.provider_content_title;
        return <li className={`${styles.post} ${styles.recoveryPost}`} key={attempt.requestID}>
          <div className={styles.postCopy}>
            {title && <strong>{title}</strong>}
            <p>{busyPost === key ? "Checking link…" : "Link needs confirmation"}</p>
          </div>
          <div className={styles.recoveryActions}>
            <button type="button" className={styles.secondaryButton} disabled={busy || Boolean(busyPost)}
              onClick={() => void settleLink(attempt, "check")}>
              {busyPost === key ? "Checking…" : "Check saved link"}
            </button>
            {canLink && canRetryCampaignPostLink(attempt, candidates) && <button type="button"
              className={styles.secondaryButton} disabled={busy || Boolean(busyPost)}
              onClick={() => void settleLink(attempt, "retry")}>
              Retry linking post
            </button>}
          </div>
        </li>;
      })}
    </ul>}
    {canLink && ownerReady && busy && candidates.length === 0 && <p className={styles.state} role="status">Loading posts…</p>}
    {canLink && ownerReady && !busy && !error && accounts.length === 0 && pending.length === 0 && confirmed.length === 0 && <div className={styles.state}>
      <h3>Connect the account used for this campaign</h3>
      <p>Cosign only offers posts returned by {platformLabel} for the account attached to your application.</p>
      <Link href="/app/creator/profile/accounts">Open Social accounts <span aria-hidden="true">→</span></Link>
    </div>}
    {canLink && ownerReady && accounts.map((account) => <div className={styles.account} key={account.connectionID}>
      <div className={styles.accountHeading}>
        <div>
          <h3>{account.name}</h3>
          <p>{account.state.replaceAll("_", " ")}
            {account.lastSuccessAt ? ` · Updated ${dateTime.format(new Date(account.lastSuccessAt))}` : " · Not yet synced"}</p>
        </div>
        <button className={styles.textButton} type="button" disabled={busy || Boolean(busyPost) || !account.hasScope || !ownerReady}
          onClick={() => void refresh(account.connectionID)}>
          {busy ? "Working…" : account.syncState === "never_synced" ? "Load posts" : "Update feed"}
        </button>
      </div>
      {!account.hasScope && <div className={styles.state}>
        <p>{platformLabel} hasn’t granted Cosign permission to read the posts needed for matching.</p>
        <Link href={platform === "tiktok" ? "/app/creator/office/performance" : "/app/creator/profile/accounts"}>
          Review {platformLabel} access <span aria-hidden="true">→</span>
        </Link>
      </div>}
      {account.hasScope && account.posts.length === 0 && !busy && <p className={styles.state}>
        {account.syncState === "unavailable"
          ? `${platformLabel} posts aren’t available right now. Refresh again later.`
          : `No eligible posts are in the latest ${platformLabel} feed. Refresh after publishing a campaign post.`}
      </p>}
      {account.posts.length > 0 && <ul className={styles.postList}>
        {account.posts.map((post) => {
          const key = postKey(post.connection_id, post.provider_content_id);
          const linked = post.linked_at !== null || confirmed.some((receipt) =>
            postKey(receipt.connection_id, receipt.provider_content_id) === key);
          const awaitingConfirmation = pending.some((attempt) => postKey(attempt.connectionID, attempt.contentID) === key);
          const publishDate = post.published_at ? dateTime.format(new Date(post.published_at)) : null;
          return <li className={styles.post} key={key}>
            <div className={styles.postCopy}>
              <a href={post.provider_content_url ?? undefined} target="_blank" rel="noreferrer">
                {post.provider_content_title || (publishDate ? `Published ${publishDate}` : "Open post")}
                <span className={styles.srOnly}> on {platformLabel}</span>
              </a>
              {post.provider_content_title && publishDate && <small>Published {publishDate}</small>}
              <p>{linked ? post.is_late ? "Linked · published after the deadline" : "Linked to this campaign"
                : post.is_late ? "Published after the campaign deadline" : "Available to link"}</p>
              {!post.is_in_latest_sync && linked && <small>This post is saved on the campaign and no longer appears in the latest feed.</small>}
            </div>
            <div className={styles.postAction}>
              {linked ? <span className={styles.linked}>Linked</span>
                : !awaitingConfirmation && post.has_video_list_scope && post.is_in_latest_sync && <button type="button" className={styles.primaryButton}
                  disabled={Boolean(busyPost) || busy || !ownerReady}
                  onClick={() => void linkPost(post)}>
                  {busyPost === key ? "Linking…" : "Link post"}
                </button>}
            </div>
          </li>;
        })}
      </ul>}
      {account.hasScope && account.syncState === "partial" && <p className={styles.caveat}>
        {platformLabel} returned a partial feed. Older posts may not appear here.
      </p>}
    </div>)}
  </section>;
}

export function BrandCampaignPostLinks({ dealID, userID, noticeId }: { dealID: string; userID: string; noticeId?: string }) {
  const client = useMemo(() => createBrowserSupabaseClient(), []);
  const [links, setLinks] = useState<BrandCampaignPostLink[]>([]);
  const [notifiedLink, setNotifiedLink] = useState<string | null>(null);
  const [ready, setReady] = useState(false);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState(false);
  const generation = useRef(0);
  const expectedDealID = dealID.toLowerCase();
  const expectedUserID = userID.toLowerCase();
  const headingId = `brand-post-links-${expectedDealID}`;
  const present = Boolean(notifiedLink && links.some((link) => `${link.platform}:${link.provider_content_id}` === notifiedLink));
  const visible = ready && Boolean(error || links.length > 0 || noticeId);

  const reload = useCallback(async () => {
    const current = ++generation.current;
    setBusy(true);
    setError(false);
    try {
      const [next, target] = await runWithOwnerAccess(client, expectedUserID, (ownerClient) => Promise.all([
        listBrandCampaignPostLinks(ownerClient, expectedDealID),
        noticeId ? readBrandCampaignPostNoticeTarget(ownerClient, expectedDealID, noticeId) : Promise.resolve(null),
      ]));
      if (generation.current === current) {
        setLinks(next);
        setNotifiedLink(target);
        setReady(true);
      }
    } catch (cause) {
      if (generation.current === current) {
        if (isDealReadAccessDenied(cause)) { setLinks([]); setNotifiedLink(null); }
        setError(true);
        setReady(true);
      }
    } finally {
      if (generation.current === current) setBusy(false);
    }
  }, [client, expectedDealID, expectedUserID, noticeId]);

  useEffect(() => {
    void reload();
    const { data: { subscription } } = client.auth.onAuthStateChange((_event, session) => {
      if (session?.user.id.toLowerCase() === expectedUserID) return;
      generation.current += 1;
      setLinks([]);
      setNotifiedLink(null);
      setReady(false);
    });
    return () => { generation.current += 1; subscription.unsubscribe(); };
  }, [client, expectedUserID, reload]);

  useEffect(() => {
    if (!ready || error) return;
    let active = true;
    let timer: number | null = null;
    let inFlight = false;
    let queued = false;
    const refresh = async () => {
      if (!active || document.visibilityState !== "visible" || navigator.onLine === false) return;
      if (inFlight) { queued = true; return; }
      inFlight = true;
      try { await reload(); } finally {
        inFlight = false;
        if (queued) { queued = false; schedule(); }
      }
    };
    const schedule = () => {
      if (!active || timer !== null || document.visibilityState !== "visible" || navigator.onLine === false) return;
      timer = window.setTimeout(() => { timer = null; void refresh(); }, 160);
    };
    const unsubscribe = subscribeToMyNotificationChanges(
      client, expectedUserID, schedule, schedule, schedule,
    );
    const stopPolling = startVisibleOnlineRefreshPoll(schedule);
    const onVisibility = () => { if (document.visibilityState === "visible") schedule(); };
    window.addEventListener("focus", schedule);
    window.addEventListener("pageshow", schedule);
    window.addEventListener("online", schedule);
    document.addEventListener("visibilitychange", onVisibility);
    return () => {
      active = false;
      if (timer !== null) window.clearTimeout(timer);
      stopPolling();
      unsubscribe();
      window.removeEventListener("focus", schedule);
      window.removeEventListener("pageshow", schedule);
      window.removeEventListener("online", schedule);
      document.removeEventListener("visibilitychange", onVisibility);
    };
  }, [client, error, expectedUserID, ready, reload]);

  useEffect(() => {
    if (!visible || window.location.hash !== `#${headingId}`) return;
    const frame = window.requestAnimationFrame(() => {
      const target = document.getElementById(present ? "notified-brand-campaign-post" : headingId);
      target?.scrollIntoView({ block: "center" });
      target?.focus({ preventScroll: true });
    });
    return () => window.cancelAnimationFrame(frame);
  }, [headingId, present, visible]);

  if (!ready && !error) return null;
  if (!visible) return null;
  return <section className={`creator-workspace__section ${styles.panel}`} aria-labelledby={headingId}>
    <div className={styles.heading}>
      <div>
        <p className={styles.eyebrow}>Campaign delivery</p>
        <h2 id={headingId} tabIndex={-1}>Creator campaign posts</h2>
        <p>Posts the Creator linked from the account selected for this campaign.</p>
      </div>
      <button className={styles.secondaryButton} type="button" disabled={busy} onClick={() => void reload()}>
        {busy ? "Refreshing…" : "Refresh"}
      </button>
    </div>
    {!ready && <p className={styles.state} role="status">Loading verified post links…</p>}
    {error && <div className={styles.state} role="alert">
      <p>Campaign post links couldn’t load. Check access and try again.</p>
      <button className={styles.textButton} type="button" disabled={busy} onClick={() => void reload()}>Try again</button>
    </div>}
    {noticeId && !error && !present && <p className={styles.state} role="status">
      This linked post is unavailable.
    </p>}
    {ready && links.length > 0 && <ul className={styles.brandList}>
      {links.map((post) => {
        const key = `${post.platform}:${post.provider_content_id}`;
        const current = key === notifiedLink;
        return <li key={key} id={current ? "notified-brand-campaign-post" : undefined}
          tabIndex={current ? -1 : undefined} aria-current={current || undefined}>
          <div>
            <strong>{campaignPostPlatformNames[post.platform]}</strong>
            <p>{post.published_at ? `Published ${dateTime.format(new Date(post.published_at))}` : "Provider-verified post"}
              {post.is_late ? " · After deadline" : ""}</p>
          </div>
          {post.provider_content_url && <a href={post.provider_content_url} target="_blank" rel="noreferrer">
            Open post <span aria-hidden="true">↗</span>
          </a>}
        </li>;
      })}
    </ul>}
    {ready && links.length > 0 && <p className={styles.caveat}>
      A linked post is reference material. Review and approve the submitted deliverables separately.
    </p>}
  </section>;
}
