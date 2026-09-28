"use client";

import Link from "next/link";
import { useRouter } from "next/navigation";
import { useEffect, useMemo, useRef, useState, type FormEvent, type ReactNode } from "react";
import { DeskNavigation } from "@/components/desks/desk-navigation";
import { createBrowserSupabaseClient } from "@/lib/supabase/browser";
import { nextFriendBucket, type FriendBucket } from "@/lib/community-tab-navigation";
import { circleInvitationTargetStatus } from "@/lib/circle-invitation-target";
import { CreatorCirclesPanel } from "@/components/community/creator-circles";
import {
  CreatorFriendActionSession, listBlockedCreators, listCreatorFriendPage,
  searchCreatorsForFriends, signedCreatorFriendPortraitUrl,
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
  initialCircleInvitationId = null, appearance = "system" }: {
  circlesReady: boolean; deskReady: boolean; boardReady: boolean; dealsReady: boolean;
  initialCircleInvitationId?: string | null;
  appearance?: "light" | "dark" | "system";
}) {
  const client = useMemo(() => createBrowserSupabaseClient(), []);
  const services = useMemo<CommunityServices>(() => {
    return {
      list: (supabase, options) => listCreatorFriendPage(supabase, options),
      blocked: (supabase) => listBlockedCreators(supabase),
      search: (supabase, handle) => searchCreatorsForFriends(supabase, handle),
      portrait: (supabase, profile) => signedCreatorFriendPortraitUrl(supabase, profile),
      actions: new CreatorFriendActionSession(client),
    };
  }, [client]);
  const [section, setSection] = useState<"friends" | "circles">(
    initialCircleInvitationId && circlesReady ? "circles" : "friends",
  );
  const [bucket, setBucket] = useState<Bucket>("incoming");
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
  const [busy, setBusy] = useState(false);
  const [retryPending, setRetryPending] = useState(false);
  const [pendingCommand, setPendingCommand] = useState<CreatorFriendCommand | null>(null);
  const [actionMessage, setActionMessage] = useState("");
  const generation = useRef(0);

  useEffect(() => {
    if (initialCircleInvitationId && circlesReady) setSection("circles");
  }, [circlesReady, initialCircleInvitationId]);

  useEffect(() => {
    let active = true;
    const current = ++generation.current;
    setState("loading");
    services.list(client, { bucket, limit: 20 }).then(async (page) => {
      const entries = await Promise.all(page.connections.map(async (connection) => {
        const image = await services.portrait(client, connection).catch(() => null);
        return image ? [connection.profile_id, image] as const : null;
      }));
      if (!active || generation.current !== current) return;
      setRows(page.connections);
      setCursor(page.nextCursor);
      setPortraits(Object.fromEntries(entries.filter(
        (entry): entry is readonly [string, string] => entry !== null,
      )));
      setState("ready");
    }).catch(() => {
      if (active && generation.current === current) setState("error");
    });
    return () => { active = false; };
  }, [bucket, client, reload, services]);

  useEffect(() => {
    let active = true;
    setBlockedState("loading");
    services.blocked(client).then((items) => {
      if (active) { setBlocked(items); setBlockedState("ready"); }
    }, () => { if (active) setBlockedState("error"); });
    return () => { active = false; };
  }, [client, reload, services]);

  async function search(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (searchState === "loading" || busy || retryPending) return;
    setSearchState("loading");
    setSearchMessage("");
    setFound(null);
    setFoundPortrait(null);
    try {
      const result = await services.search(client, draftHandle);
      if (!result.length) {
        setSearchState("empty");
        return;
      }
      const profile = result[0];
      setFound(profile);
      setFoundPortrait(await services.portrait(client, profile).catch(() => null));
      setSearchState("ready");
    } catch (error) {
      setSearchMessage(error instanceof Error && error.message.includes("complete Cosign username")
        ? error.message : "Creator search could not load. Check your connection and try again.");
      setSearchState("error");
    }
  }

  async function loadMore() {
    if (!cursor || state === "more") return;
    const current = generation.current;
    setState("more");
    try {
      const page = await services.list(client, { bucket, before: cursor, limit: 20 });
      const entries = await Promise.all(page.connections.map(async (connection) => {
        const image = await services.portrait(client, connection).catch(() => null);
        return image ? [connection.profile_id, image] as const : null;
      }));
      if (generation.current !== current) return;
      setRows((previous) => {
        const known = new Set(previous.map((row) => row.connection_id));
        return [...previous, ...page.connections.filter((row) => !known.has(row.connection_id))];
      });
      setPortraits((previous) => ({
        ...previous,
        ...Object.fromEntries(entries.filter(
          (entry): entry is readonly [string, string] => entry !== null,
        )),
      }));
      setCursor(page.nextCursor);
      setState("ready");
    } catch {
      if (generation.current === current) setState("more_error");
    }
  }

  async function runAction(command: CreatorFriendCommand, success: string): Promise<boolean> {
    if (busy || retryPending) return false;
    setBusy(true);
    setPendingCommand(command);
    setActionMessage("");
    try {
      const result = await services.actions.run(command);
      setPendingCommand(null);
      setActionMessage(command.operation === "report" && result.reportId
        ? success + " Reference " + result.reportId + "."
        : success);
      setReload((value) => value + 1);
      setSearchState("idle");
      setFound(null);
      setFoundPortrait(null);
      return true;
    } catch (error) {
      const uncertain = services.actions.hasPendingResult;
      setRetryPending(uncertain);
      if (!uncertain) setPendingCommand(null);
      setActionMessage(creatorActionFailure(error, uncertain, command));
      return false;
    } finally {
      setBusy(false);
    }
  }

  async function retryAction() {
    if (busy || !retryPending) return;
    setBusy(true);
    try {
      const result = await services.actions.retryPending();
      setRetryPending(false);
      setPendingCommand(null);
      setActionMessage(pendingCommand?.operation === "report" && result.reportId
        ? "Your private report was recorded. Reference " + result.reportId + "."
        : "The action was confirmed.");
      setReload((value) => value + 1);
      setSearchState("idle");
      setFound(null);
      setFoundPortrait(null);
    } catch (error) {
      const uncertain = services.actions.hasPendingResult;
      setRetryPending(uncertain);
      if (!uncertain) setPendingCommand(null);
      setActionMessage(creatorActionFailure(error, uncertain, pendingCommand ?? undefined));
    } finally {
      setBusy(false);
    }
  }

  const title = bucket === "incoming" ? "Friend requests"
    : bucket === "sent" ? "Requests you’ve sent" : "Your friends";
  const invitationTarget = circleInvitationTargetStatus({
    invitationId: initialCircleInvitationId,
    communityReady: true,
    circlesReady,
    loadState: "loading",
  });

  return <div className={`role-desk role-desk--creator role-desk--${appearance} community-page`}>
    <header className="role-desk__header">
      <Link href="/" aria-label="Cosign home"><img src="/cosign-wordmark.png" alt="Cosign"/></Link>
      <span className="role-desk__role">Creator Community</span>
    </header>
    <main className="role-desk__main community-main">
      <p className="role-desk__eyebrow">Your people, your pace</p>
      <h1 className="community-title">Community</h1>
      {invitationTarget === "unavailable" && <p className="community-empty" role="status">
        <strong>Circle invitation unavailable</strong>
        This invitation can’t be opened right now. Return to Notifications to check for updates.
      </p>}
      <div className="community-segments" role="group" aria-label="Community sections">
        <button type="button" id="community-tab-friends"
          aria-controls="community-panel-friends" aria-pressed={section === "friends"}
          onClick={() => setSection("friends")}>Friends</button>
        <button type="button" id="community-tab-circles"
          aria-controls="community-panel-circles" aria-pressed={section === "circles"}
          aria-disabled={!circlesReady} disabled={!circlesReady}
          title={!circlesReady ? "Circle preview is not enabled on this environment" : undefined}
          onClick={() => { if (circlesReady) setSection("circles"); }}>
          Circles {!circlesReady && <span>Coming later</span>}</button>
      </div>
      <div id="community-panel-friends" aria-labelledby="community-tab-friends"
        hidden={section !== "friends"}>
      <section className="community-section" aria-labelledby="community-friends-heading">
        <div className="role-desk__section-title">
          <div><p className="role-desk__eyebrow">Creator to Creator</p>
            <h2 id="community-friends-heading">Friends</h2></div>
        </div>
        <p className="community-copy">Find a Creator by their exact Cosign username. Requests and connections stay private to your account.</p>
        <form className="community-search" role="search" onSubmit={(event) => void search(event)}>
          <label htmlFor="community-handle">Find creators</label>
          <div><input id="community-handle" type="search" autoComplete="off" maxLength={81}
            disabled={searchState === "loading" || busy || retryPending}
            value={draftHandle} onChange={(event) => setDraftHandle(event.target.value)}
            placeholder="@username"/>
            <button type="submit" disabled={searchState === "loading" || busy || retryPending}>
              {searchState === "loading" ? "Searching…" : "Search"}
            </button></div>
          <small>Search matches one complete username. No contact list is uploaded.</small>
        </form>
        {searchState === "error" && <p className="community-alert" role="alert">{searchMessage}</p>}
        {searchState === "empty" && <p className="community-empty" role="status">
          No published Creator with that username is available to connect.</p>}
        {found && <CreatorSearchCard profile={found} portrait={foundPortrait}
          disabled={busy || retryPending} onSend={() => void runAction(
            { operation: "send", profileId: found.profile_id }, "Friend request sent.")}/>}
      </section>

      <section className="community-section" aria-labelledby="community-list-heading">
        <div className="community-list-tabs" role="group" aria-label="Friend lists">
          {buckets.map((item) => <button key={item.key} type="button"
            id={"community-subtab-" + item.key}
            aria-controls="community-connection-list"
            aria-pressed={bucket === item.key}
            onClick={() => setBucket(item.key)} onKeyDown={(event) => {
              const next = nextFriendBucket(item.key, event.key);
              if (!next) return;
              event.preventDefault();
              setBucket(next);
              document.getElementById("community-subtab-" + next)?.focus();
            }}>
            {item.label}</button>)}
        </div>
        <div id="community-connection-list">
        <h2 className="community-list-title" id="community-list-heading">{title}</h2>
        {actionMessage && <div className="community-alert" role="status">
          <p>{actionMessage}</p>
          {retryPending && <button type="button" disabled={busy} onClick={() => void retryAction()}>
            {busy ? "Checking…" : "Retry same action"}</button>}
          {retryPending && <button type="button" disabled={busy}
            onClick={() => setReload((value) => value + 1)}>Refresh list</button>}
          {!retryPending && <button type="button" onClick={() => setReload((value) => value + 1)}>
            Refresh list</button>}
        </div>}
        {state === "loading" && <p className="community-empty" role="status">Loading your {title.toLowerCase()}…</p>}
        {state === "error" && <div className="community-alert" role="alert">
          <p>Your {title.toLowerCase()} could not load.</p>
          <button type="button" onClick={() => setReload((value) => value + 1)}>Try again</button>
        </div>}
        {state === "ready" && rows.length === 0 && <div className="community-empty">
          <strong>{bucket === "incoming" ? "No new requests" : bucket === "sent" ? "No sent requests" : "Your friend list is ready"}</strong>
          <p>{bucket === "friends" ? "Search for a Creator above to send your first request."
            : "When there’s an update, it will appear here."}</p>
        </div>}
        {rows.length > 0 && state !== "loading" && state !== "error" && <ul className="community-list">
          {rows.map((row) => <li key={row.connection_id}>
            <CreatorConnectionCard row={row} portrait={portraits[row.profile_id]}
              bucket={bucket} disabled={busy || retryPending} onAction={runAction}/>
          </li>)}
        </ul>}
        {cursor && <button className="community-more" type="button"
          disabled={state === "more" || busy} onClick={() => void loadMore()}>
          {state === "more" ? "Loading…" : state === "more_error" ? "Try loading more" : "Load more"}
        </button>}
        </div>
      </section>

      <section className="community-safety" aria-labelledby="community-safety-heading">
        <p className="role-desk__eyebrow">Your privacy and safety</p>
        <h2 id="community-safety-heading">You choose what you share</h2>
        <p>Friend connections never reveal private deals or payment details. Analytics require explicit per-friend consent. Direct messages stay private to accepted friends. Circle access follows Creator rank milestones.</p>
        <details>
          <summary>Blocked creators</summary>
          {blockedState === "loading" && <p role="status">Loading…</p>}
          {blockedState === "error" && <p role="alert">Your blocked list could not load. Refresh the page to try again.</p>}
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
      </div>
      {circlesReady && <div id="community-panel-circles" aria-labelledby="community-tab-circles"
        hidden={section !== "circles"}>
        <CreatorCirclesPanel client={client} initialInvitationId={initialCircleInvitationId}/>
      </div>}
    </main>
    <DeskNavigation role="creator" current="Community"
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

function CreatorSearchCard({ profile, portrait, disabled, onSend }: {
  profile: CreatorFriendSearchResult; portrait: string | null; disabled: boolean; onSend: () => void;
}) {
  const label = profile.friendship_state === "friends" ? "Already friends"
    : profile.friendship_state === "incoming_pending" ? "Request waiting for you"
    : profile.friendship_state === "outgoing_pending" ? "Request sent" : "Creator";
  return <article className="community-person community-person--search">
    <Avatar name={profile.display_name} portrait={portrait}/>
    <div className="community-person__identity">
      <strong>{profile.display_name}</strong><span>@{profile.handle}</span><small>{label}</small>
    </div>
    <Link className="community-small-link" href={"/app/creator/community/friends/" + encodeURIComponent(profile.profile_id)}>
      View<span className="visually-hidden"> {profile.display_name}</span>
    </Link>
    {profile.friendship_state === "none" && <button className="community-primary community-compact"
      type="button" disabled={disabled} onClick={onSend}>Add friend</button>}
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
    <Link className="community-small-link" href={route}>Profile<span className="visually-hidden"> for {row.display_name}</span></Link>
    {bucket === "friends" && <Link className="community-small-link"
      href={route + "/messages"}>Message<span className="visually-hidden"> {row.display_name}</span></Link>}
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
    {bucket === "sent" && <button className="community-secondary community-compact"
      type="button" disabled={disabled} onClick={() => {
        if (window.confirm("Cancel this friend request?")) void onAction({
          operation: "transition", connectionId: row.connection_id,
          action: "cancel", expectedVersion: row.version,
        }, "Friend request canceled.");
      }}>Cancel request</button>}
    {bucket === "friends" && <details className="community-person__more">
      <summary>More</summary>
      <div className="community-person__menu">
        <p>Shared analytics are not available yet. Messages stay private to accepted friends.</p>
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
      <small>Reports are private. The moderation review queue is not connected yet.</small>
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

export function CreatorFriendProfileActions({ profile, sharing }: {
  profile: CreatorFriendProfileDetail;
  sharing: CreatorFriendAnalyticsSharing | null;
}) {
  const router = useRouter();
  const session = useMemo(() => new CreatorFriendActionSession(createBrowserSupabaseClient()), []);
  const [busy, setBusy] = useState(false);
  const [retryPending, setRetryPending] = useState(false);
  const [pendingCommand, setPendingCommand] = useState<CreatorFriendCommand | null>(null);
  const [message, setMessage] = useState("");

  async function act(command: CreatorFriendCommand, success: string): Promise<boolean> {
    if (busy || retryPending) return false;
    setBusy(true);
    setPendingCommand(command);
    setMessage("");
    try {
      const result = await session.run(command);
      setPendingCommand(null);
      setMessage(command.operation === "report" && result.reportId
        ? success + " Reference " + result.reportId + "."
        : success);
      router.refresh();
      return true;
    } catch (error) {
      const uncertain = session.hasPendingResult;
      setRetryPending(uncertain);
      if (!uncertain) setPendingCommand(null);
      setMessage(creatorActionFailure(error, uncertain, command));
      return false;
    } finally {
      setBusy(false);
    }
  }

  async function retry() {
    if (busy || !retryPending) return;
    setBusy(true);
    try {
      const result = await session.retryPending();
      setRetryPending(false);
      setPendingCommand(null);
      setMessage(pendingCommand?.operation === "report" && result.reportId
        ? "Your private report was recorded. Reference " + result.reportId + "."
        : "The action was confirmed.");
      router.refresh();
    } catch (error) {
      const uncertain = session.hasPendingResult;
      setRetryPending(uncertain);
      if (!uncertain) setPendingCommand(null);
      setMessage(creatorActionFailure(error, uncertain, pendingCommand ?? undefined));
    } finally {
      setBusy(false);
    }
  }

  const disabled = busy || retryPending;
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
              ? "Sharing permission is on. Verified analytics are not connected yet, so no metrics are shown."
              : "Sharing is off by default. Verified analytics are not connected yet."}
          </p>
          <p className="community-analytics-share__recipient" role="status">
            {sharing.shared_with_me
              ? `${profile.display_name} has chosen to share analytics with you. Verified metrics are not connected yet.`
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
    {message && <div className="community-alert" role="status">
      <p>{message}</p>
      {retryPending && <button type="button" disabled={busy} onClick={() => void retry()}>
        {busy ? "Checking…" : "Retry same action"}</button>}
      {!retryPending && <button type="button" onClick={() => router.refresh()}>Reload profile</button>}
    </div>}
  </div>;
}
