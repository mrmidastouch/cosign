"use client";

import type { CreatorCircleDestination } from "@/lib/creator-circle-destination";

import Link from "next/link";
import { useRouter } from "next/navigation";
import { useEffect, useMemo, useRef, useState, type FormEvent, type ReactNode } from "react";
import { DeskNavigation } from "@/components/desks/desk-navigation";
import { WorkspacePageHeading } from "@/components/desks/workspace-page-heading";
import { createBrowserSupabaseClient } from "@/lib/supabase/browser";
import { captureOwnerAccessToken, createOwnerAccessClient, runWithOwnerAccess } from "@/lib/supabase/owner-access";
import { nextFriendBucket, type FriendBucket } from "@/lib/community-tab-navigation";
import { CreatorCommunityOwnerFence } from "@/lib/creator-community-owner-fence";
import { circleInvitationTargetStatus } from "@/lib/circle-invitation-target";
import { CreatorCirclesPanel } from "@/components/community/creator-circles";
import styles from "./community.module.css";
import {
  CreatorFriendActionSession, listBlockedCreators, listCreatorFriendPage,
  readCreatorFriendNotice, searchCreatorsForFriends, signedCreatorFriendPortraitUrl,
  type BlockedCreator, type CreatorFriendCommand, type CreatorFriendConnection,
  type CreatorFriendAnalyticsSharing, type CreatorFriendProfileDetail,
  type CreatorFriendSearchResult,
} from "@/lib/supabase/creator-friends";

type Bucket = FriendBucket;
type LoadingState = "loading" | "ready" | "error" | "more" | "more_error";
type CommunityServices = {
  list: typeof listCreatorFriendPage;
  blocked: typeof listBlockedCreators;
  search: typeof searchCreatorsForFriends;
  portrait: typeof signedCreatorFriendPortraitUrl;
  actions: CreatorFriendActionSession;
};

const buckets: { key: Bucket; label: string }[] = [
  { key: "incoming", label: "Requests" },
  { key: "sent", label: "Sent" },
  { key: "friends", label: "Friends" },
];

export function CreatorCommunity({ circlesReady, deskReady, boardReady, dealsReady,
  initialCircleInvitationId = null, initialFriendBucket = null,
  initialFriendConnectionId = null, initialFriendEventId = null, appearance = "system", identityName,
  initialCircleDestination = null, openCircleTab = false }: {
  circlesReady: boolean; deskReady: boolean; boardReady: boolean; dealsReady: boolean;
  initialCircleInvitationId?: string | null;
  initialCircleDestination?: CreatorCircleDestination | null;
  openCircleTab?: boolean;
  initialFriendBucket?: "incoming" | "friends" | null;
  initialFriendConnectionId?: string | null;
  initialFriendEventId?: string | null;
  appearance?: "light" | "dark" | "system";
  identityName?: string;
}) {
  const client = useMemo(() => createBrowserSupabaseClient(), []);
  const [authOwnerId, setAuthOwnerId] = useState<string | null | undefined>(undefined);
  const ownerFence = useRef(new CreatorCommunityOwnerFence());
  const services = useMemo<CommunityServices>(() => {
    return {
      list: (supabase, options) => listCreatorFriendPage(supabase, options),
      blocked: (supabase) => listBlockedCreators(supabase),
      search: (supabase, handle) => searchCreatorsForFriends(supabase, handle),
      portrait: (supabase, profile) => signedCreatorFriendPortraitUrl(supabase, profile),
      actions: new CreatorFriendActionSession(client, undefined, (request) => {
        if (!authOwnerId) return Promise.reject(new Error("session_owner_mismatch"));
        return runWithOwnerAccess(client, authOwnerId, request);
      }),
    };
  }, [authOwnerId, client]);
  const [section, setSection] = useState<"friends" | "circles">(
    (initialCircleInvitationId || openCircleTab) && circlesReady ? "circles" : "friends",
  );
  const [bucket, setBucket] = useState<Bucket>(initialFriendBucket ?? "incoming");
  const [rows, setRows] = useState<CreatorFriendConnection[]>([]);
  const [cursor, setCursor] = useState<{ updatedAt: string; connectionId: string } | null>(null);
  const [portraits, setPortraits] = useState<Record<string, string>>({});
  const [blocked, setBlocked] = useState<BlockedCreator[]>([]);
  const [blockedState, setBlockedState] = useState<"loading" | "ready" | "error">("loading");
  const [state, setState] = useState<LoadingState>("loading");
  const [reload, setReload] = useState(0);
  const [draftHandle, setDraftHandle] = useState("");
  const [found, setFound] = useState<CreatorFriendSearchResult | null>(null);
  const [foundPortrait, setFoundPortrait] = useState<string | null>(null);
  const [searchState, setSearchState] = useState<"idle" | "loading" | "empty" | "error" | "ready">("idle");
  const [searchMessage, setSearchMessage] = useState("");
  const searchGeneration = useRef(0);
  const [busy, setBusy] = useState(false);
  const [retryPending, setRetryPending] = useState(false);
  const [pendingCommand, setPendingCommand] = useState<CreatorFriendCommand | null>(null);
  const [actionMessage, setActionMessage] = useState("");
  const [actionMessageIsError, setActionMessageIsError] = useState(false);
  const generation = useRef(0);
  const [loadedOwnerId, setLoadedOwnerId] = useState<string | null>(null);
  const initialFriendTargetLocated = useRef(false);
  const [friendNoticeAvailable, setFriendNoticeAvailable] = useState<boolean | null>(null);

  useEffect(() => {
    if ((initialCircleInvitationId || openCircleTab) && circlesReady) setSection("circles");
  }, [circlesReady, initialCircleInvitationId, initialCircleDestination, openCircleTab]);

  useEffect(() => {
    const { data: { subscription } } = client.auth.onAuthStateChange((_event, session) => {
      const previousOwnerId = ownerFence.current.currentOwnerId;
      const changed = ownerFence.current.setOwner(session?.user.id ?? null);
      if (!changed) return;
      setAuthOwnerId(ownerFence.current.currentOwnerId);
      setLoadedOwnerId(null);
      setFriendNoticeAvailable(null);
      initialFriendTargetLocated.current = false;
      generation.current += 1;
      searchGeneration.current += 1;
      setRows([]); setCursor(null); setPortraits({}); setState("loading");
      setBlocked([]); setBlockedState("loading");
      setDraftHandle(""); setFound(null); setFoundPortrait(null);
      setSearchState("idle"); setSearchMessage("");
      setBusy(false); setRetryPending(false); setPendingCommand(null);
      setActionMessage(""); setActionMessageIsError(false);
      if (previousOwnerId) setBucket("incoming");
    });
    return () => subscription.unsubscribe();
  }, [client]);

  useEffect(() => {
    if (!authOwnerId) {
      setRows([]); setCursor(null); setPortraits({}); setLoadedOwnerId(null);
      setState("loading");
      return;
    }
    const ownerRead = ownerFence.current.begin();
    if (!ownerRead || ownerRead.ownerId !== authOwnerId) return;
    let active = true;
    const current = ++generation.current;
    setState("loading");
    const target = initialFriendBucket && bucket === initialFriendBucket && initialFriendEventId && initialFriendConnectionId
      ? { bucket: initialFriendBucket, eventId: initialFriendEventId, connectionId: initialFriendConnectionId } : null;
    const targetRead = target
      ? runWithOwnerAccess(client, authOwnerId, (owner) => readCreatorFriendNotice(
        owner, target.eventId, target.connectionId, target.bucket)).catch(() => null)
      : Promise.resolve(null);
    Promise.all([runWithOwnerAccess(client, authOwnerId,
      (owner) => services.list(owner, { bucket, limit: 20 })), targetRead]).then(([page, notifiedConnection]) => {
      if (!active || generation.current !== current
          || !ownerFence.current.isCurrent(ownerRead)) return;
      const connections = notifiedConnection && !page.connections.some((row) => row.connection_id === notifiedConnection.connection_id)
        ? [notifiedConnection, ...page.connections] : page.connections;
      setRows(connections);
      setFriendNoticeAvailable(target ? Boolean(notifiedConnection) : null);
      setCursor(page.nextCursor);
      setPortraits({});
      setLoadedOwnerId(ownerRead.ownerId);
      setState("ready");
      for (const connection of connections) {
        void services.portrait(client, connection).then((image) => {
          if (image && active && generation.current === current && ownerFence.current.isCurrent(ownerRead)) {
            setPortraits((previous) => ({ ...previous, [connection.profile_id]: image }));
          }
        }).catch(() => {});
      }
    }).catch(() => {
      if (active && generation.current === current && ownerFence.current.isCurrent(ownerRead)) {
        setLoadedOwnerId(ownerRead.ownerId);
        setState("error");
      }
    });
    return () => { active = false; };
  }, [authOwnerId, bucket, client, initialFriendBucket, initialFriendConnectionId, initialFriendEventId, reload, services]);

  useEffect(() => {
    if (!friendNoticeAvailable || !initialFriendConnectionId || !initialFriendBucket
        || initialFriendTargetLocated.current || bucket !== initialFriendBucket
        || state !== "ready" || !authOwnerId || loadedOwnerId !== authOwnerId
        || !rows.some((row) => row.connection_id.toLowerCase()
          === initialFriendConnectionId.toLowerCase())) return;
    const target = document.getElementById(`friend-connection-${initialFriendConnectionId}`);
    if (!target) return;
    const frame = window.requestAnimationFrame(() => {
      initialFriendTargetLocated.current = true;
      target.scrollIntoView({ block: "center" });
      target.focus({ preventScroll: true });
    });
    return () => window.cancelAnimationFrame(frame);
  }, [authOwnerId, bucket, friendNoticeAvailable, initialFriendBucket, initialFriendConnectionId,
    loadedOwnerId, rows, state]);

  useEffect(() => {
    if (!authOwnerId) {
      setBlocked([]); setBlockedState("loading");
      return;
    }
    const ownerRead = ownerFence.current.begin();
    if (!ownerRead || ownerRead.ownerId !== authOwnerId) return;
    let active = true;
    setBlockedState("loading");
    runWithOwnerAccess(client, authOwnerId, (owner) => services.blocked(owner)).then((items) => {
      if (active && ownerFence.current.isCurrent(ownerRead)) {
        setBlocked(items); setBlockedState("ready");
      }
    }, () => {
      if (active && ownerFence.current.isCurrent(ownerRead)) setBlockedState("error");
    });
    return () => { active = false; };
  }, [authOwnerId, client, reload, services]);

  async function search(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    await searchCreators();
  }

  async function searchCreators() {
    const ownerRead = ownerFence.current.begin();
    if (!authOwnerId || !ownerRead || ownerRead.ownerId !== authOwnerId
        || searchState === "loading" || busy || retryPending) return;
    const current = ++searchGeneration.current;
    setSearchState("loading");
    setSearchMessage("");
    setFound(null);
    setFoundPortrait(null);
    try {
      const result = await runWithOwnerAccess(client, authOwnerId, (owner) => services.search(owner, draftHandle));
      if (searchGeneration.current !== current || !ownerFence.current.isCurrent(ownerRead)) return;
      if (!result.length) {
        setSearchState("empty");
        return;
      }
      const profile = result[0];
      setFound(profile);
      setSearchState("ready");
      void services.portrait(client, profile).then((portrait) => {
        if (searchGeneration.current === current && ownerFence.current.isCurrent(ownerRead)) {
          setFoundPortrait(portrait);
        }
      }).catch(() => {});
    } catch (error) {
      if (searchGeneration.current !== current || !ownerFence.current.isCurrent(ownerRead)) return;
      setSearchMessage(error instanceof Error && error.message.includes("complete Cosign username")
        ? error.message : "Creator search could not load. Check your connection and try again.");
      setSearchState("error");
    }
  }

  async function loadMore() {
    const ownerRead = ownerFence.current.begin();
    if (!authOwnerId || !ownerRead || ownerRead.ownerId !== authOwnerId
        || !cursor || (state !== "ready" && state !== "more_error")) return;
    const current = generation.current;
    setState("more");
    try {
      const page = await runWithOwnerAccess(client, authOwnerId,
        (owner) => services.list(owner, { bucket, before: cursor, limit: 20 }));
      if (generation.current !== current || !ownerFence.current.isCurrent(ownerRead)) return;
      setRows((previous) => {
        const known = new Set(previous.map((row) => row.connection_id));
        return [...previous, ...page.connections.filter((row) => !known.has(row.connection_id))];
      });
      setCursor(page.nextCursor);
      setState("ready");
      for (const connection of page.connections) {
        void services.portrait(client, connection).then((image) => {
          if (image && generation.current === current && ownerFence.current.isCurrent(ownerRead)) {
            setPortraits((previous) => ({ ...previous, [connection.profile_id]: image }));
          }
        }).catch(() => {});
      }
    } catch {
      if (generation.current === current && ownerFence.current.isCurrent(ownerRead)) {
        setState("more_error");
      }
    }
  }

  async function runAction(command: CreatorFriendCommand, success: string): Promise<boolean> {
    const ownerRead = ownerFence.current.begin();
    if (!authOwnerId || !ownerRead || ownerRead.ownerId !== authOwnerId || busy || retryPending) {
      return false;
    }
    setBusy(true);
    setPendingCommand(command);
    setActionMessage(""); setActionMessageIsError(false);
    try {
      const result = await services.actions.run(command);
      if (!ownerFence.current.isCurrent(ownerRead)) return false;
      setPendingCommand(null);
      setActionMessageIsError(false);
      setActionMessage(command.operation === "report" && result.reportId
        ? success + " Reference " + result.reportId + "."
        : success);
      setReload((value) => value + 1);
      setSearchState("idle");
      setFound(null);
      setFoundPortrait(null);
      return true;
    } catch (error) {
      if (!ownerFence.current.isCurrent(ownerRead)) return false;
      const uncertain = services.actions.hasPendingResult;
      setRetryPending(uncertain);
      setActionMessageIsError(true);
      if (!uncertain) setPendingCommand(null);
      setActionMessage(creatorActionFailure(error, uncertain, command));
      return false;
    } finally {
      if (ownerFence.current.isCurrent(ownerRead)) setBusy(false);
    }
  }

  async function retryAction() {
    const ownerRead = ownerFence.current.begin();
    if (!authOwnerId || !ownerRead || ownerRead.ownerId !== authOwnerId || busy || !retryPending) return;
    setBusy(true);
    try {
      const result = await services.actions.retryPending();
      if (!ownerFence.current.isCurrent(ownerRead)) return;
      setRetryPending(false);
      setPendingCommand(null);
      setActionMessageIsError(false);
      setActionMessage(pendingCommand?.operation === "report" && result.reportId
        ? "Your private report was recorded. Reference " + result.reportId + "."
        : "The action was confirmed.");
      setReload((value) => value + 1);
      setSearchState("idle");
      setFound(null);
      setFoundPortrait(null);
    } catch (error) {
      if (!ownerFence.current.isCurrent(ownerRead)) return;
      const uncertain = services.actions.hasPendingResult;
      setRetryPending(uncertain);
      setActionMessageIsError(true);
      if (!uncertain) setPendingCommand(null);
      setActionMessage(creatorActionFailure(error, uncertain, pendingCommand ?? undefined));
    } finally {
      if (ownerFence.current.isCurrent(ownerRead)) setBusy(false);
    }
  }

  function selectBucket(nextBucket: Bucket) {
    if (nextBucket === bucket) return;
    generation.current += 1;
    setCursor(null);
    setState("loading");
    setBucket(nextBucket);
  }

  function showRequestBucket(nextBucket: Extract<Bucket, "incoming" | "sent">) {
    selectBucket(nextBucket);
    window.requestAnimationFrame(() => {
      const heading = document.getElementById("community-list-heading");
      if (!heading) return;
      heading.scrollIntoView({
        block: "start",
        behavior: window.matchMedia("(prefers-reduced-motion: reduce)").matches ? "auto" : "smooth",
      });
      heading.focus({ preventScroll: true });
    });
  }

  const title = bucket === "incoming" ? "Friend requests"
    : bucket === "sent" ? "Requests you’ve sent" : "Your friends";
  const invitationTarget = circleInvitationTargetStatus({
    invitationId: initialCircleInvitationId,
    communityReady: true,
    circlesReady,
    loadState: "loading",
  });

  return <div className={`role-desk role-desk--creator role-desk--${appearance} community-page ${styles.theme}`}>
    <header className={`role-desk__header ${styles.header}`}>
      <Link href="/" aria-label="Cosign home"><img src="/cosign-wordmark-aligned.png" alt="Cosign"/></Link>
      <span className="role-desk__role">Creator Community</span>
    </header>
    <main className={`role-desk__main community-main ${styles.main}`}>
      <WorkspacePageHeading className="community-page-heading" title="Community"/>
      {invitationTarget === "unavailable" && <p className="community-empty" role="status">
        <strong>Circle invitation unavailable</strong>
        This invitation can’t be opened right now. Return to Notifications to check for updates.
      </p>}
      {openCircleTab && !circlesReady && <p className="community-empty" role="status">Circles are unavailable here.</p>}
      <div className="community-segments" role="group" aria-label="Community sections">
        <button type="button" id="community-tab-friends"
          aria-controls="community-panel-friends" aria-pressed={section === "friends"}
          onClick={() => setSection("friends")}>Friends</button>
        <button type="button" id="community-tab-circles"
          aria-controls="community-panel-circles" aria-pressed={section === "circles"}
          aria-disabled={!circlesReady} disabled={!circlesReady}
          aria-label={!circlesReady ? "Circles, unavailable" : undefined}
          onClick={() => { if (circlesReady) setSection("circles"); }}>
          Circles</button>
      </div>
      <div id="community-panel-friends" aria-labelledby="community-tab-friends"
        hidden={section !== "friends"}>
      {authOwnerId === undefined ? <p className="community-empty" role="status">
        Checking your account…
      </p> : authOwnerId === null ? <p className="community-empty" role="status">
        <strong>Sign in to view your Creator connections.</strong>
        <Link className="community-small-link" href="/auth?mode=signin">Sign in</Link>
      </p> : loadedOwnerId !== authOwnerId ? <p className="community-empty" role="status">
        Loading your Creator connections…
      </p> : <>
      <div className="community-friends-grid">
      <section className="community-section" aria-label="Find creators">
        <form id="community-search-form" className="community-search" role="search"
          onSubmit={(event) => void search(event)}>
          <label htmlFor="community-handle">Find creators</label>
          <div><input id="community-handle" type="search" autoComplete="off" maxLength={81}
            disabled={searchState === "loading" || busy || retryPending}
            value={draftHandle} onChange={(event) => {
              searchGeneration.current += 1;
              setDraftHandle(event.target.value);
              setSearchState("idle"); setSearchMessage(""); setFound(null); setFoundPortrait(null);
            }}
            placeholder="@username"/>
            <button type="submit" disabled={searchState === "loading" || busy || retryPending}>
              {searchState === "loading" ? "Searching…" : "Search"}
            </button></div>
          <small>Enter a full Cosign username. Your contacts aren’t uploaded.</small>
        </form>
        {searchState === "error" && <div className="community-alert" role="alert">
          <p>{searchMessage}</p>
          <button type="button" disabled={busy || retryPending} onClick={() => void searchCreators()}>
            Try again</button>
        </div>}
        {searchState === "empty" && <div className="community-empty" role="status">
          <strong>No Creator found</strong>
          <p>Check the full username and try again.</p>
        </div>}
        {found && <CreatorSearchCard profile={found} portrait={foundPortrait}
          disabled={busy || retryPending} onShowRequests={() => showRequestBucket(
            found.friendship_state === "incoming_pending" ? "incoming" : "sent")}
          onSend={() => void runAction(
            { operation: "send", profileId: found.profile_id }, "Friend request sent.")}/>}
      </section>

      <section className="community-section community-list-panel" aria-labelledby="community-list-heading">
        <div className="community-list-tabs" role="group" aria-label="Friend lists">
          {buckets.map((item) => <button key={item.key} type="button"
            id={"community-subtab-" + item.key}
            aria-controls="community-connection-list"
            aria-pressed={bucket === item.key}
            onClick={() => selectBucket(item.key)} onKeyDown={(event) => {
              const next = nextFriendBucket(item.key, event.key);
              if (!next) return;
              event.preventDefault();
              selectBucket(next);
              document.getElementById("community-subtab-" + next)?.focus();
            }}>
            {item.label}</button>)}
        </div>
        <div id="community-connection-list" aria-busy={state === "loading" || state === "more"}>
        <h2 className="community-list-title" id="community-list-heading" tabIndex={-1}>{title}</h2>
        {state === "ready" && bucket === initialFriendBucket && friendNoticeAvailable === false
          && <p className="community-empty" role="status">This friend alert is unavailable.</p>}
        {actionMessage && <div className="community-alert"
          role={actionMessageIsError ? "alert" : "status"}>
          <p>{actionMessage}</p>
          {retryPending && <button type="button" disabled={busy} onClick={() => void retryAction()}>
            {busy ? "Checking…" : "Retry same action"}</button>}
          {actionMessageIsError && <button type="button" disabled={busy}
            onClick={() => setReload((value) => value + 1)}>Refresh list</button>}
        </div>}
        {state === "loading" && <p className="community-empty" role="status">Loading {title.toLowerCase()}…</p>}
        {state === "error" && <div className="community-alert" role="alert">
          <p>Couldn’t load {title.toLowerCase()}.</p>
          <button type="button" onClick={() => setReload((value) => value + 1)}>Try again</button>
        </div>}
        {state === "ready" && rows.length === 0 && <div className="community-empty" role="status">
          <strong>{bucket === "incoming" ? "No incoming requests"
            : bucket === "sent" ? "No sent requests" : "No friends yet"}</strong>
          <p>{bucket === "friends" ? "Search for a Creator above to send your first request."
            : bucket === "incoming" ? "Requests from Creators will appear here."
              : "Requests you send will appear here."}</p>
        </div>}
        {rows.length > 0 && state !== "loading" && state !== "error" && <ul className="community-list">
          {rows.map((row) => <li key={row.connection_id}
            id={`friend-connection-${row.connection_id}`}
            tabIndex={friendNoticeAvailable && row.connection_id === initialFriendConnectionId ? -1 : undefined}>
            <CreatorConnectionCard row={row} portrait={portraits[row.profile_id]}
              bucket={bucket} disabled={busy || retryPending} onAction={runAction}/>
          </li>)}
        </ul>}
        {state === "more_error" && <p id="community-more-error" className="community-more-error"
          role="alert">The next page of connections couldn’t load.</p>}
        {cursor && state !== "loading" && state !== "error" && <button className="community-more" type="button"
          disabled={state === "more" || busy || retryPending}
          aria-describedby={state === "more_error" ? "community-more-error" : undefined}
          onClick={() => void loadMore()}>
          {state === "more" ? "Loading…" : state === "more_error" ? "Try again" : "Load more"}
        </button>}
        </div>
      </section>
      </div>

      <section className="community-safety" aria-labelledby="community-safety-heading">
        <h2 id="community-safety-heading">Connection privacy</h2>
        <p>Friend connections don’t expose deals, payments, or analytics. Analytics sharing is opt-in for each friend; messages require an accepted connection.</p>
        <details>
          <summary>Blocked creators</summary>
          {blockedState === "loading" && <p role="status">Loading…</p>}
          {blockedState === "error" && <div className="community-alert" role="alert">
            <p>Your blocked list couldn’t load.</p>
            <button type="button" onClick={() => setReload((value) => value + 1)}>
              Try again</button>
          </div>}
          {blockedState === "ready" && blocked.length === 0 && <p>No Creators are blocked.</p>}
          {blockedState === "ready" && blocked.length > 0 && <ul className="community-blocked">
            {blocked.map((person) => <li key={person.profile_id}>
              <span><strong>{person.display_name}</strong><small>@{person.handle}</small></span>
              <button type="button" disabled={busy || retryPending}
                onClick={() => void runAction(
                  { operation: "unblock", profileId: person.profile_id }, "Creator unblocked.")}>
                Unblock</button>
            </li>)}
          </ul>}
        </details>
      </section>
      </>}
      </div>
      {circlesReady && <div id="community-panel-circles" aria-labelledby="community-tab-circles"
        hidden={section !== "circles"}>
        <CreatorCirclesPanel client={client} initialInvitationId={initialCircleInvitationId}
          key={initialCircleDestination?.notice?.id ?? initialCircleDestination?.circleId ?? "directory"}
          initialDestination={initialCircleDestination}/>
      </div>}
    </main>
    <DeskNavigation role="creator" current="Community" identityName={identityName}
      ready={{ Desk: deskReady, Board: boardReady, Deals: dealsReady, Community: true }}/>
  </div>;
}

function Avatar({ name, portrait, size = "normal" }: {
  name: string; portrait?: string | null; size?: "normal" | "large";
}) {
  const initials = name.trim().split(/\s+/).slice(0, 2).map((part) => part[0] ?? "")
    .join("").toUpperCase() || "?";
  return <span className={"community-avatar" + (size === "large" ? " community-avatar--large" : "")}
    aria-hidden="true">{portrait ? <img src={portrait} alt=""/> : initials}</span>;
}

function CreatorSearchCard({ profile, portrait, disabled, onSend, onShowRequests }: {
  profile: CreatorFriendSearchResult; portrait: string | null; disabled: boolean;
  onSend: () => void; onShowRequests: () => void;
}) {
  const label = profile.friendship_state === "friends" ? "Already friends"
    : profile.friendship_state === "incoming_pending" ? "Request waiting for you"
    : profile.friendship_state === "outgoing_pending" ? "Request sent" : "Not connected";
  const route = "/app/creator/community/friends/" + encodeURIComponent(profile.profile_id);
  return <article className="community-person community-person--search">
    <Avatar name={profile.display_name} portrait={portrait}/>
    <div className="community-person__identity">
      <strong>{profile.display_name}</strong><span>@{profile.handle}</span><small>{label}</small>
    </div>
    <div className="community-person__links">
      <Link className="community-small-link" href={route}>
        Profile<span className="visually-hidden"> for {profile.display_name}</span>
      </Link>
      {profile.friendship_state === "friends" && <Link className="community-small-link"
        href={route + "/messages"}>Message<span className="visually-hidden">
          {" "}{profile.display_name}</span></Link>}
    </div>
    {profile.friendship_state === "none" && <div className="community-actions">
      <button className="community-primary community-compact" type="button"
        disabled={disabled} onClick={onSend}>Add friend</button>
    </div>}
    {(profile.friendship_state === "incoming_pending" || profile.friendship_state === "outgoing_pending")
      && <div className="community-actions">
        <button className="community-secondary community-compact" type="button"
          disabled={disabled} onClick={onShowRequests}>
          {profile.friendship_state === "incoming_pending" ? "Review request" : "View sent request"}
        </button>
      </div>}
  </article>;
}

function CreatorConnectionCard({ row, portrait, bucket, disabled, onAction }: {
  row: CreatorFriendConnection; portrait?: string; bucket: Bucket; disabled: boolean;
  onAction: (command: CreatorFriendCommand, success: string) => Promise<boolean>;
}) {
  const route = "/app/creator/community/friends/" + encodeURIComponent(row.profile_id);
  return <article className={"community-person" + (bucket === "incoming" ? " community-person--request" : "")}>
    <Avatar name={row.display_name} portrait={portrait}/>
    <div className="community-person__identity">
      <strong>{row.display_name}</strong><span>@{row.handle}</span>
      <small>{bucket === "incoming" ? "Wants to connect"
        : bucket === "sent" ? "Request sent" : "Cosign Creator"}</small>
    </div>
    <div className="community-person__links">
      <Link className="community-small-link" href={route}>Profile<span className="visually-hidden">
        {" "}for {row.display_name}</span></Link>
      {bucket === "friends" && <Link className="community-small-link"
        href={route + "/messages"}>Message<span className="visually-hidden">
          {" "}{row.display_name}</span></Link>}
    </div>
    {bucket === "incoming" && <div className="community-actions">
      <button className="community-secondary community-compact" type="button" disabled={disabled}
        onClick={() => void onAction({ operation: "transition", connectionId: row.connection_id,
          action: "decline", expectedVersion: row.version }, "Request declined.")}>
        Decline<span className="visually-hidden"> {row.display_name}’s request</span></button>
      <button className="community-primary community-compact" type="button" disabled={disabled}
        onClick={() => void onAction({ operation: "transition", connectionId: row.connection_id,
          action: "accept", expectedVersion: row.version }, "You’re now friends.")}>
        Accept<span className="visually-hidden"> {row.display_name}’s request</span></button>
    </div>}
    {bucket === "sent" && <div className="community-actions">
      <button className="community-secondary community-compact" type="button" disabled={disabled}
        onClick={() => {
          if (window.confirm("Cancel this friend request?")) void onAction({
            operation: "transition", connectionId: row.connection_id,
            action: "cancel", expectedVersion: row.version,
          }, "Friend request canceled.");
        }}>Cancel request</button>
    </div>}
    {bucket === "friends" && <details className="community-person__more">
      <summary>More</summary>
      <div className="community-person__menu">
        <p>Analytics are shared only with your consent. Messages stay private to accepted friends.</p>
        <ReportForm profileId={row.profile_id} disabled={disabled} onReport={(command) =>
          onAction(command, "Your private report was recorded.")}/>
        <button className="community-destructive" type="button" disabled={disabled}
          onClick={() => {
            if (window.confirm("Remove " + row.display_name + " from your friends?")) void onAction({
              operation: "transition", connectionId: row.connection_id,
              action: "remove", expectedVersion: row.version,
            }, "Creator removed from your friends.");
          }}>Remove friend</button>
        <button className="community-destructive" type="button" disabled={disabled}
          onClick={() => {
            if (window.confirm("Block " + row.display_name + "? This also removes the friend connection.")) {
              void onAction({ operation: "block", profileId: row.profile_id }, "Creator blocked.");
            }
          }}>Block Creator</button>
      </div>
    </details>}
  </article>;
}

function ReportForm({ profileId, disabled, onReport }: {
  profileId: string; disabled: boolean;
  onReport: (command: CreatorFriendCommand) => Promise<boolean>;
}) {
  const [category, setCategory] = useState("harassment");
  const [details, setDetails] = useState("");
  const [open, setOpen] = useState(false);
  const [sending, setSending] = useState(false);
  function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    setSending(true);
    void onReport({ operation: "report", profileId, category, details: details.trim() })
      .then((confirmed) => { if (confirmed) setDetails(""); })
      .finally(() => setSending(false));
  }
  return <details className="community-report" open={open} onToggle={(event) =>
    setOpen(event.currentTarget.open)}>
    <summary>Report Creator</summary>
    <form onSubmit={submit}>
      <label>Reason
        <select disabled={disabled || sending} value={category}
          onChange={(event) => setCategory(event.target.value)}>
          <option value="harassment">Harassment</option>
          <option value="spam">Spam</option>
          <option value="impersonation">Impersonation</option>
          <option value="unsafe_content">Unsafe content</option>
          <option value="other">Other</option>
        </select>
      </label>
      <label>Details (optional)
        <textarea disabled={disabled || sending} value={details} maxLength={2000} rows={3}
          onChange={(event) => setDetails(event.target.value)}/>
      </label>
      <button type="submit" disabled={disabled || sending}>
        {sending ? "Submitting…" : "Submit private report"}</button>
      <small>Reports are private.</small>
    </form>
  </details>;
}

function creatorActionFailure(
  cause: unknown, uncertain: boolean, command?: CreatorFriendCommand,
): string {
  if (uncertain) {
    return "We couldn’t confirm this action. Retry the same request, or refresh the list and check its current state.";
  }
  const code = typeof cause === "object" && cause !== null && "code" in cause
    ? cause.code : null;
  if (code === "54000") {
    return "You’ve reached the limit for new friend requests in the last 24 hours. Try again later.";
  }
  if (code === "P0001") {
    return command?.operation === "share_analytics"
      ? "This analytics-sharing setting changed on another device. Refresh the profile before trying again."
      : "This relationship changed on another device. Refresh the list before trying again.";
  }
  if (code === "42501" || code === "28000") {
    return "This Creator or relationship is no longer available to your account.";
  }
  if (code === "22023" || code === "23505") {
    return "This action conflicts with the current server state. Refresh and check before trying again.";
  }
  return "The action could not be completed. Refresh and check the current state.";
}

export function CreatorFriendProfileOwnerGate({ userId, children }: {
  userId: string;
  children: ReactNode;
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
      if (session?.user) {
        router.replace("/");
      } else {
        const next = `${window.location.pathname}${window.location.search}`;
        router.replace(`/auth?mode=signin&next=${encodeURIComponent(next)}`);
      }
    });
    return () => {
      active = false;
      subscription.unsubscribe();
    };
  }, [client, router, userId]);

  if (!sessionChecked || sessionOwner?.toLowerCase() !== userId.toLowerCase()) {
    return <section className="community-profile-note" role={sessionChecked ? "alert" : "status"}>
      <p>{sessionChecked
        ? "Your sign-in changed. Returning to Cosign…"
        : "Checking your sign-in…"}</p>
    </section>;
  }
  return children;
}

export function CreatorFriendProfileActions({ profile, sharing, userId }: {
  profile: CreatorFriendProfileDetail;
  sharing: CreatorFriendAnalyticsSharing | null;
  userId: string;
}) {
  const router = useRouter();
  const client = useMemo(() => createBrowserSupabaseClient(), []);
  const ownerFence = useRef(new CreatorCommunityOwnerFence());
  const sessionRef = useRef<CreatorFriendActionSession | null>(null);
  const [authOwnerId, setAuthOwnerId] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const [retryPending, setRetryPending] = useState(false);
  const [pendingCommand, setPendingCommand] = useState<CreatorFriendCommand | null>(null);
  const [message, setMessage] = useState("");
  const [messageIsError, setMessageIsError] = useState(false);

  useEffect(() => {
    let active = true;
    let redirecting = false;
    const expectedOwner = userId.toLowerCase();
    const { data: { subscription } } = client.auth.onAuthStateChange((_event, session) => {
      if (!active) return;
      const nextOwner = session?.user.id ?? null;
      ownerFence.current.setOwner(nextOwner);
      const normalizedOwner = nextOwner?.toLowerCase() ?? null;
      setAuthOwnerId(normalizedOwner);
      if (normalizedOwner === expectedOwner) {
        redirecting = false;
        return;
      }
      sessionRef.current = null;
      setBusy(false);
      setRetryPending(false);
      setPendingCommand(null);
      setMessage("");
      if (redirecting) return;
      redirecting = true;
      const next = `${window.location.pathname}${window.location.search}`;
      router.replace(`/auth?mode=signin&next=${encodeURIComponent(next)}`);
    });
    return () => {
      active = false;
      ownerFence.current.setOwner(null);
      sessionRef.current = null;
      subscription.unsubscribe();
    };
  }, [client, router, userId]);

  async function act(command: CreatorFriendCommand, success: string): Promise<boolean> {
    if (busy || retryPending) return false;
    const ownerRead = ownerFence.current.begin();
    if (!ownerRead || ownerRead.ownerId !== userId.toLowerCase()) return false;
    setBusy(true);
    setPendingCommand(command);
    setMessage(""); setMessageIsError(false);
    try {
      const accessToken = await captureOwnerAccessToken(client, userId);
      if (!ownerFence.current.isCurrent(ownerRead)) return false;
      const session = new CreatorFriendActionSession(createOwnerAccessClient(accessToken));
      sessionRef.current = session;
      const result = await session.run(command);
      if (!ownerFence.current.isCurrent(ownerRead)) return false;
      setPendingCommand(null);
      setMessageIsError(false);
      setMessage(command.operation === "report" && result.reportId
        ? success + " Reference " + result.reportId + "."
        : success);
      router.refresh();
      return true;
    } catch (error) {
      if (!ownerFence.current.isCurrent(ownerRead)) return false;
      const uncertain = sessionRef.current?.hasPendingResult ?? false;
      setRetryPending(uncertain);
      setMessageIsError(true);
      if (!uncertain) setPendingCommand(null);
      setMessage(creatorActionFailure(error, uncertain, command));
      return false;
    } finally {
      if (ownerFence.current.isCurrent(ownerRead)) setBusy(false);
    }
  }

  async function retry() {
    if (busy || !retryPending) return;
    const ownerRead = ownerFence.current.begin();
    const session = sessionRef.current;
    if (!ownerRead || ownerRead.ownerId !== userId.toLowerCase() || !session?.hasPendingResult) return;
    setBusy(true);
    try {
      const result = await session.retryPending();
      if (!ownerFence.current.isCurrent(ownerRead)) return;
      setRetryPending(false);
      setPendingCommand(null);
      setMessageIsError(false);
      setMessage(pendingCommand?.operation === "report" && result.reportId
        ? "Your private report was recorded. Reference " + result.reportId + "."
        : "The action was confirmed.");
      router.refresh();
    } catch (error) {
      if (!ownerFence.current.isCurrent(ownerRead)) return;
      const uncertain = session.hasPendingResult;
      setRetryPending(uncertain);
      setMessageIsError(true);
      if (!uncertain) setPendingCommand(null);
      setMessage(creatorActionFailure(error, uncertain, pendingCommand ?? undefined));
    } finally {
      if (ownerFence.current.isCurrent(ownerRead)) setBusy(false);
    }
  }

  const disabled = authOwnerId !== userId.toLowerCase() || busy || retryPending;
  let primary: ReactNode = null;
  if (profile.friendship_state === "none") {
    primary = <button className="community-primary" type="button" disabled={disabled}
      onClick={() => void act({ operation: "send", profileId: profile.profile_id },
        "Friend request sent.")}>Add friend</button>;
  } else if (profile.friendship_state === "incoming_pending"
      && profile.connection_id && profile.connection_version) {
    primary = <div className="community-actions community-profile-actions">
      <button className="community-secondary" type="button" disabled={disabled}
        onClick={() => void act({ operation: "transition", connectionId: profile.connection_id!,
          action: "decline", expectedVersion: profile.connection_version! }, "Request declined.")}>Decline</button>
      <button className="community-primary" type="button" disabled={disabled}
        onClick={() => void act({ operation: "transition", connectionId: profile.connection_id!,
          action: "accept", expectedVersion: profile.connection_version! }, "You’re now friends.")}>Accept request</button>
    </div>;
  } else if (profile.friendship_state === "outgoing_pending"
      && profile.connection_id && profile.connection_version) {
    primary = <button className="community-secondary" type="button" disabled={disabled}
      onClick={() => void act({ operation: "transition", connectionId: profile.connection_id!,
        action: "cancel", expectedVersion: profile.connection_version! }, "Friend request canceled.")}>
      Cancel request</button>;
  } else if (profile.friendship_state === "friends" && profile.connection_id
      && profile.connection_version) {
    primary = <div className="community-profile-friend-actions">
      <Link className="community-primary community-message-link"
        href={`/app/creator/community/friends/${encodeURIComponent(profile.profile_id)}/messages`}>
        Message {profile.display_name}
      </Link>
      <Link className="community-secondary community-message-link"
        href={`/app/creator/community/friends/${encodeURIComponent(profile.profile_id)}/analytics`}>
        View shared analytics
      </Link>
      <section className="community-analytics-share" aria-labelledby="friend-analytics-title">
        <h2 id="friend-analytics-title">Analytics sharing</h2>
        {sharing === null ? <>
          <p role="status">
            Your sharing settings could not be confirmed. Reload the profile to try again.
          </p>
          <button className="community-secondary" type="button" disabled={disabled}
            onClick={() => router.refresh()}>Reload sharing settings</button>
        </> : <>
          <label>
            <input type="checkbox" checked={sharing.shared_by_me} disabled={disabled}
              onChange={(event) => void act({
                operation: "share_analytics", profileId: profile.profile_id,
                shared: event.currentTarget.checked, expectedVersion: sharing.my_version,
              }, event.currentTarget.checked
                ? "You chose to share analytics with this friend."
                : "Analytics sharing with this friend is off.")}/>
            <span><strong>Share your analytics with {profile.display_name}</strong>
              <small>Only this friend can see analytics you choose to share. Campaign, deal, and payment details stay private.</small>
            </span>
          </label>
          <p className="community-analytics-share__status" role="status">
            {sharing.shared_by_me
              ? "Sharing permission is on. Shared metrics aren’t available here yet."
              : "Sharing is off by default. Shared metrics aren’t available here yet."}
          </p>
          <p className="community-analytics-share__recipient" role="status">
            {sharing.shared_with_me
              ? `${profile.display_name} has chosen to share analytics with you. Shared metrics aren’t available here yet.`
              : `${profile.display_name} has not chosen to share analytics with you.`}
          </p>
        </>}
      </section>
      <details className="community-profile-manage">
        <summary>Manage friendship</summary>
        <div className="community-person__menu">
          <ReportForm profileId={profile.profile_id} disabled={disabled}
            onReport={(command) => act(command, "Your private report was recorded.")}/>
          <button className="community-destructive" type="button" disabled={disabled}
            onClick={() => {
              if (window.confirm("Remove " + profile.display_name + " from your friends?")) {
                void act({ operation: "transition", connectionId: profile.connection_id!,
                  action: "remove", expectedVersion: profile.connection_version! },
                "Creator removed from your friends.");
              }
            }}>Remove friend</button>
          <button className="community-destructive" type="button" disabled={disabled}
            onClick={() => {
              if (window.confirm("Block " + profile.display_name + "? This also removes the friend connection.")) {
                void act({ operation: "block", profileId: profile.profile_id }, "Creator blocked.");
              }
            }}>Block Creator</button>
        </div>
      </details>
    </div>;
  }

  return <div className="community-profile-actions-wrap">
    {primary}
    {message && <div className="community-alert" role={messageIsError ? "alert" : "status"}>
      <p>{message}</p>
      {retryPending && <button type="button" disabled={busy} onClick={() => void retry()}>
        {busy ? "Checking…" : "Retry same action"}</button>}
      {messageIsError && !retryPending && <button type="button" onClick={() => router.refresh()}>
        Reload profile</button>}
    </div>}
  </div>;
}
