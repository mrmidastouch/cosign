"use client";

import { useCallback, useEffect, useMemo, useRef, useState, type FormEvent } from "react";
import Link from "next/link";
import { NotificationEntryLink } from "@/components/notification-entry-link";
import { DeskNavigation } from "@/components/desks/desk-navigation";
import { WorkspacePageHeading } from "@/components/desks/workspace-page-heading";
import styles from "./brand-private-inbox.module.css";
import { createBrowserSupabaseClient } from "@/lib/supabase/browser";
import { createOwnerAccessClient, OwnerSessionMismatchError } from "@/lib/supabase/owner-access";
import { isBrandInboxAccessError, oldestInboxPosition, oldestRoomPosition } from "@/lib/brand-inbox-refresh";
import { refreshLoadedPages } from "@/lib/refresh-loaded-pages";
import type { BrandCampaignCursor } from "@/lib/supabase/brand-campaign-summaries";
import { listBrandCampaignRoomLinks, type BrandCampaignRoomLink } from "@/lib/supabase/campaign-room";
import {
  listBrandPrivateInbox,
  type BrandInboxCursor, type BrandPrivateInboxRow,
} from "@/lib/supabase/brand-private-inbox";
import type { CampaignType } from "@/lib/supabase/campaigns";
import type { CreatorDealStage } from "@/lib/supabase/creator-deals";
import { presentDealPaymentStage } from "@/lib/payments/deal-stage";
import { subscribeToMyNotificationChanges } from "@/lib/supabase/in-app-notifications";
import { startVisibleOnlineRefreshPoll } from "@/lib/visible-online-refresh-poll";

const kinds: { key: CampaignType; label: string }[] = [
  { key: "tiktok_shop", label: "TikTok Shop" },
  { key: "ugc", label: "UGC" },
  { key: "meta_ads", label: "Meta Ads" },
];

const stageLabels: Record<CreatorDealStage, string> = {
  accepted_or_outreach: "Accepted",
  contract_pending: "Contract being prepared",
  signed_pre_start: "Signed · Before start",
  in_progress: "In progress",
  creator_marked_complete: "Awaiting Brand review",
  brand_dispute: "Completion under review",
  approved: "Approved",
  payment_due: presentDealPaymentStage("payment_due").label,
  payment_in_progress: presentDealPaymentStage("payment_in_progress").label,
  completed: "Completed",
  read_only_archive: "Archived",
};

const activityDate = new Intl.DateTimeFormat("en-US", {
  month: "short",
  day: "numeric",
});

const nextActions: Partial<Record<CreatorDealStage, string>> = {
  accepted_or_outreach: "Continue the conversation",
  creator_marked_complete: "Review submitted work",
  payment_due: "Review payment status",
};

function activityLabel(value: string): string {
  const date = new Date(value);
  const today = new Date();
  const startOfToday = new Date(today.getFullYear(), today.getMonth(), today.getDate());
  const startOfDate = new Date(date.getFullYear(), date.getMonth(), date.getDate());
  const daysAgo = Math.round((startOfToday.getTime() - startOfDate.getTime()) / 86_400_000);
  if (daysAgo === 0) return "Today";
  if (daysAgo === 1) return "Yesterday";
  return activityDate.format(date);
}

export function BrandPrivateInbox({ appearance = "system", userId, workspaceId, brandName, campaignReady = false,
  roomReady = false, notificationsReady = false, creatorsReady = false,
  contractsReady = false, deskReady = false }: {
  userId: string; workspaceId: string; brandName: string; campaignReady?: boolean;
  appearance?: "light" | "dark" | "system";
  roomReady?: boolean; notificationsReady?: boolean; creatorsReady?: boolean;
  contractsReady?: boolean;
  deskReady?: boolean;
}) {
  const client = useMemo(() => createBrowserSupabaseClient(), []);
  const [rows, setRows] = useState<BrandPrivateInboxRow[]>([]);
  const [cursor, setCursor] = useState<BrandInboxCursor | null>(null);
  const [state, setState] = useState<"loading" | "ready" | "error" | "more" | "more_error" | "refreshing" | "refresh_error">("loading");
  const [retry, setRetry] = useState(0);
  const generation = useRef(0);
  const inboxRead = useRef({ pages: 1, pending: false });
  const [verifiedOwnerId, setVerifiedOwnerId] = useState<string | null>(null);
  const [ownerSessionState, setOwnerSessionState] = useState<
    "checking" | "ready" | "unavailable" | "workspace_unavailable"
  >("checking");
  const [rooms, setRooms] = useState<BrandCampaignRoomLink[]>([]);
  const [roomCursor, setRoomCursor] = useState<BrandCampaignCursor | null>(null);
  const [roomState, setRoomState] = useState<"loading" | "ready" | "error" | "more" | "more_error" | "refreshing" | "refresh_error">(
    roomReady ? "loading" : "ready"
  );
  const [roomRetry, setRoomRetry] = useState(0);
  const roomGeneration = useRef(0);
  const roomRead = useRef({ pages: 1, pending: false });
  const [dataWorkspaceId, setDataWorkspaceId] = useState(workspaceId);
  const workspaceScope = useRef(workspaceId);
  const readableWorkspace = useRef<string | null>(null);
  const normalizedUserId = userId.toLowerCase();
  const currentOwner = ownerSessionState === "ready" && verifiedOwnerId === normalizedUserId;
  const accessUnavailable = ownerSessionState === "unavailable" || ownerSessionState === "workspace_unavailable";
  const currentWorkspace = currentOwner && dataWorkspaceId === workspaceId;
  const visibleRows = currentWorkspace ? rows : [];
  const visibleRooms = currentWorkspace ? rooms : [];
  const visibleCursor = currentWorkspace ? cursor : null;
  const visibleRoomCursor = currentWorkspace ? roomCursor : null;
  const [query, setQuery] = useState("");
  const [search, setSearch] = useState("");
  const searchInputRef = useRef<HTMLInputElement>(null);
  const refreshVisibleData = useRef<() => void>(() => {});

  const clearInboxData = useCallback(() => {
    generation.current++;
    roomGeneration.current++;
    inboxRead.current = { pages: 1, pending: false };
    roomRead.current = { pages: 1, pending: false };
    readableWorkspace.current = null;
    setDataWorkspaceId("");
    setRows([]);
    setCursor(null);
    setState("loading");
    setRooms([]);
    setRoomCursor(null);
    setRoomState(roomReady ? "loading" : "ready");
    setQuery("");
    setSearch("");
  }, [roomReady]);

  const clearDeniedAccess = useCallback((error: unknown): boolean => {
    const sessionChanged = error instanceof OwnerSessionMismatchError;
    if (!sessionChanged && !isBrandInboxAccessError(error)) return false;
    clearInboxData();
    setVerifiedOwnerId(null);
    setOwnerSessionState(sessionChanged ? "unavailable" : "workspace_unavailable");
    return true;
  }, [clearInboxData]);

  const withOwner = useCallback(async <T,>(
    read: (ownerClient: ReturnType<typeof createOwnerAccessClient>) => Promise<T>,
  ): Promise<T> => {
    // The auth listener verified this user. Pin each read to that user's JWT
    // so a session switch cannot change the identity halfway through paging.
    const { data: { session }, error } = await client.auth.getSession();
    if (error) throw error;
    if (readableWorkspace.current !== workspaceId
      || session?.user.id.toLowerCase() !== normalizedUserId || !session.access_token) {
      throw new OwnerSessionMismatchError();
    }
    return read(createOwnerAccessClient(session.access_token));
  }, [client, normalizedUserId, workspaceId]);

  useEffect(() => {
    let active = true;
    let observedOwnerId: string | null | undefined;
    let validatedOwnerId: string | null = null;
    let ownerValidationGeneration = 0;

    const clearOwnerData = () => {
      ownerValidationGeneration++;
      clearInboxData();
      setVerifiedOwnerId(null);
    };

    const verifyOwner = (sessionOwnerId: string) => {
      const request = ++ownerValidationGeneration;
      setOwnerSessionState("checking");
      queueMicrotask(() => {
        void client.auth.getUser().then(({ data, error }) => {
          if (!active || request !== ownerValidationGeneration) return;
          const actualOwnerId = data.user?.id.toLowerCase() ?? null;
          if (error || actualOwnerId !== normalizedUserId || actualOwnerId !== sessionOwnerId) {
            validatedOwnerId = null;
            clearOwnerData();
            setOwnerSessionState("unavailable");
            return;
          }
          validatedOwnerId = actualOwnerId;
          readableWorkspace.current = workspaceId;
          setVerifiedOwnerId(actualOwnerId);
          setDataWorkspaceId(workspaceId);
          setOwnerSessionState("ready");
        }, () => {
          if (!active || request !== ownerValidationGeneration) return;
          validatedOwnerId = null;
          clearOwnerData();
          setOwnerSessionState("unavailable");
        });
      });
    };

    const handleSessionChange = (sessionOwnerId: string | null) => {
      const nextOwnerId = sessionOwnerId?.toLowerCase() ?? null;
      if (observedOwnerId !== nextOwnerId) {
        observedOwnerId = nextOwnerId;
        validatedOwnerId = null;
        clearOwnerData();
      }
      if (nextOwnerId !== normalizedUserId) {
        ownerValidationGeneration++;
        setOwnerSessionState("unavailable");
        return;
      }
      if (validatedOwnerId === normalizedUserId) return;
      verifyOwner(nextOwnerId);
    };

    const { data: { subscription } } = client.auth.onAuthStateChange((_event, session) => {
      handleSessionChange(session?.user.id ?? null);
    });
    return () => {
      active = false;
      readableWorkspace.current = null;
      ownerValidationGeneration++;
      generation.current++;
      roomGeneration.current++;
      subscription.unsubscribe();
    };
  }, [clearInboxData, client, normalizedUserId, workspaceId]);

  useEffect(() => {
    if (workspaceScope.current === workspaceId) return;
    clearInboxData();
    workspaceScope.current = workspaceId;
    setDataWorkspaceId(workspaceId);
  }, [clearInboxData, workspaceId]);

  useEffect(() => {
    if (!currentOwner) return;
    let active = true;
    const current = ++generation.current;
    inboxRead.current.pending = true;
    void withOwner((ownerClient) => listBrandPrivateInbox(ownerClient, workspaceId)).then((page) => {
      if (!active || current !== generation.current) return;
      inboxRead.current.pages = 1;
      setRows(page.conversations);
      setCursor(page.nextCursor);
      setState("ready");
    }, (error: unknown) => {
      if (active && current === generation.current && !clearDeniedAccess(error)) setState("error");
    }).finally(() => {
      if (current === generation.current) inboxRead.current.pending = false;
    });
    return () => { active = false; };
  }, [clearDeniedAccess, currentOwner, retry, withOwner, workspaceId]);

  useEffect(() => {
    if (!roomReady || !currentOwner) return;
    let active = true;
    const current = ++roomGeneration.current;
    roomRead.current.pending = true;
    void withOwner((ownerClient) => listBrandCampaignRoomLinks(ownerClient, workspaceId)).then((page) => {
      if (!active || current !== roomGeneration.current) return;
      roomRead.current.pages = 1;
      setRooms(page.rooms);
      setRoomCursor(page.nextCursor);
      setRoomState("ready");
    }, (error: unknown) => {
      if (active && current === roomGeneration.current && !clearDeniedAccess(error)) setRoomState("error");
    }).finally(() => {
      if (current === roomGeneration.current) roomRead.current.pending = false;
    });
    return () => { active = false; };
  }, [clearDeniedAccess, currentOwner, roomReady, roomRetry, withOwner, workspaceId]);

  async function loadMore() {
    if (!visibleCursor || !currentWorkspace || readableWorkspace.current !== workspaceId || inboxRead.current.pending) return;
    const current = ++generation.current;
    inboxRead.current.pending = true;
    setState("more");
    try {
      const page = await withOwner((ownerClient) => listBrandPrivateInbox(ownerClient, workspaceId, { before: visibleCursor }));
      if (current !== generation.current) return;
      inboxRead.current.pages++;
      setRows((previous) => {
        const seen = new Set(previous.map((row) => row.deal_id));
        return [...previous, ...page.conversations.filter((row) => !seen.has(row.deal_id))];
      });
      setCursor(page.nextCursor);
      setState("ready");
    } catch (error) {
      if (current === generation.current && !clearDeniedAccess(error)) setState("more_error");
    } finally {
      if (current === generation.current) inboxRead.current.pending = false;
    }
  }

  async function loadMoreRooms() {
    if (!visibleRoomCursor || !currentWorkspace || readableWorkspace.current !== workspaceId || roomRead.current.pending) return;
    const current = ++roomGeneration.current;
    roomRead.current.pending = true;
    setRoomState("more");
    try {
      const page = await withOwner((ownerClient) => listBrandCampaignRoomLinks(ownerClient, workspaceId, visibleRoomCursor));
      if (current !== roomGeneration.current) return;
      roomRead.current.pages++;
      setRooms((previous) => {
        const seen = new Set(previous.map((room) => room.campaign_id));
        return [...previous, ...page.rooms.filter((room) => !seen.has(room.campaign_id))];
      });
      setRoomCursor(page.nextCursor);
      setRoomState("ready");
    } catch (error) {
      if (current === roomGeneration.current && !clearDeniedAccess(error)) setRoomState("more_error");
    } finally {
      if (current === roomGeneration.current) roomRead.current.pending = false;
    }
  }

  async function refreshInbox() {
    if (!currentWorkspace || readableWorkspace.current !== workspaceId || state === "loading" || inboxRead.current.pending) return;
    const current = ++generation.current;
    inboxRead.current.pending = true;
    setState("refreshing");
    try {
      const page = await withOwner((ownerClient) => refreshLoadedPages<BrandPrivateInboxRow, BrandInboxCursor>(
        inboxRead.current.pages,
        async (before) => {
          const result = await listBrandPrivateInbox(ownerClient, workspaceId, { before });
          return { items: result.conversations, nextCursor: result.nextCursor };
        },
        (row) => row.deal_id.toLowerCase(), () => current === generation.current,
        oldestInboxPosition(rows),
      ));
      if (!page || current !== generation.current) return;
      setRows(page.items);
      setCursor(page.nextCursor);
      setState("ready");
    } catch (error) {
      if (current === generation.current && !clearDeniedAccess(error)) setState(rows.length > 0 ? "refresh_error" : "error");
    } finally {
      if (current === generation.current) inboxRead.current.pending = false;
    }
  }

  async function refreshRooms() {
    if (!roomReady || !currentWorkspace || readableWorkspace.current !== workspaceId || roomState === "loading" || roomRead.current.pending) return;
    const current = ++roomGeneration.current;
    roomRead.current.pending = true;
    setRoomState("refreshing");
    try {
      const page = await withOwner((ownerClient) => refreshLoadedPages<BrandCampaignRoomLink, BrandCampaignCursor>(
        roomRead.current.pages,
        async (before) => {
          const result = await listBrandCampaignRoomLinks(ownerClient, workspaceId, before);
          return { items: result.rooms, nextCursor: result.nextCursor };
        },
        (room) => room.campaign_id.toLowerCase(), () => current === roomGeneration.current,
        oldestRoomPosition(rooms),
      ));
      if (!page || current !== roomGeneration.current) return;
      setRooms(page.items);
      setRoomCursor(page.nextCursor);
      setRoomState("ready");
    } catch (error) {
      if (current === roomGeneration.current && !clearDeniedAccess(error)) setRoomState(rooms.length > 0 ? "refresh_error" : "error");
    } finally {
      if (current === roomGeneration.current) roomRead.current.pending = false;
    }
  }

  refreshVisibleData.current = () => {
    if (!currentWorkspace || document.visibilityState !== "visible") return;
    void refreshInbox();
    if (roomReady) void refreshRooms();
  };

  useEffect(() => {
    let active = true;
    let timer: number | null = null;
    const run = () => {
      timer = null;
      if (active && document.visibilityState === "visible") refreshVisibleData.current();
    };
    const schedule = () => {
      if (!active || document.visibilityState !== "visible" || timer !== null) return;
      timer = window.setTimeout(run, 180);
    };
    const onVisibilityChange = () => {
      if (document.visibilityState === "visible") schedule();
    };
    if (!currentOwner) {
      return () => {
        active = false;
      };
    }
    const unsubscribe = subscribeToMyNotificationChanges(client, userId, schedule, schedule);
    const stopFallbackPoll = startVisibleOnlineRefreshPoll(schedule);
    window.addEventListener("focus", schedule);
    window.addEventListener("pageshow", schedule);
    window.addEventListener("online", schedule);
    document.addEventListener("visibilitychange", onVisibilityChange);
    return () => {
      active = false;
      if (timer !== null) window.clearTimeout(timer);
      unsubscribe();
      stopFallbackPoll();
      window.removeEventListener("focus", schedule);
      window.removeEventListener("pageshow", schedule);
      window.removeEventListener("online", schedule);
      document.removeEventListener("visibilitychange", onVisibilityChange);
    };
  }, [client, currentOwner, userId]);

  function applySearch(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    setSearch(query.trim());
  }

  function clearSearch() {
    setQuery("");
    setSearch("");
    searchInputRef.current?.focus();
  }

  const normalizedSearch = search.toLocaleLowerCase();
  const searchRows = visibleRows.filter((row) => !normalizedSearch || [
    row.campaign_title ?? "", row.creator_display_name, row.creator_handle ?? "",
    row.last_message_preview ?? "", row.deal_stage, row.deal_origin,
  ].some((value) => value.toLocaleLowerCase().includes(normalizedSearch)));
  const searchRooms = visibleRooms.filter((room) => !normalizedSearch ||
    (room.title ?? "").toLocaleLowerCase().includes(normalizedSearch) ||
    (kinds.find(({ key }) => key === room.campaign_type)?.label ?? "")
      .toLocaleLowerCase().includes(normalizedSearch));
  const hasLoadedContent = visibleRows.length > 0 || visibleRooms.length > 0;
  const hasSearch = Boolean(normalizedSearch);
  const searchMatches = searchRows.length + searchRooms.length;
  const campaignGroups = kinds.flatMap(({ key, label }) => {
    const entries = searchRows.filter((row) => row.campaign_type === key);
    const kindRooms = roomReady ? searchRooms.filter((room) => room.campaign_type === key) : [];
    const campaignIds = [...new Set([
      ...kindRooms.map((room) => room.campaign_id),
      ...entries.map((row) => row.campaign_id),
    ])];
    return campaignIds.map((campaignId) => {
      const campaignRooms = kindRooms.filter((room) => room.campaign_id === campaignId);
      const campaignEntries = entries.filter((row) => row.campaign_id === campaignId);
      const campaignTitle = campaignRooms.find((room) => room.title?.trim())?.title?.trim()
        || campaignEntries.find((row) => row.campaign_title?.trim())?.campaign_title?.trim()
        || "Untitled campaign";
      return {
        key, label, campaignId, campaignTitle,
        hasRoom: campaignRooms.length > 0,
        entries: campaignEntries,
      };
    });
  });

  return <div className={`role-desk role-desk--brand role-desk--${appearance} brand-campaigns brand-inbox ${styles.theme}`}>
    <header className="brand-campaigns__header">
      <img src="/cosign-wordmark-aligned.png" alt="Cosign" />
      <span>{brandName}</span>
    </header>
    <main className="brand-campaigns__main brand-inbox__main"
      aria-busy={!accessUnavailable && (!currentWorkspace || state === "loading" || state === "more" || state === "refreshing" || roomState === "loading" || roomState === "more" || roomState === "refreshing")}>
      <WorkspacePageHeading className="brand-inbox__heading" title="Inbox"
        description="Campaign rooms and creator chats."
        actions={notificationsReady && <NotificationEntryLink role="brand"
          userId={userId} href={`/brand/notifications?workspace=${encodeURIComponent(workspaceId)}`}/>}/>
      {hasLoadedContent && <div className="brand-inbox__controls">
        <form className="brand-inbox__search" role="search" onSubmit={applySearch}>
          <label htmlFor="brand-inbox-search">Search loaded inbox</label>
          <div className="brand-inbox__search-row">
            <div className="brand-inbox__search-field">
              <svg viewBox="0 0 24 24" fill="none" stroke="currentColor"
                strokeWidth="1.8" strokeLinecap="round" aria-hidden="true">
                <circle cx="10.8" cy="10.8" r="6.8" />
                <path d="m16 16 4.5 4.5" />
              </svg>
              <input ref={searchInputRef} id="brand-inbox-search" type="search" value={query}
                aria-describedby={query.trim() !== search
                  ? "brand-inbox-search-scope brand-inbox-search-pending"
                  : "brand-inbox-search-scope"}
                onChange={(event) => setQuery(event.target.value)}
                placeholder="Creator, campaign, or message" />
            </div>
            <button type="submit">Search</button>
            {(query || search) && <button type="button" className="brand-inbox__search-clear"
              onClick={clearSearch}>Clear</button>}
          </div>
          {query.trim() !== search && <span id="brand-inbox-search-pending" className="brand-inbox__search-hint">
            Search to apply changes.
          </span>}
          <span id="brand-inbox-search-scope" className="brand-inbox__search-hint brand-inbox__search-scope">
            Only loaded conversations and campaign rooms are included.
          </span>
          <span className="brand-inbox__search-count" role="status" aria-live="polite">
            {searchMatches} {searchMatches === 1 ? "match" : "matches"} · {visibleRows.length} {visibleRows.length === 1 ? "conversation" : "conversations"} · {visibleRooms.length} {visibleRooms.length === 1 ? "campaign room" : "campaign rooms"} loaded
            {(visibleCursor || visibleRoomCursor) && " · More available"}
          </span>
        </form>
        <button type="button" className="brand-inbox__refresh"
          aria-busy={state === "refreshing" || roomState === "refreshing"}
          disabled={!currentWorkspace || state === "loading" || state === "more" || state === "refreshing"
            || (roomReady && (roomState === "loading" || roomState === "more" || roomState === "refreshing"))}
          onClick={() => { void refreshInbox(); if (roomReady) void refreshRooms(); }}>
          {state === "refreshing" || roomState === "refreshing" ? "Refreshing…" : "Refresh"}
        </button>
      </div>}
      {ownerSessionState === "unavailable" && <p className="brand-campaigns__message brand-inbox__status"
        role="status">Sign in again to view these conversations.</p>}
      {ownerSessionState === "workspace_unavailable" && <div className="brand-campaigns__message brand-inbox__status" role="alert">
        <p>You no longer have access to this inbox.</p>
        <Link href="/app">Open your workspace</Link>
      </div>}
      {(ownerSessionState === "checking" || (ownerSessionState === "ready" && (state === "loading" || !currentWorkspace))) &&
        <p className="brand-campaigns__message brand-inbox__status brand-inbox__loading"
        role="status"><span aria-hidden="true" />Loading conversations…</p>}
      {state === "error" && currentWorkspace && <div className="brand-campaigns__message brand-inbox__status" role="alert">
        <p>Your conversations could not load.</p>
        <button type="button" onClick={() => {
          setState("loading");
          setRetry((value) => value + 1);
        }}>Try again</button>
      </div>}
      {roomReady && !accessUnavailable && (roomState === "loading" || !currentWorkspace) &&
        <p className="brand-campaigns__message brand-inbox__status brand-inbox__loading"
          role="status"><span aria-hidden="true" />Loading campaign rooms…</p>}
      {roomReady && roomState === "error" && currentWorkspace && <div className="brand-campaigns__message brand-inbox__status" role="alert">
        <p>Campaign rooms could not load.</p>
        <button type="button" onClick={() => {
          setRoomState("loading");
          setRoomRetry((value) => value + 1);
        }}>Try again</button>
      </div>}
      {(state === "refreshing" || roomState === "refreshing") && <p className="brand-inbox__refreshing"
        role="status" aria-live="polite">Refreshing loaded inbox data…</p>}
      {state === "refresh_error" && currentWorkspace && <div className="brand-inbox__refresh-error" role="alert">
        <p>Conversations could not refresh. Showing the last loaded results.</p>
        <button type="button" onClick={() => void refreshInbox()}>Retry conversations</button>
      </div>}
      {roomReady && roomState === "refresh_error" && currentWorkspace && <div className="brand-inbox__refresh-error" role="alert">
        <p>Campaign rooms could not refresh. Showing the last loaded results.</p>
        <button type="button" onClick={() => void refreshRooms()}>Retry campaign rooms</button>
      </div>}
      {state === "ready" && currentWorkspace && visibleRows.length === 0 && !hasSearch
        && (!roomReady || (visibleRooms.length === 0 && roomState === "ready")) &&
        <div className="brand-campaigns__message brand-inbox__empty" role="status">
          <span className="brand-inbox__empty-mark" aria-hidden="true">
            <svg viewBox="0 0 40 40" fill="none">
              <path d="M8 11.5h24v17H17l-7 5v-5H8z" />
              <path d="M14 18h12M14 23h8" />
            </svg>
          </span>
          <div>
            <h2>No conversations yet</h2>
            <p>Accept an application or send campaign outreach to start a chat.</p>
          </div>
        </div>}
      {state !== "loading" && state !== "error" && currentWorkspace && hasSearch && searchMatches === 0 &&
        <div className="brand-inbox__search-empty" role="status">
          <p>No loaded conversations or rooms match this search.</p>
          <button type="button" onClick={clearSearch}>Clear search</button>
        </div>}
      {currentWorkspace && campaignGroups.map(({ key, label, campaignId, campaignTitle, hasRoom, entries }) =>
        <section key={campaignId} className={`brand-inbox__campaign brand-inbox__campaign--${key}`}
          aria-labelledby={`brand-inbox-campaign-${campaignId}`}>
          <header className="brand-inbox__campaign-heading">
            <span className="brand-inbox__campaign-type">{label}</span>
            <h2 id={`brand-inbox-campaign-${campaignId}`} title={campaignTitle}>{campaignTitle}</h2>
          </header>
          <div className="brand-inbox__list">
            {hasRoom && <Link className="brand-inbox__row brand-inbox__room"
              href={`/brand/inbox/room/${campaignId}?workspace=${encodeURIComponent(workspaceId)}`}
              aria-label={`Open shared room for ${campaignTitle}`}>
              <span className={`brand-inbox__avatar brand-inbox__avatar--room brand-inbox__avatar--${key}`}
                aria-hidden="true">
                <svg viewBox="0 0 24 24" fill="none">
                  <path d="M6 7.5 12 12l6-4.5M6 16.5l6-4.5 6 4.5" />
                  <circle cx="6" cy="7.5" r="2" />
                  <circle cx="18" cy="7.5" r="2" />
                  <circle cx="12" cy="12" r="2" />
                  <circle cx="6" cy="16.5" r="2" />
                  <circle cx="18" cy="16.5" r="2" />
                </svg>
              </span>
              <span className="brand-inbox__body">
                <span className="brand-inbox__context">Campaign room</span>
                <strong>Brief, announcements, and group chat</strong>
              </span>
              <span className="brand-inbox__row-arrow" aria-hidden="true">›</span>
            </Link>}
            {entries.map((row) =>
              <Link key={row.deal_id} className="brand-inbox__row"
                href={`/brand/inbox/${row.deal_id}?workspace=${encodeURIComponent(workspaceId)}`}>
                <span className={`brand-inbox__avatar brand-inbox__avatar--${key}`} aria-hidden="true">
                  {row.creator_display_name.trim().slice(0, 1).toUpperCase() || "•"}
                </span>
                <span className="brand-inbox__body">
                  <span className="brand-inbox__context">
                    Private chat · {row.deal_origin === "brand_outreach" ? "Outreach" : "Application"}
                  </span>
                  <span className="brand-inbox__identity-line">
                    <strong>{row.creator_display_name}</strong>
                    <time className="brand-inbox__activity" dateTime={row.last_message_at ?? row.accepted_at}
                      aria-label={`${row.last_message_at ? "Last message" : "Conversation started"} ${activityDate.format(new Date(row.last_message_at ?? row.accepted_at))}`}>
                      {activityLabel(row.last_message_at ?? row.accepted_at)}
                    </time>
                  </span>
                  <span className="brand-inbox__status-line">
                    <span className="brand-inbox__stage" data-stage={row.deal_stage}>
                      {row.deal_stage === "creator_marked_complete"
                        ? "Creator submitted work" : stageLabels[row.deal_stage]}
                    </span>
                    {nextActions[row.deal_stage] && <span className="brand-inbox__next">
                      <span className="visually-hidden">Next action: </span>{nextActions[row.deal_stage]}
                    </span>}
                  </span>
                  <span className="brand-inbox__preview">
                    {row.last_message_preview
                      ? `${row.last_message_sender_role
                        ? `${row.last_message_sender_role === "brand" ? "You" : "Creator"}: ` : ""}${row.last_message_preview}`
                      : "No messages yet"}
                  </span>
                </span>
                <span className="brand-inbox__row-arrow" aria-hidden="true">›</span>
              </Link>
            )}
          </div>
        </section>
      )}
      {state === "more_error" && currentWorkspace && <p id="brand-inbox-more-error" className="brand-inbox__more-error" role="alert">
        More conversations could not load. Current results are unchanged.
      </p>}
      {visibleCursor && currentWorkspace && <button type="button" className="brand-campaigns__more brand-inbox__more"
        aria-label={state === "more_error" ? "Retry loading more conversations" : "Load more conversations"}
        aria-describedby={state === "more_error" ? "brand-inbox-more-error" : undefined}
        aria-busy={state === "more"} disabled={state === "more" || state === "refreshing"} onClick={() => void loadMore()}>
        {state === "more" ? "Loading conversations…" : state === "more_error"
          ? "Retry conversations" : "More conversations"}
      </button>}
      {roomReady && roomState === "more_error" && currentWorkspace && <p id="brand-inbox-rooms-more-error" className="brand-inbox__more-error" role="alert">
        More campaign rooms could not load. Current results are unchanged.
      </p>}
      {roomReady && visibleRoomCursor && currentWorkspace && roomState !== "error" &&
        <button type="button" className="brand-campaigns__more brand-inbox__more"
          aria-label={roomState === "more_error" ? "Retry loading more campaign rooms" : "Load more campaign rooms"}
          aria-describedby={roomState === "more_error" ? "brand-inbox-rooms-more-error" : undefined}
          aria-busy={roomState === "more"} disabled={roomState === "more" || roomState === "refreshing"}
          onClick={() => void loadMoreRooms()}>
          {roomState === "more" ? "Loading campaign rooms…"
            : roomState === "more_error" ? "Retry campaign rooms" : "More campaign rooms"}
        </button>}
    </main>
    <DeskNavigation role="brand" current="Inbox" workspaceId={workspaceId} identityName={brandName}
      ready={{ Desk: deskReady, Campaigns: campaignReady, Creators: creatorsReady,
        Contracts: contractsReady, Inbox: true }}/>
  </div>;
}
