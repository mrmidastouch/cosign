"use client";

import { useEffect, useMemo, useRef, useState, type FormEvent } from "react";
import type { SupabaseClient } from "@supabase/supabase-js";
import type { Database } from "@/lib/supabase/database.types";
import {
  CreatorCircleActionSession, getCreatorCircleAccess, getCreatorCircleRoom,
  listCreatorCircleChannels, listCreatorCircleInvitations, listCreatorCircleMembers,
  listCreatorCircleMessages, listCreatorCircles, type CircleFocus,
  type CreatorCircle, type CreatorCircleAccess, type CreatorCircleChannel,
  type CreatorCircleInvite, type CreatorCircleMember, type CreatorCircleMessage,
  type CreatorCircleResult, type CreatorCircleRoom, type CreatorCircleCommand,
} from "@/lib/supabase/creator-circles";
import { searchCreatorsForFriends } from "@/lib/supabase/creator-friends";
import { circleInvitationTargetStatus } from "@/lib/circle-invitation-target";

type Props = { client: SupabaseClient<Database>; initialInvitationId?: string | null };
type LoadState = "loading" | "ready" | "error";
const focusLabels: Record<CircleFocus, string> = {
  shop: "Shop", ugc: "UGC", meta: "Meta", all: "All creator work", other: "Other",
};
const focusColors = ["violet", "blue", "gold", "rose", "green"];

function circleError(error: unknown, uncertain: boolean): string {
  if (uncertain) return "We couldn’t confirm that action yet. Retry the same action to check its result.";
  const code = typeof error === "object" && error !== null && "code" in error
    ? String(error.code) : "";
  if (code === "55000") return "Circle features are waiting for rank setup on this environment.";
  if (code === "42501") return "That action is not available for your rank or Circle membership.";
  if (code === "54000") return "This Circle reached a safety or activity limit. Try again later.";
  if (code === "23505") return "That Circle action conflicts with an existing item.";
  return "The Circle service could not confirm this request. Check your connection and refresh.";
}
function labelForChannel(kind: string, name: string): string {
  if (kind === "main") return "Main chat";
  if (kind === "announcements") return "Announcements";
  return name;
}
function focusLabel(focus: CircleFocus, other: string | null): string {
  return focus === "other" && other ? other : focusLabels[focus];
}

function ProgressCard({ access }: { access: CreatorCircleAccess }) {
  const percentage = access.milestones_total > 0
    ? Math.round(access.milestones_completed / access.milestones_total * 100) : 0;
  return <section className="circle-access" aria-labelledby="circle-access-title">
    <div className="circle-access__heading">
      <div><p className="role-desk__eyebrow">Your circle access</p>
        <h2 id="circle-access-title">Grow with other Creators</h2></div>
      <strong>{access.milestones_completed}/{access.milestones_total || "—"} milestones</strong>
    </div>
    <div className="circle-access__track" role="progressbar"
      aria-label="Creator rank milestones completed"
      aria-valuemin={0} aria-valuemax={Math.max(access.milestones_total, 1)}
      aria-valuenow={access.milestones_completed}>
      <span style={{ width: percentage + "%" }}/>
    </div>
    <p>Join at 25% of configured rank milestones. Create a Circle at 50%.</p>
    {!access.configuration_available && <p className="circle-access__note" role="status">
      Rank milestones have not been configured here yet, so Circle access is not available.
    </p>}
    {access.configuration_available && <div className="circle-access__gates">
      <span className={access.join_unlocked ? "is-unlocked" : ""}>
        {access.join_unlocked ? "Join unlocked" : "Join at 25%"}
      </span>
      <span className={access.create_unlocked ? "is-unlocked" : ""}>
        {access.create_unlocked ? "Create unlocked" : "Create at 50%"}
      </span>
    </div>}
  </section>;
}

export function CreatorCirclesPanel({ client, initialInvitationId = null }: Props) {
  const actions = useMemo(() => new CreatorCircleActionSession(client), [client]);
  const [access, setAccess] = useState<CreatorCircleAccess | null>(null);
  const [circles, setCircles] = useState<CreatorCircle[]>([]);
  const [invites, setInvites] = useState<CreatorCircleInvite[]>([]);
  const [loadState, setLoadState] = useState<LoadState>("loading");
  const [reload, setReload] = useState(0);
  const [selectedCircleId, setSelectedCircleId] = useState<string | null>(null);
  const [roomState, setRoomState] = useState<LoadState>("loading");
  const [room, setRoom] = useState<CreatorCircleRoom | null>(null);
  const [channels, setChannels] = useState<CreatorCircleChannel[]>([]);
  const [members, setMembers] = useState<CreatorCircleMember[]>([]);
  const [selectedChannelId, setSelectedChannelId] = useState<string | null>(null);
  const [messages, setMessages] = useState<CreatorCircleMessage[]>([]);
  const [messageCursor, setMessageCursor] = useState<{
    sentAt: string; messageId: string;
  } | null>(null);
  const [messageState, setMessageState] = useState<LoadState>("loading");
  const [loadingOlder, setLoadingOlder] = useState(false);
  const [olderMessagesError, setOlderMessagesError] = useState(false);
  const [notice, setNotice] = useState("");
  const [busy, setBusy] = useState(false);
  const [retryPending, setRetryPending] = useState(false);
  const [createOpen, setCreateOpen] = useState(false);
  const [channelName, setChannelName] = useState("");
  const [inviteHandle, setInviteHandle] = useState("");
  const [inviteSearching, setInviteSearching] = useState(false);
  const [inviteMessage, setInviteMessage] = useState("");
  const [messageDraft, setMessageDraft] = useState("");
  const [pendingCommand, setPendingCommand] = useState<CreatorCircleCommand | null>(null);
  const pendingSuccess = useRef<{ message: string; callback?: (result: CreatorCircleResult) => void } | null>(null);
  const invitationTarget = circleInvitationTargetStatus({
    invitationId: initialInvitationId,
    communityReady: true,
    circlesReady: true,
    loadState,
    invitationIds: invites.map((invite) => invite.invitation_id),
  });

  useEffect(() => {
    let active = true;
    setLoadState("loading");
    Promise.all([
      getCreatorCircleAccess(client), listCreatorCircles(client), listCreatorCircleInvitations(client),
    ]).then(([nextAccess, nextCircles, nextInvites]) => {
      if (!active) return;
      setAccess(nextAccess); setCircles(nextCircles); setInvites(nextInvites); setLoadState("ready");
    }).catch(() => { if (active) setLoadState("error"); });
    return () => { active = false; };
  }, [client, reload]);

  useEffect(() => {
    if (invitationTarget !== "available" || !initialInvitationId) return;
    const target = document.getElementById(`circle-invitation-${initialInvitationId}`);
    if (!target) return;
    target.focus({ preventScroll: true });
    target.scrollIntoView({
      block: "center",
      behavior: window.matchMedia("(prefers-reduced-motion: reduce)").matches
        ? "auto" : "smooth",
    });
  }, [initialInvitationId, invitationTarget]);

  useEffect(() => {
    if (!selectedCircleId) {
      setRoom(null); setChannels([]); setMembers([]); setSelectedChannelId(null);
      setRoomState("loading"); return;
    }
    let active = true;
    setRoomState("loading");
    Promise.all([
      getCreatorCircleRoom(client, selectedCircleId),
      listCreatorCircleChannels(client, selectedCircleId),
      listCreatorCircleMembers(client, selectedCircleId),
    ]).then(([nextRoom, nextChannels, nextMembers]) => {
      if (!active) return;
      setRoom(nextRoom); setChannels(nextChannels); setMembers(nextMembers);
      const main = nextChannels.find((item) => item.kind === "main" && item.state === "active")
        ?? nextChannels.find((item) => item.state === "active");
      setSelectedChannelId(main?.channel_id ?? null);
      setRoomState("ready");
    }).catch(() => { if (active) setRoomState("error"); });
    return () => { active = false; };
  }, [client, selectedCircleId, reload]);

  useEffect(() => {
    if (!selectedCircleId || !selectedChannelId) {
      setMessages([]); setMessageCursor(null); setMessageState("ready"); return;
    }
    let active = true;
    setMessageState("loading");
    setOlderMessagesError(false);
    listCreatorCircleMessages(client, selectedCircleId, selectedChannelId)
      .then((page) => { if (active) {
        setMessages([...page.messages].reverse()); setMessageCursor(page.nextCursor);
        setMessageState("ready");
      } })
      .catch(() => { if (active) setMessageState("error"); });
    return () => { active = false; };
  }, [client, selectedCircleId, selectedChannelId, reload]);

  async function loadOlderMessages() {
    if (!selectedCircleId || !selectedChannelId || !messageCursor || loadingOlder) return;
    setLoadingOlder(true); setOlderMessagesError(false);
    try {
      const page = await listCreatorCircleMessages(
        client, selectedCircleId, selectedChannelId, messageCursor,
      );
      setMessages((current) => [...page.messages].reverse().concat(current));
      setMessageCursor(page.nextCursor);
    } catch {
      setOlderMessagesError(true);
    } finally { setLoadingOlder(false); }
  }

  function finishAction(result: CreatorCircleResult) {
    setRetryPending(false); setPendingCommand(null);
    setNotice(pendingSuccess.current?.message ?? "The Circle action was confirmed.");
    const callback = pendingSuccess.current?.callback;
    pendingSuccess.current = null;
    setReload((value) => value + 1);
    callback?.(result);
  }

  async function runAction(
    command: CreatorCircleCommand, success: string,
    callback?: (result: CreatorCircleResult) => void,
  ): Promise<boolean> {
    if (busy || retryPending) return false;
    setBusy(true); setPendingCommand(command); setNotice("");
    pendingSuccess.current = { message: success, callback };
    try {
      finishAction(await actions.run(command));
      return true;
    } catch (error) {
      const uncertain = actions.hasPendingResult;
      setRetryPending(uncertain);
      if (!uncertain) { setPendingCommand(null); pendingSuccess.current = null; }
      setNotice(circleError(error, uncertain));
      return false;
    } finally { setBusy(false); }
  }

  async function retryAction() {
    if (busy || !retryPending) return;
    setBusy(true);
    try { finishAction(await actions.retryPending()); }
    catch (error) {
      const uncertain = actions.hasPendingResult;
      setRetryPending(uncertain);
      if (!uncertain) { setPendingCommand(null); pendingSuccess.current = null; }
      setNotice(circleError(error, uncertain));
    } finally { setBusy(false); }
  }

  async function inviteFriend(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (!room || !selectedCircleId || inviteSearching || busy || retryPending) return;
    setInviteSearching(true); setInviteMessage("");
    try {
      const results = await searchCreatorsForFriends(client, inviteHandle);
      const friend = results[0];
      if (!friend || friend.friendship_state !== "friends") {
        setInviteMessage("Circle invitations go to accepted Cosign friends. Connect in Friends first.");
        return;
      }
      if (await runAction({ operation: "invite", circleId: selectedCircleId,
        profileId: friend.profile_id }, "Invitation sent to @" + friend.handle + ".")) {
        setInviteHandle("");
      }
    } catch (error) {
      setInviteMessage(error instanceof Error && error.message.includes("complete Cosign username")
        ? error.message : "That Creator could not be checked. Try again.");
    } finally { setInviteSearching(false); }
  }

  const selectedCircle = circles.find((circle) => circle.circle_id === selectedCircleId) ?? null;
  const role = selectedCircle?.my_role ?? null;
  const canManage = role === "owner" || role === "moderator";
  const selectedChannel = channels.find((channel) => channel.channel_id === selectedChannelId) ?? null;
  const visibleChannels = channels.filter((channel) => channel.state === "active" || canManage);
  const canPost = room?.state === "active" && selectedChannel?.state === "active"
    && (selectedChannel?.kind !== "announcements" || canManage);

  if (loadState === "loading" || !access) return <section className="community-section" aria-label="Creator Circles">
    <p className="community-empty" role="status">Loading your Circle access…</p>
  </section>;
  if (loadState === "error") return <section className="community-section" aria-label="Creator Circles">
    <div className="community-alert" role="alert"><p>Circle access and invitations could not load.</p>
      <button type="button" onClick={() => setReload((value) => value + 1)}>Try again</button></div>
  </section>;

  async function sendMessage(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (!selectedCircleId || !selectedChannelId || !messageDraft.trim() || !canPost) return;
    const sent = await runAction({ operation: "send_message", circleId: selectedCircleId,
      channelId: selectedChannelId, body: messageDraft.trim() }, "Message sent.");
    if (sent) setMessageDraft("");
  }

  if (selectedCircleId) {
    if (roomState === "loading" || !room) return <section className="community-section" aria-label="Circle room">
      <button className="circle-back" type="button" onClick={() => setSelectedCircleId(null)}>← All circles</button>
      <p className="community-empty" role="status">Loading Circle room…</p>
    </section>;
    if (roomState === "error") return <section className="community-section" aria-label="Circle room">
      <button className="circle-back" type="button" onClick={() => setSelectedCircleId(null)}>← All circles</button>
      <div className="community-alert" role="alert"><p>This Circle room could not load.</p>
        <button type="button" onClick={() => setReload((value) => value + 1)}>Try again</button></div>
    </section>;
    return <section className="community-section circle-room" aria-labelledby="circle-room-title">
      <button className="circle-back" type="button" onClick={() => setSelectedCircleId(null)}>← All circles</button>
      <header className="circle-room__header">
        <span className={"circle-mark circle-mark--" + focusColors[room.name.length % focusColors.length]}
          aria-hidden="true">{room.name.trim().slice(0, 1).toUpperCase()}</span>
        <div><h2 id="circle-room-title">{room.name}</h2>
          <p>{focusLabel(room.focus, room.other_focus)} · {room.member_count} members ·
            {" "}{room.visibility === "private" ? "Private" : "Public"}</p>
          <small>{room.purpose}</small></div>
      </header>
      {room.state === "closed" && <p className="circle-closed" role="status">
        This Circle is closed. You can read its history, but no one can post.
      </p>}
      {notice && <div className="community-alert" role={retryPending ? "alert" : "status"}>
        <p>{notice}</p>
        {retryPending && <button type="button" disabled={busy} onClick={() => void retryAction()}>
          {busy ? "Checking…" : "Retry same action"}</button>}
        <button type="button" disabled={busy} onClick={() => setReload((value) => value + 1)}>Refresh</button>
      </div>}
      <div className="circle-room__grid">
        <div className="circle-room__conversation">
          <div className="circle-channel-tabs" role="tablist" aria-label="Circle channels">
            {visibleChannels.map((channel) =>
              <button key={channel.channel_id} id={"circle-channel-" + channel.channel_id}
                type="button" role="tab"
                aria-selected={selectedChannelId === channel.channel_id}
                tabIndex={selectedChannelId === channel.channel_id ? 0 : -1}
                aria-controls="circle-message-panel"
                onClick={() => setSelectedChannelId(channel.channel_id)}
                onKeyDown={(event) => {
                  const current = visibleChannels.findIndex((item) => item.channel_id === channel.channel_id);
                  const next = event.key === "ArrowRight" ? (current + 1) % visibleChannels.length
                    : event.key === "ArrowLeft" ? (current + visibleChannels.length - 1) % visibleChannels.length
                      : event.key === "Home" ? 0
                        : event.key === "End" ? visibleChannels.length - 1 : -1;
                  if (next < 0) return;
                  event.preventDefault();
                  const nextId = visibleChannels[next]?.channel_id;
                  if (nextId) {
                    setSelectedChannelId(nextId);
                    document.getElementById("circle-channel-" + nextId)?.focus();
                  }
                }}>
                {labelForChannel(channel.kind, channel.name)}
              </button>)}
          </div>
          <div id="circle-message-panel" role="tabpanel" tabIndex={0}
            aria-labelledby={selectedChannelId ? "circle-channel-" + selectedChannelId : undefined}>
            {messageState === "loading" && <p className="community-empty" role="status">Loading messages…</p>}
            {messageState === "error" && <div className="community-alert" role="alert">
              <p>Messages could not load.</p>
              <button type="button" onClick={() => setReload((value) => value + 1)}>Try again</button>
            </div>}
            {messageState === "ready" && messages.length === 0 && <p className="community-empty">
              <strong>This section is ready.</strong> Start a useful conversation with the Circle.
            </p>}
            {messageCursor && <button className="circle-load-older" type="button"
              disabled={loadingOlder} onClick={() => void loadOlderMessages()}>
              {loadingOlder ? "Loading older messages…" : olderMessagesError
                ? "Try loading older messages" : "Load older messages"}
            </button>}
            {messages.length > 0 && <ol className="circle-messages">
              {messages.map((message) => <li className="circle-message" key={message.message_id}>
                <div className="circle-message__identity">
                  <strong>{message.display_name}</strong><span>@{message.handle}</span>
                </div>
                <p>{message.body}</p>
                <time dateTime={message.sent_at}>{new Date(message.sent_at).toLocaleString()}</time>
                {!message.is_redacted && <details className="circle-message__actions">
                  <summary>Message actions</summary>
                  <div>
                    <details className="community-report">
                      <summary>Report message</summary>
                      <CircleReportForm busy={busy || retryPending} onSubmit={(category, details, onComplete) =>
                        runAction({
                          operation: "report", circleId: room.circle_id, profileId: null,
                          messageId: message.message_id, category, details,
                        }, "Your private report was sent to the safety review queue.", onComplete)}/>
                    </details>
                    {canManage && <button className="community-destructive" type="button"
                      disabled={busy || retryPending}
                      onClick={() => {
                        if (window.confirm("Remove this message from the Circle?")) {
                          void runAction({ operation: "redact_message", circleId: room.circle_id,
                            messageId: message.message_id, reason: "circle_moderation" },
                          "Message removed.");
                        }
                      }}>Remove message</button>}
                  </div>
                </details>}
              </li>)}
            </ol>}
          </div>
          {canManage && room.state === "active" && <details className="circle-add-channel">
            <summary>Add channel</summary>
            <form onSubmit={(event) => {
              event.preventDefault();
              void runAction({ operation: "create_channel", circleId: room.circle_id,
                name: channelName.trim() }, "Channel created.", () => setChannelName(""));
            }}>
              <label htmlFor="circle-channel-name">Channel name</label>
              <input id="circle-channel-name" required minLength={2} maxLength={32}
                value={channelName} onChange={(event) => setChannelName(event.target.value)}/>
              <button className="community-secondary" type="submit" disabled={busy || retryPending}>
                Create channel</button>
            </form>
          </details>}
          {canManage && selectedChannel?.kind === "custom" && selectedChannel.state === "active"
            && <button className="community-secondary circle-archive-channel" type="button"
              disabled={busy || retryPending} onClick={() => void runAction({
                operation: "archive_channel", circleId: room.circle_id,
                channelId: selectedChannel.channel_id,
              }, "Channel archived.")}>Archive channel</button>}
          {canPost && <form className="circle-composer" onSubmit={(event) => void sendMessage(event)}>
            <label htmlFor="circle-message-draft">
              Message {selectedChannel ? "in " + labelForChannel(selectedChannel.kind, selectedChannel.name) : ""}
            </label>
            <div><input id="circle-message-draft" type="text" maxLength={1200}
              value={messageDraft} onChange={(event) => setMessageDraft(event.target.value)}
              disabled={busy || retryPending} placeholder="Write a message…"/>
              <button className="community-primary" type="submit"
                disabled={busy || retryPending || !messageDraft.trim()}>
                {busy && pendingCommand?.operation === "send_message" ? "Sending…" : "Send"}
              </button></div>
            <small>Keep messages respectful. Limit 1,200 characters.</small>
          </form>}
        </div>
        <aside className="circle-room__people" aria-labelledby="circle-members-title">
          <div className="circle-room__people-heading">
            <h3 id="circle-members-title">Members</h3><span>{room.member_count}</span>
          </div>
          <ul className="circle-members">
            {members.map((member) => <li key={member.profile_id}>
              <span className="circle-members__identity">
                <strong>{member.display_name}</strong><small>@{member.handle}</small></span>
              <span className="circle-role">{member.role}</span>
              {role === "owner" && member.role !== "owner" && room.state === "active"
                && <div className="circle-member-actions">
                  <button type="button" disabled={busy || retryPending} onClick={() => void runAction({
                    operation: "moderator", circleId: room.circle_id, profileId: member.profile_id,
                    makeModerator: member.role !== "moderator",
                  }, member.role === "moderator" ? "Moderator access removed." : "Moderator added.")}>
                    {member.role === "moderator" ? "Remove moderator" : "Make moderator"}
                  </button>
                  <button type="button" disabled={busy || retryPending} onClick={() => {
                    if (window.confirm("Transfer ownership of " + room.name + " to @" + member.handle + "?")) {
                      void runAction({ operation: "transfer_owner", circleId: room.circle_id,
                        profileId: member.profile_id }, "Circle ownership transferred.");
                    }
                  }}>Make owner</button>
                  <button className="community-destructive" type="button" disabled={busy || retryPending}
                    onClick={() => void runAction({
                      operation: "remove_member", circleId: room.circle_id, profileId: member.profile_id,
                    }, "Member removed from this Circle.")}>Remove member</button>
                </div>}
              {role === "moderator" && member.role === "member" && room.state === "active"
                && <button className="community-destructive" type="button" disabled={busy || retryPending}
                  onClick={() => void runAction({
                    operation: "remove_member", circleId: room.circle_id, profileId: member.profile_id,
                  }, "Member removed from this Circle.")}>Remove member</button>}
              <details className="community-report circle-member-report">
                <summary>Report member</summary>
                <CircleReportForm busy={busy || retryPending} onSubmit={(category, details, onComplete) =>
                  runAction({ operation: "report", circleId: room.circle_id,
                    profileId: member.profile_id, messageId: null, category, details },
                  "Your private report was sent to the safety review queue.", onComplete)}/>
              </details>
            </li>)}
          </ul>
          {canManage && room.state === "active" && <form className="circle-invite-form"
            onSubmit={(event) => void inviteFriend(event)}>
            <label htmlFor="circle-invite-handle">Invite an accepted friend</label>
            <div><input id="circle-invite-handle" type="text" maxLength={81}
              value={inviteHandle} onChange={(event) => setInviteHandle(event.target.value)}
              placeholder="@username" autoComplete="off"/>
              <button className="community-secondary" type="submit"
                disabled={inviteSearching || busy || retryPending}>
                {inviteSearching ? "Checking…" : "Invite"}</button></div>
            <small>Invitations go only to your accepted Cosign friends.</small>
            {inviteMessage && <p role="status">{inviteMessage}</p>}
          </form>}
          {role === "owner" && room.state === "active" && <button className="community-destructive circle-close"
            type="button" disabled={busy || retryPending}
            onClick={() => {
              if (window.confirm("Close " + room.name + "? Members can read history, but no one can post.")) {
                void runAction({ operation: "close", circleId: room.circle_id },
                  "Circle closed.", () => setSelectedCircleId(null));
              }
            }}>Close circle</button>}
          {role && role !== "owner" && room.state === "active" && <button className="community-secondary circle-close"
            type="button" disabled={busy || retryPending}
            onClick={() => {
              if (window.confirm("Leave " + room.name + "? You will need to meet the access rule to rejoin.")) {
                void runAction({ operation: "leave", circleId: room.circle_id },
                  "You left the Circle.", () => setSelectedCircleId(null));
              }
            }}>Leave circle</button>}
        </aside>
      </div>
    </section>;
  }

  return <section className="community-section creator-circles" aria-labelledby="creator-circles-heading">
    <div className="role-desk__section-title creator-circles__heading">
      <div><p className="role-desk__eyebrow">Creator to Creator</p>
        <h2 id="creator-circles-heading">Creator circles</h2></div>
      {access.create_unlocked && <button className="community-primary" type="button"
        onClick={() => setCreateOpen(true)}>Create a circle</button>}
    </div>
    <p className="community-copy">
      Small communities for sharing useful ideas, support, and progress with other Creators.
    </p>
    <ProgressCard access={access}/>
    {notice && <div className="community-alert" role={retryPending ? "alert" : "status"}>
      <p>{notice}</p>
      {retryPending && <button type="button" disabled={busy} onClick={() => void retryAction()}>
        {busy ? "Checking…" : "Retry same action"}</button>}
      <button type="button" disabled={busy} onClick={() => setReload((value) => value + 1)}>Refresh</button>
    </div>}
    {invitationTarget === "unavailable" && <p className="community-empty" role="status">
      <strong>This invitation isn’t available right now.</strong>
      It may have changed since you opened it. Check your current invitations below.
    </p>}
    {invites.length > 0 && <section className="circle-invitations" aria-labelledby="circle-invites-heading">
      <h3 id="circle-invites-heading">Invitations for you</h3>
      <ul className="circle-card-list">
        {invites.map((invite) => <li key={invite.invitation_id}
          id={`circle-invitation-${invite.invitation_id}`} tabIndex={-1}
          aria-labelledby={`circle-invitation-name-${invite.invitation_id}`}
          className={`circle-card${initialInvitationId === invite.invitation_id
            ? " circle-card--notification-target" : ""}`}>
          <span className="circle-mark circle-mark--violet" aria-hidden="true">
            {invite.circle_name.slice(0, 1).toUpperCase()}</span>
          <div className="circle-card__body"><h4 id={`circle-invitation-name-${invite.invitation_id}`}>{invite.circle_name}</h4>
            <p>{focusLabel(invite.focus, null)} · invited by @{invite.inviter_handle}</p>
            <small>{invite.purpose}</small></div>
          <div className="circle-card__actions">
            <button className="community-primary" type="button" disabled={busy || retryPending}
              onClick={() => void runAction({ operation: "respond_invite",
                invitationId: invite.invitation_id, action: "accept" }, "You joined the Circle.",
                (result) => { if (result.circleId) setSelectedCircleId(result.circleId); })}>Accept</button>
            <button className="community-secondary" type="button" disabled={busy || retryPending}
              onClick={() => void runAction({ operation: "respond_invite",
                invitationId: invite.invitation_id, action: "decline" }, "Invitation declined.")}>Decline</button>
          </div>
        </li>)}
      </ul>
    </section>}
    {circles.length === 0 && <p className="community-empty">
      <strong>No circles to show yet.</strong>
      Public circles appear here. A private Circle appears after its owner invites you.
    </p>}
    {circles.length > 0 && <ul className="circle-card-list">
      {circles.map((circle, index) => <li className="circle-card" key={circle.circle_id}>
        <span className={"circle-mark circle-mark--" + focusColors[index % focusColors.length]}
          aria-hidden="true">{circle.name.trim().slice(0, 1).toUpperCase()}</span>
        <div className="circle-card__body">
          <h3>{circle.name}</h3>
          <p>{focusLabel(circle.focus, circle.other_focus)} · {circle.visibility === "private" ? "Private" : "Public"}</p>
          <small>{circle.purpose}</small>
          <span className="circle-card__meta">{circle.member_count} members
            {circle.my_role ? " · " + circle.my_role : ""}
            {circle.my_state === "invited" ? " · Invitation pending" : ""}
          </span>
        </div>
        <div className="circle-card__actions">
          {circle.my_state === "member"
            ? <button className="community-primary" type="button"
              onClick={() => setSelectedCircleId(circle.circle_id)}>Open circle</button>
            : circle.my_state === "invited"
              ? <button className="community-secondary" type="button" disabled>Invitation pending</button>
              : circle.can_join
                ? <button className="community-primary" type="button" disabled={busy || retryPending}
                  onClick={() => void runAction({ operation: "join", circleId: circle.circle_id },
                    "You joined the Circle.",
                    (result) => { if (result.circleId) setSelectedCircleId(result.circleId); })}>Join circle</button>
                : circle.visibility === "public"
                  ? <span className="circle-card__locked">Unlock at 25%</span>
                  : null}
        </div>
      </li>)}
    </ul>}
    <details className="circle-safety-note">
      <summary>Safety and privacy</summary>
      <p>Private circles are invitation-only. Invitations require an accepted, unblocked friendship.
        Circle messages stay inside their Circle. You can report a member or message for staff review.
        Push delivery is not connected.</p>
    </details>
    {createOpen && access.create_unlocked && <CircleCreateDialog
      busy={busy || retryPending}
      onClose={() => setCreateOpen(false)}
      onSubmit={(command) => void runAction(command, "Circle created.",
        (result) => { setCreateOpen(false); if (result.circleId) setSelectedCircleId(result.circleId); })}
    />}
  </section>;
}

function CircleCreateDialog({ busy, onClose, onSubmit }: {
  busy: boolean;
  onClose: () => void;
  onSubmit: (command: Extract<CreatorCircleCommand, { operation: "create" }>) => void;
}) {
  const ref = useRef<HTMLDialogElement>(null);
  const [name, setName] = useState("");
  const [focus, setFocus] = useState<CircleFocus>("shop");
  const [otherFocus, setOtherFocus] = useState("");
  const [purpose, setPurpose] = useState("");
  const [visibility, setVisibility] = useState<"public" | "private">("public");
  const [invitePolicy, setInvitePolicy] = useState<"managers_only" | "members">("managers_only");
  useEffect(() => { if (!ref.current?.open) ref.current?.showModal(); }, []);
  return <dialog className="circle-create-dialog" ref={ref}
    aria-labelledby="circle-create-title"
    onCancel={(event) => { event.preventDefault(); if (!busy) ref.current?.close(); }}
    onClose={onClose}>
    <form onSubmit={(event) => {
      event.preventDefault();
      onSubmit({ operation: "create", name: name.trim(), focus,
        otherFocus: focus === "other" ? otherFocus.trim() : null,
        purpose: purpose.trim(), visibility, invitePolicy });
    }}>
      <div className="circle-create-dialog__header">
        <div><p className="role-desk__eyebrow">Creator to Creator</p>
          <h2 id="circle-create-title">Create a circle</h2>
          <p>Start a focused space for Creators to share practical help.</p></div>
        <button className="circle-dialog-close" type="button"
          aria-label="Close create circle dialog" disabled={busy}
          onClick={() => ref.current?.close()}>×</button>
      </div>
      <label>Circle name
        <input required minLength={3} maxLength={48} value={name}
          onChange={(event) => setName(event.target.value)} autoFocus/>
      </label>
      <label>Focus
        <select value={focus} onChange={(event) => setFocus(event.target.value as CircleFocus)}>
          <option value="shop">Shop</option><option value="ugc">UGC</option>
          <option value="meta">Meta</option><option value="all">All creator work</option>
          <option value="other">Other</option>
        </select>
      </label>
      {focus === "other" && <label>Describe the focus
        <input required minLength={2} maxLength={60} value={otherFocus}
          onChange={(event) => setOtherFocus(event.target.value)}/>
      </label>}
      <label>Purpose
        <textarea required maxLength={240} rows={3} value={purpose}
          onChange={(event) => setPurpose(event.target.value)}
          placeholder="What will members learn or do together?"/>
      </label>
      <label>Privacy
        <select value={visibility} onChange={(event) => setVisibility(event.target.value as "public" | "private")}>
          <option value="public">Public — eligible Creators can join</option>
          <option value="private">Private — invitation only</option>
        </select>
      </label>
      <label>Who can invite accepted friends?
        <select value={invitePolicy}
          onChange={(event) => setInvitePolicy(event.target.value as "managers_only" | "members")}>
          <option value="managers_only">Owner and moderators</option>
          <option value="members">Any Circle member</option>
        </select>
      </label>
      <div className="circle-create-preview" aria-live="polite">
        <strong>Preview</strong>
        <span>{name.trim() || "Your circle name"}</span>
        <small>{focusLabel(focus, focus === "other" ? otherFocus.trim() : null)}
          {" · "}{visibility === "private" ? "Private · invitation only" : "Public"}
          {" · "}{invitePolicy === "members" ? "Members can invite friends" : "Managers invite friends"}</small>
        <p>{purpose.trim() || "Your Circle purpose will appear here."}</p>
      </div>
      <div className="circle-create-dialog__actions">
        <button className="community-secondary" type="button" disabled={busy}
          onClick={() => ref.current?.close()}>Cancel</button>
        <button className="community-primary" type="submit" disabled={busy || !name.trim() || !purpose.trim()}>
          {busy ? "Creating…" : "Create circle"}
        </button>
      </div>
    </form>
  </dialog>;
}

function CircleReportForm({ busy, onSubmit }: {
  busy: boolean;
  onSubmit: (category: string, details: string, onComplete: () => void) => Promise<boolean>;
}) {
  const [category, setCategory] = useState("harassment");
  const [details, setDetails] = useState("");
  return <form onSubmit={(event) => {
    event.preventDefault();
    const text = details.trim();
    if (!text) return;
    const clearDetails = () => setDetails("");
    void onSubmit(category, text, clearDetails).then((sent) => {
      if (sent) setDetails("");
    });
  }}>
    <label>Category
      <select value={category} onChange={(event) => setCategory(event.target.value)}>
        <option value="harassment">Harassment</option><option value="spam">Spam</option>
        <option value="impersonation">Impersonation</option>
        <option value="unsafe_content">Unsafe content</option><option value="other">Other</option>
      </select>
    </label>
    <label>What happened?
      <textarea required rows={3} maxLength={1200} value={details}
        onChange={(event) => setDetails(event.target.value)}/>
    </label>
    <small>Only authorized safety reviewers can read your report.</small>
    <button type="submit" disabled={busy || !details.trim()}>Send private report</button>
  </form>;
}
