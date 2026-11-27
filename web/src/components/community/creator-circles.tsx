"use client";

import { useCallback, useEffect, useMemo, useRef, useState, type FormEvent } from "react";
import Link from "next/link";
import type { SupabaseClient } from "@supabase/supabase-js";
import type { Database } from "@/lib/supabase/database.types";
import { CreatorCircleOwnerFence } from "@/lib/creator-circle-owner-fence";
import { readCircleMessageHistory } from "@/lib/circle-message-history";
import { useProductAnalytics } from "@/components/analytics/product-analytics-provider";
import { CreatorCircleNotice } from "./creator-circle-notice";
import { CreatorCircleManagement } from "./creator-circle-management";
import type { CircleInvitePolicy } from "@/lib/supabase/creator-circle-management";
import { runWithOwnerAccess } from "@/lib/supabase/owner-access";
import type { CreatorCircleDestination } from "@/lib/creator-circle-destination";
import {
  CreatorCircleActionSession, getCreatorCircleAccess, getCreatorCircleRoom,
  listCreatorCircleChannels, listCreatorCircleInvitations, listCreatorCircleMembers,
  listCreatorCircleMessages, listCreatorCircles, listJoinedCreatorCircles, searchPublicCreatorCircles,
  validCircleSearch, type CircleFocus, type JoinedCircleCursor, type JoinedCreatorCircle,
  type CreatorCircle, type CreatorCircleAccess, type CreatorCircleChannel,
  type CreatorCircleInvite, type CreatorCircleMember, type CreatorCircleMessage,
  type CreatorCircleMessageCursor, type CreatorCircleMessagePage,
  type CreatorCircleResult, type CreatorCircleRoom, type CreatorCircleCommand,
} from "@/lib/supabase/creator-circles";
import { searchCreatorsForFriends } from "@/lib/supabase/creator-friends";
import { circleInvitationTargetStatus } from "@/lib/circle-invitation-target";

type Props = {
  client: SupabaseClient<Database>; initialInvitationId?: string | null;
  initialDestination?: CreatorCircleDestination | null;
};
type LoadState = "loading" | "ready" | "error";
type PendingCircleMessage = {
  circleId: string;
  channelId: string;
  body: string;
  messageId: string | null;
  status: "sending" | "sent" | "unconfirmed";
};
const focusLabels: Record<CircleFocus, string> = {
  shop: "Shop", ugc: "UGC", meta: "Meta", all: "All creator work", other: "Other",
};
const focusColors = ["violet", "blue", "gold", "rose", "green"];
const memberCountLabel = (count: number) => `${count} ${count === 1 ? "member" : "members"}`;

function isCircleReadDenied(cause: unknown): boolean {
  return typeof cause === "object" && cause !== null && "code" in cause
    && (cause.code === "42501" || cause.code === "28000");
}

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
      <h2 id="circle-access-title">Circle access</h2>
      <strong>{access.configuration_available
        ? `${access.milestones_completed}/${access.milestones_total} milestones` : "Unavailable"}</strong>
    </div>
    {access.configuration_available && <div className="circle-access__track" role="progressbar"
      aria-label="Creator rank milestones completed"
      aria-valuemin={0} aria-valuemax={Math.max(access.milestones_total, 1)}
      aria-valuenow={access.milestones_completed}>
      <span style={{ width: percentage + "%" }}/>
    </div>}
    {!access.configuration_available && <p className="circle-access__note" role="status">
      Rank milestones aren’t configured yet. Circle access is unavailable.
    </p>}
    {access.configuration_available && <div className="circle-access__gates">
      <span className={access.join_unlocked ? "is-unlocked" : ""}>
        {access.join_unlocked ? "Joining unlocked" : "Join at 25%"}
      </span>
      <span className={access.create_unlocked ? "is-unlocked" : ""}>
        {access.create_unlocked ? "Creating unlocked" : "Create at 50%"}
      </span>
    </div>}
  </section>;
}

export function CreatorCirclesPanel({ client, initialInvitationId = null, initialDestination = null }: Props) {
  const productAnalytics = useProductAnalytics();
  const [authOwnerId, setAuthOwnerId] = useState<string | null | undefined>(undefined);
  const ownerFence = useRef(new CreatorCircleOwnerFence());
  const actions = useMemo(() => new CreatorCircleActionSession(client), [client, authOwnerId]);
  const [loadedOwnerId, setLoadedOwnerId] = useState<string | null>(null);
  const [access, setAccess] = useState<CreatorCircleAccess | null>(null);
  const [circles, setCircles] = useState<CreatorCircle[]>([]);
  const [directoryMode, setDirectoryMode] = useState<"discover" | "joined">("discover");
  const [joined, setJoined] = useState<JoinedCreatorCircle[]>([]);
  const [joinedCursor, setJoinedCursor] = useState<JoinedCircleCursor | null>(null);
  const [joinedState, setJoinedState] = useState<LoadState | "page-error">("loading");
  const joinedRead = useRef(0);
  const [searchInput, setSearchInput] = useState("");
  const [searchQuery, setSearchQuery] = useState("");
  const [searchRun, setSearchRun] = useState(0);
  const searchField = useRef<HTMLInputElement>(null);
  const [searchResult, setSearchResult] = useState<{ query: string; items: CreatorCircle[] | null } | null>(null);
  const [invites, setInvites] = useState<CreatorCircleInvite[]>([]);
  const [loadState, setLoadState] = useState<LoadState>("loading");
  const [reload, setReload] = useState(0);
  const [selectedCircleId, setSelectedCircleId] = useState<string | null>(null);
  const selectedCircleRef = useRef(selectedCircleId);
  selectedCircleRef.current = selectedCircleId;
  const openedDestination = useRef(false);
  const [decidedNoticeId, setDecidedNoticeId] = useState<string | null>(null);
  const [roomState, setRoomState] = useState<LoadState | "unavailable">("loading");
  const roomUnavailable = roomState === "unavailable";
  const roomAccessGeneration = useRef(0);
  const [room, setRoom] = useState<CreatorCircleRoom | null>(null);
  const [channels, setChannels] = useState<CreatorCircleChannel[]>([]);
  const [members, setMembers] = useState<CreatorCircleMember[]>([]);
  const [selectedChannelId, setSelectedChannelId] = useState<string | null>(null);
  const [messages, setMessages] = useState<CreatorCircleMessage[]>([]);
  const [messageCursor, setMessageCursor] = useState<CreatorCircleMessageCursor | null>(null);
  const [messageState, setMessageState] = useState<LoadState>("loading");
  const [loadingOlder, setLoadingOlder] = useState(false);
  const [olderMessagesError, setOlderMessagesError] = useState(false);
  const [messageRefreshError, setMessageRefreshError] = useState(false);
  const messageGeneration = useRef(0);
  const messageReadSequence = useRef(0);
  const oldestLoadedTime = useRef<number | null>(null);
  const olderRead = useRef<Promise<CreatorCircleMessagePage> | null>(null);
  const [notice, setNotice] = useState("");
  const [noticeIsError, setNoticeIsError] = useState(false);
  const [busy, setBusy] = useState(false);
  const [retryPending, setRetryPending] = useState(false);
  const [createOpen, setCreateOpen] = useState(false);
  const [channelName, setChannelName] = useState("");
  const [inviteHandle, setInviteHandle] = useState("");
  const [inviteSearching, setInviteSearching] = useState(false);
  const [inviteMessage, setInviteMessage] = useState("");
  const [inviteMessageIsError, setInviteMessageIsError] = useState(false);
  const [messageDraft, setMessageDraft] = useState("");
  const [pendingMessage, setPendingMessage] = useState<PendingCircleMessage | null>(null);
  const pendingMessageRef = useRef<PendingCircleMessage | null>(null);
  pendingMessageRef.current = pendingMessage;
  const [pendingCommand, setPendingCommand] = useState<CreatorCircleCommand | null>(null);
  const pendingSuccess = useRef<{ message: string; callback?: (result: CreatorCircleResult) => void } | null>(null);
  const invitationTarget = circleInvitationTargetStatus({
    invitationId: initialInvitationId,
    communityReady: true,
    circlesReady: true,
    loadState,
    invitationIds: invites.map((invite) => invite.invitation_id),
  });
  const messageScope = selectedCircleId && selectedChannelId
    ? `${selectedCircleId.toLowerCase()}:${selectedChannelId.toLowerCase()}` : "";
  const currentMessageScope = useRef(messageScope);
  currentMessageScope.current = messageScope;

  const revokeCircleAccess = useCallback((circleId: string) => {
    // Invalidate earlier pages before clearing the selected room and channel.
    roomAccessGeneration.current += 1;
    messageGeneration.current += 1;
    messageReadSequence.current += 1;
    setRoomState("unavailable");
    setRoom(null);
    setChannels([]); setMembers([]); setSelectedChannelId(null);
    setMessages([]); setMessageCursor(null);
    setMessageDraft(""); setPendingMessage(null);
    setCircles((items) => items.filter((circle) => circle.circle_id !== circleId));
    setJoined((items) => items.filter((circle) => circle.circle_id !== circleId));
    setSearchResult((current) => current?.items
      ? { ...current, items: current.items.filter((circle) => circle.circle_id !== circleId) } : current);
  }, []);

  useEffect(() => {
    const { data: { subscription } } = client.auth.onAuthStateChange((_event, session) => {
      const changed = ownerFence.current.setOwner(session?.user.id ?? null);
      if (!changed) return;
      const nextOwnerId = ownerFence.current.currentOwnerId;
      setAuthOwnerId(nextOwnerId);
      setLoadedOwnerId(null);
      openedDestination.current = false;
      setDecidedNoticeId(null);
      messageGeneration.current += 1;
      messageReadSequence.current += 1;
      setAccess(null); setCircles([]); setInvites([]); setLoadState("loading");
      joinedRead.current += 1;
      setDirectoryMode("discover"); setJoined([]); setJoinedCursor(null); setJoinedState("loading");
      setSearchInput(""); setSearchQuery(""); setSearchResult(null);
      setSelectedCircleId(null); setRoomState("loading"); setRoom(null);
      setChannels([]); setMembers([]); setSelectedChannelId(null);
      setMessages([]); setMessageCursor(null); setMessageState("loading");
      setLoadingOlder(false); setOlderMessagesError(false); setMessageRefreshError(false);
      setMessageDraft(""); setPendingMessage(null);
      setNotice(""); setNoticeIsError(false); setBusy(false); setRetryPending(false);
      setPendingCommand(null); pendingSuccess.current = null;
      setCreateOpen(false); setChannelName(""); setInviteHandle("");
      setInviteSearching(false); setInviteMessage(""); setInviteMessageIsError(false);
    });
    return () => subscription.unsubscribe();
  }, [client]);

  useEffect(() => {
    if (!initialDestination || !authOwnerId || authOwnerId !== loadedOwnerId || openedDestination.current) return;
    openedDestination.current = true;
    setSelectedCircleId(initialDestination.circleId);
  }, [authOwnerId, initialDestination, loadedOwnerId]);

  const refreshLatestMessages = useCallback(async (
    circleId: string, channelId: string, generation: number,
  ) => {
    const scope = `${circleId.toLowerCase()}:${channelId.toLowerCase()}`;
    const sameChannel = () => currentMessageScope.current === scope && messageGeneration.current === generation;
    if (olderRead.current) await olderRead.current.catch(() => undefined);
    if (!sameChannel()) return;
    const request = ++messageReadSequence.current;
    try {
      const page = await readCircleMessageHistory(
        (before) => listCreatorCircleMessages(client, circleId, channelId, before),
        oldestLoadedTime.current,
        () => sameChannel() && messageReadSequence.current === request,
      );
      if (!page || !sameChannel() || messageReadSequence.current !== request) return;
      setMessages([...page.messages].reverse());
      setMessageCursor(page.nextCursor);
      setMessageRefreshError(false);
      setMessageState("ready");
      const echo = pendingMessageRef.current;
      if (echo?.messageId && echo.circleId.toLowerCase() === circleId.toLowerCase()
          && echo.channelId.toLowerCase() === channelId.toLowerCase()
          && page.messages.some((message) => message.message_id === echo.messageId)) {
        setPendingMessage(null);
      }
    } catch (cause) {
      if (!sameChannel()) return;
      if (isCircleReadDenied(cause)) revokeCircleAccess(circleId);
      else if (messageReadSequence.current === request) setMessageRefreshError(true);
    }
  }, [client, revokeCircleAccess]);

  useEffect(() => {
    const echo = pendingMessage;
    if (!echo?.messageId || echo.circleId.toLowerCase() !== selectedCircleId?.toLowerCase()
        || echo.channelId.toLowerCase() !== selectedChannelId?.toLowerCase()) return;
    if (messages.some((message) => message.message_id === echo.messageId)) setPendingMessage(null);
  }, [messages, pendingMessage, selectedCircleId, selectedChannelId]);

  useEffect(() => {
    if (authOwnerId === undefined || authOwnerId === null) return;
    const ownerRead = ownerFence.current.begin();
    if (!ownerRead) return;
    let active = true;
    setLoadState("loading");
    Promise.all([
      getCreatorCircleAccess(client), listCreatorCircles(client), listCreatorCircleInvitations(client),
    ]).then(([nextAccess, nextCircles, nextInvites]) => {
      if (!active || !ownerFence.current.isCurrent(ownerRead)) return;
      setLoadedOwnerId(ownerRead.ownerId);
      setAccess(nextAccess); setCircles(nextCircles); setInvites(nextInvites); setLoadState("ready");
    }).catch(() => {
      if (active && ownerFence.current.isCurrent(ownerRead)) setLoadState("error");
    });
    return () => { active = false; };
  }, [authOwnerId, client, reload]);

  useEffect(() => {
    const owner = ownerFence.current.begin();
    if (!searchQuery || !owner || authOwnerId !== owner.ownerId) return;
    let active = true;
    void runWithOwnerAccess(client, owner.ownerId, (scoped) => searchPublicCreatorCircles(scoped, searchQuery))
      .then((items) => {
        if (active && ownerFence.current.isCurrent(owner)) setSearchResult({ query: searchQuery, items });
      }, () => {
        if (active && ownerFence.current.isCurrent(owner)) setSearchResult({ query: searchQuery, items: null });
      });
    return () => { active = false; };
  }, [authOwnerId, client, reload, searchQuery, searchRun]);

  const loadJoined = useCallback(async (before?: JoinedCircleCursor) => {
    const owner = ownerFence.current.begin();
    if (!owner || authOwnerId !== owner.ownerId) return;
    const read = ++joinedRead.current;
    setJoinedState("loading");
    try {
      const page = await runWithOwnerAccess(client, owner.ownerId, (scoped) => listJoinedCreatorCircles(scoped, before));
      if (read !== joinedRead.current || !ownerFence.current.isCurrent(owner)) return;
      setJoined((items) => before ? [...items, ...page.rows.filter((circle) =>
        !items.some((item) => item.circle_id === circle.circle_id))] : page.rows);
      setJoinedCursor(page.next);
      setJoinedState("ready");
    } catch {
      if (read !== joinedRead.current || !ownerFence.current.isCurrent(owner)) return;
      if (!before) { setJoined([]); setJoinedCursor(null); }
      setJoinedState(before ? "page-error" : "error");
    }
  }, [authOwnerId, client]);

  useEffect(() => {
    if (directoryMode !== "joined") return;
    void loadJoined();
    return () => { joinedRead.current += 1; };
  }, [directoryMode, loadJoined, reload]);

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
    if (roomUnavailable) return;
    if (authOwnerId === undefined || authOwnerId === null || !selectedCircleId) {
      setRoom(null); setChannels([]); setMembers([]); setSelectedChannelId(null);
      setRoomState("loading"); return;
    }
    const ownerRead = ownerFence.current.begin();
    if (!ownerRead) return;
    let active = true;
    const roomAccess = roomAccessGeneration.current;
    setRoomState("loading");
    Promise.all([
      getCreatorCircleRoom(client, selectedCircleId),
      listCreatorCircleChannels(client, selectedCircleId),
      listCreatorCircleMembers(client, selectedCircleId),
    ]).then(([nextRoom, nextChannels, nextMembers]) => {
      if (!active || roomAccessGeneration.current !== roomAccess || !ownerFence.current.isCurrent(ownerRead)) return;
      setRoom(nextRoom); setChannels(nextChannels); setMembers(nextMembers);
      const main = nextChannels.find((item) => item.kind === "main" && item.state === "active")
        ?? nextChannels.find((item) => item.state === "active");
      const notifiedChannel = initialDestination?.circleId === selectedCircleId
        && initialDestination.notice?.kind === "mention" ? initialDestination.notice.channelId : null;
      setSelectedChannelId((current) => nextChannels.find((item) =>
        item.state === "active" && item.channel_id === (current ?? notifiedChannel))?.channel_id ?? main?.channel_id ?? null);
      setRoomState("ready");
    }).catch((cause) => {
      if (!active || roomAccessGeneration.current !== roomAccess || !ownerFence.current.isCurrent(ownerRead)) return;
      if (isCircleReadDenied(cause)) revokeCircleAccess(selectedCircleId);
      else setRoomState("error");
    });
    return () => { active = false; };
  }, [authOwnerId, client, initialDestination, selectedCircleId, reload, revokeCircleAccess, roomUnavailable]);

  useEffect(() => {
    if (!authOwnerId || loadedOwnerId !== authOwnerId || !selectedCircleId || !selectedChannelId) {
      messageGeneration.current += 1;
      setMessages([]); setMessageCursor(null); setMessageState("ready");
      setLoadingOlder(false); setOlderMessagesError(false);
      return;
    }
    const ownerRead = ownerFence.current.begin();
    if (!ownerRead) return;
    let active = true;
    const current = ++messageGeneration.current;
    oldestLoadedTime.current = null;
    olderRead.current = null;
    setMessageState("loading");
    setMessages([]); setMessageCursor(null);
    setLoadingOlder(false);
    setOlderMessagesError(false);
    setMessageRefreshError(false);
    const request = ++messageReadSequence.current;
    listCreatorCircleMessages(client, selectedCircleId, selectedChannelId)
      .then((page) => { if (active && messageGeneration.current === current
          && ownerFence.current.isCurrent(ownerRead)) {
        if (messageReadSequence.current !== request) return;
        setMessages([...page.messages].reverse()); setMessageCursor(page.nextCursor);
        setMessageState("ready");
      } })
      .catch((cause) => {
        if (!active || messageGeneration.current !== current || !ownerFence.current.isCurrent(ownerRead)) return;
        if (isCircleReadDenied(cause)) revokeCircleAccess(selectedCircleId);
        else if (messageReadSequence.current === request) setMessageState("error");
      });
    return () => { active = false; };
  }, [authOwnerId, client, loadedOwnerId, selectedCircleId, selectedChannelId, reload, revokeCircleAccess]);

  useEffect(() => {
    if (!authOwnerId || loadedOwnerId !== authOwnerId || !selectedCircleId || !selectedChannelId) return;
    let active = true;
    let debounceTimer: number | null = null;
    let refreshInFlight = false;
    let refreshAgain = false;
    const circleId = selectedCircleId;
    const channelId = selectedChannelId;
    const generation = messageGeneration.current;
    const refresh = async () => {
      if (!active || document.visibilityState !== "visible") return;
      if (refreshInFlight) { refreshAgain = true; return; }
      refreshInFlight = true;
      try { await refreshLatestMessages(circleId, channelId, generation); }
      finally {
        refreshInFlight = false;
        if (active && refreshAgain) {
          refreshAgain = false;
          scheduleRefresh();
        }
      }
    };
    const scheduleRefresh = () => {
      if (!active || document.visibilityState !== "visible" || debounceTimer !== null) return;
      debounceTimer = window.setTimeout(() => {
        debounceTimer = null;
        void refresh();
      }, 180);
    };
    const topic = `circle:${circleId.toLowerCase()}:channel:${channelId.toLowerCase()}:messages`;
    const realtime = client.channel(topic, { config: { private: true } });
    realtime.on("broadcast", { event: "circle_messages_changed" }, scheduleRefresh);
    realtime.subscribe((status) => {
      if (status === "SUBSCRIBED") scheduleRefresh();
    });
    const onVisibilityChange = () => {
      if (document.visibilityState === "visible") scheduleRefresh();
    };
    const recoveryTimer = window.setInterval(() => {
      if (document.visibilityState === "visible" && document.hasFocus() !== false) {
        scheduleRefresh();
      }
    }, 60000);
    document.addEventListener("visibilitychange", onVisibilityChange);
    window.addEventListener("focus", scheduleRefresh);
    window.addEventListener("pageshow", scheduleRefresh);
    window.addEventListener("online", scheduleRefresh);
    return () => {
      active = false;
      if (debounceTimer !== null) window.clearTimeout(debounceTimer);
      window.clearInterval(recoveryTimer);
      document.removeEventListener("visibilitychange", onVisibilityChange);
      window.removeEventListener("focus", scheduleRefresh);
      window.removeEventListener("pageshow", scheduleRefresh);
      window.removeEventListener("online", scheduleRefresh);
      void client.removeChannel(realtime);
    };
  }, [authOwnerId, client, loadedOwnerId, selectedCircleId, selectedChannelId, reload, refreshLatestMessages]);

  async function loadOlderMessages() {
    if (!authOwnerId || loadedOwnerId !== authOwnerId || !selectedCircleId || !selectedChannelId
        || !messageCursor || loadingOlder || olderRead.current) return;
    const ownerRead = ownerFence.current.begin();
    if (!ownerRead) return;
    const current = messageGeneration.current;
    const circleId = selectedCircleId;
    const channelId = selectedChannelId;
    setLoadingOlder(true); setOlderMessagesError(false);
    messageReadSequence.current += 1;
    const request = listCreatorCircleMessages(client, circleId, channelId, messageCursor);
    olderRead.current = request;
    try {
      const page = await request;
      if (messageGeneration.current !== current || !ownerFence.current.isCurrent(ownerRead)) return;
      setMessages((current) => [...page.messages].reverse().concat(current));
      const oldest = page.messages.at(-1);
      if (oldest) oldestLoadedTime.current = Date.parse(oldest.sent_at);
      setMessageCursor(page.nextCursor);
    } catch (cause) {
      if (messageGeneration.current === current && ownerFence.current.isCurrent(ownerRead)) {
        if (isCircleReadDenied(cause)) revokeCircleAccess(circleId);
        else setOlderMessagesError(true);
      }
    } finally {
      if (olderRead.current === request) olderRead.current = null;
      if (messageGeneration.current === current && ownerFence.current.isCurrent(ownerRead)) {
        setLoadingOlder(false);
      }
    }
  }

  function finishAction(result: CreatorCircleResult) {
    setRetryPending(false); setPendingCommand(null);
    setNoticeIsError(false);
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
    const ownerRead = ownerFence.current.begin();
    if (!ownerRead || loadedOwnerId !== ownerRead.ownerId) return false;
    setBusy(true); setPendingCommand(command); setNotice(""); setNoticeIsError(false);
    pendingSuccess.current = { message: success, callback };
    try {
      const result = await actions.run(command);
      if (!ownerFence.current.isCurrent(ownerRead)) return false;
      finishAction(result);
      return true;
    } catch (error) {
      if (!ownerFence.current.isCurrent(ownerRead)) return false;
      const uncertain = actions.hasPendingResult;
      setRetryPending(uncertain);
      setNoticeIsError(true);
      if (!uncertain) { setPendingCommand(null); pendingSuccess.current = null; }
      setNotice(circleError(error, uncertain));
      return false;
    } finally {
      if (ownerFence.current.isCurrent(ownerRead)) setBusy(false);
    }
  }

  async function retryAction() {
    if (busy || !retryPending) return;
    const ownerRead = ownerFence.current.begin();
    if (!ownerRead || loadedOwnerId !== ownerRead.ownerId) return;
    setBusy(true);
    try {
      const result = await actions.retryPending();
      if (!ownerFence.current.isCurrent(ownerRead)) return;
      finishAction(result);
    }
    catch (error) {
      if (!ownerFence.current.isCurrent(ownerRead)) return;
      const uncertain = actions.hasPendingResult;
      setRetryPending(uncertain);
      setNoticeIsError(true);
      if (!uncertain) { setPendingCommand(null); pendingSuccess.current = null; }
      setNotice(circleError(error, uncertain));
    } finally {
      if (ownerFence.current.isCurrent(ownerRead)) setBusy(false);
    }
  }

  async function inviteFriend(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (!room || !selectedCircleId || inviteSearching || busy || retryPending) return;
    const ownerRead = ownerFence.current.begin();
    if (!ownerRead || loadedOwnerId !== ownerRead.ownerId) return;
    setInviteSearching(true); setInviteMessage(""); setInviteMessageIsError(false);
    try {
      const results = await searchCreatorsForFriends(client, inviteHandle);
      if (!ownerFence.current.isCurrent(ownerRead)) return;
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
      if (!ownerFence.current.isCurrent(ownerRead)) return;
      setInviteMessageIsError(true);
      setInviteMessage(error instanceof Error && error.message.includes("complete Cosign username")
        ? error.message : "That Creator could not be checked. Try again.");
    } finally {
      if (ownerFence.current.isCurrent(ownerRead)) setInviteSearching(false);
    }
  }

  const selectedCircle = circles.find((circle) => circle.circle_id === selectedCircleId)
    ?? joined.find((circle) => circle.circle_id === selectedCircleId)
    ?? searchResult?.items?.find((circle) => circle.circle_id === selectedCircleId) ?? null;
  const activeSearchResult = searchResult?.query === searchQuery ? searchResult : null;
  const directoryCircles = directoryMode === "joined" ? joined : searchQuery ? (activeSearchResult?.items ?? []) : circles;
  const role = selectedCircle?.my_role ?? null;
  const canManage = role === "owner" || role === "moderator";
  function reloadCircleManagement(policy: CircleInvitePolicy, refreshMembers: boolean) {
    const currentId = selectedCircleRef.current;
    const owner = ownerFence.current.begin();
    if (!currentId || !owner || owner.ownerId !== loadedOwnerId) return;
    setRoom((current) => current?.circle_id === currentId ? { ...current, invite_policy: policy } : current);
    if (!refreshMembers) return;
    void runWithOwnerAccess(client, owner.ownerId, (scoped) => Promise.all([
      getCreatorCircleRoom(scoped, currentId),
      listCreatorCircleMembers(scoped, currentId),
    ])).then(([nextRoom, nextMembers]) => {
      if (selectedCircleRef.current !== currentId || !ownerFence.current.isCurrent(owner)) return;
      setRoom(nextRoom);
      setMembers(nextMembers);
    }).catch(() => { /* The next room read refreshes the member count. */ });
  }
  const isPendingJoin = (circleId: string) => busy
    && pendingCommand?.operation === "join" && pendingCommand.circleId === circleId;
  const isPendingInvitationAction = (invitationId: string, action: "accept" | "decline") => busy
    && pendingCommand?.operation === "respond_invite"
    && pendingCommand.invitationId === invitationId && pendingCommand.action === action;
  const canInvite = Boolean(role) && room?.state === "active"
    && (canManage || room.invite_policy === "members");
  const selectedChannel = channels.find((channel) => channel.channel_id === selectedChannelId) ?? null;
  const visiblePendingMessage = pendingMessage
      && pendingMessage.circleId.toLowerCase() === selectedCircleId?.toLowerCase()
      && pendingMessage.channelId.toLowerCase() === selectedChannelId?.toLowerCase()
    ? pendingMessage : null;
  const visibleChannels = channels.filter((channel) => channel.state === "active" || canManage);
  const canPost = room?.state === "active" && selectedChannel?.state === "active"
    && (selectedChannel?.kind !== "announcements" || canManage);

  if (authOwnerId === undefined) return <section className="community-section" aria-label="Creator Circles">
    <p className="community-empty" role="status">Checking your account…</p>
  </section>;
  if (authOwnerId === null) return <section className="community-section" aria-label="Creator Circles">
    <div className="community-empty" role="status">
      <strong>Sign in to view your Circles</strong>
      <Link href="/auth?mode=signin">Sign in</Link>
    </div>
  </section>;
  if (loadState === "error") return <section className="community-section" aria-label="Creator Circles">
    <div className="community-alert" role="alert"><p>Circle access and invitations could not load.</p>
      <button type="button" onClick={() => setReload((value) => value + 1)}>Try again</button></div>
  </section>;
  if (loadState === "loading" || !access || loadedOwnerId !== authOwnerId) return <section className="community-section" aria-label="Creator Circles">
    <p className="community-empty" role="status">Loading Circle access…</p>
  </section>;

  async function sendMessage(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (!authOwnerId || loadedOwnerId !== authOwnerId || !selectedCircleId || !selectedChannelId
        || !messageDraft.trim() || !canPost) return;
    const ownerRead = ownerFence.current.begin();
    if (!ownerRead) return;
    const circleId = selectedCircleId;
    const channelId = selectedChannelId;
    const body = messageDraft.trim();
    setPendingMessage({ circleId, channelId, body, messageId: null, status: "sending" });
    const updateEcho = (messageId: string | null, status: PendingCircleMessage["status"]) => {
      setPendingMessage((current) => current?.circleId === circleId
          && current.channelId === channelId && current.body === body
        ? { ...current, messageId, status } : current);
    };
    const sent = await runAction({ operation: "send_message", circleId,
      channelId, body }, "Message sent.", (result) => {
        updateEcho(result.messageId ?? null, "sent");
        productAnalytics?.track("creator_circle_message_sent");
      });
    if (!ownerFence.current.isCurrent(ownerRead)) return;
    if (sent) setMessageDraft("");
    else if (actions.hasPendingResult) updateEcho(null, "unconfirmed");
    else setPendingMessage((current) => current?.circleId === circleId
        && current.channelId === channelId && current.body === body ? null : current);
  }

  if (selectedCircleId) {
    if (roomUnavailable) return <section className="community-section" aria-label="Circle room">
      <button className="circle-back" type="button" onClick={() => {
        setSelectedCircleId(null);
        setRoomState("loading");
        setReload((value) => value + 1);
      }}>← All circles</button>
      <div className="community-alert" role="alert"><p>This Circle is no longer available.</p></div>
    </section>;
    if (roomState === "error") return <section className="community-section" aria-label="Circle room">
      <button className="circle-back" type="button" onClick={() => setSelectedCircleId(null)}>← All circles</button>
      <div className="community-alert" role="alert"><p>This Circle room could not load.</p>
        <button type="button" onClick={() => setReload((value) => value + 1)}>Try again</button></div>
    </section>;
    if (roomState === "loading" || !room) return <section className="community-section" aria-label="Circle room">
      <button className="circle-back" type="button" onClick={() => setSelectedCircleId(null)}>← All circles</button>
      <p className="community-empty" role="status">Loading Circle room…</p>
    </section>;
    return <section className="community-section circle-room" aria-labelledby="circle-room-title">
      <button className="circle-back" type="button" onClick={() => setSelectedCircleId(null)}>← All circles</button>
      <header className="circle-room__header">
        <span className={"circle-mark circle-mark--" + focusColors[room.name.length % focusColors.length]}
          aria-hidden="true">{room.name.trim().slice(0, 1).toUpperCase()}</span>
        <div><h2 id="circle-room-title">{room.name}</h2>
          <p>{focusLabel(room.focus, room.other_focus)} · {memberCountLabel(room.member_count)} ·
            {" "}{room.visibility === "private" ? "Private" : "Public"}</p>
          <small>{room.purpose}</small></div>
      </header>
      {room.state === "closed" && <p className="circle-closed" role="status">
        This Circle is closed. You can read its history, but no one can post.
      </p>}
      {notice && <div className="community-alert" role={noticeIsError ? "alert" : "status"}>
        <p>{notice}</p>
        {retryPending && <button type="button" disabled={busy} onClick={() => void retryAction()}>
          {busy ? "Checking…" : "Retry same action"}</button>}
        {noticeIsError && <button type="button" disabled={busy}
          onClick={() => setReload((value) => value + 1)}>Refresh</button>}
      </div>}
      {initialDestination?.circleId === room.circle_id && initialDestination.notice
        && authOwnerId && authOwnerId === loadedOwnerId && decidedNoticeId !== initialDestination.notice.id &&
        <CreatorCircleNotice key={`${authOwnerId}:${initialDestination.notice.id}`}
          client={client} ownerId={authOwnerId} circleId={room.circle_id} notice={initialDestination.notice}
          onDecided={(message) => {
            setDecidedNoticeId(initialDestination.notice?.id ?? null);
            setNotice(message); setNoticeIsError(false);
            setReload((value) => value + 1);
          }}/>}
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
            aria-busy={messageState === "loading" || loadingOlder}
            aria-labelledby={selectedChannelId ? "circle-channel-" + selectedChannelId : undefined}>
            {messageState === "loading" && <p className="community-empty" role="status">Loading messages…</p>}
            {messageState === "error" && <div className="community-alert" role="alert">
              <p>Messages could not load.</p>
              <button type="button" onClick={() => setReload((value) => value + 1)}>Try again</button>
            </div>}
            {messageRefreshError && <p className="community-more-error" role="status">
              New messages couldn’t load. <button type="button" onClick={() => {
                if (selectedCircleId && selectedChannelId) {
                  void refreshLatestMessages(selectedCircleId, selectedChannelId, messageGeneration.current);
                }
              }}>Try again</button>
            </p>}
            {messageState === "ready" && !selectedChannelId && <p className="community-empty" role="status">
              <strong>No active channels.</strong> A Circle manager can add one.
            </p>}
            {messageState === "ready" && selectedChannelId && messages.length === 0
              && !visiblePendingMessage && <p className="community-empty" role="status">
              <strong>No messages yet.</strong>{" "}{canPost
              ? "Send the first message."
                : "Posting isn’t available to you in this channel."}
            </p>}
            {olderMessagesError && <p id="circle-older-messages-error" className="community-more-error"
              role="alert">Older messages couldn’t load.</p>}
            {messageCursor && <button className="circle-load-older" type="button"
              disabled={loadingOlder}
              aria-describedby={olderMessagesError ? "circle-older-messages-error" : undefined}
              onClick={() => void loadOlderMessages()}>
              {loadingOlder ? "Loading older messages…" : olderMessagesError
                ? "Try again" : "Load older messages"}
            </button>}
            {(messages.length > 0 || visiblePendingMessage) && <ol className="circle-messages">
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
              {visiblePendingMessage && <li className="circle-message" role="status">
                <div className="circle-message__identity"><strong>You</strong>
                  <span>{visiblePendingMessage.status === "sending" ? "Sending…"
                    : visiblePendingMessage.status === "sent" ? "Sent · syncing"
                      : "Not confirmed · retry available"}</span></div>
                <p>{visiblePendingMessage.body}</p>
              </li>}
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
          {(!selectedCircle || canManage) && room.state === "active" && authOwnerId && authOwnerId === loadedOwnerId &&
            <CreatorCircleManagement key={`${authOwnerId}:${room.circle_id}`}
              circleId={room.circle_id} ownerId={authOwnerId} client={client}
              onChanged={reloadCircleManagement}/>}
          <div className="circle-room__people-heading">
            <h3 id="circle-members-title">Members</h3><span>{room.member_count}</span>
          </div>
          {role && role !== "owner" && <details className="community-report">
            <summary>Report Circle</summary>
            <CircleReportForm busy={busy || retryPending} onSubmit={(category, details, onComplete) =>
              runAction({ operation: "report", circleId: room.circle_id, profileId: null,
                messageId: null, category, details },
              "Your private report was sent to the safety review queue.", onComplete)}/>
          </details>}
          {members.length === 0 && <p className="community-empty" role="status">
            No Circle members are available.
          </p>}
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
          {canInvite && <form className="circle-invite-form" aria-busy={inviteSearching}
            onSubmit={(event) => void inviteFriend(event)}>
            <label htmlFor="circle-invite-handle">Invite an accepted friend</label>
            <div><input id="circle-invite-handle" type="text" maxLength={81}
              value={inviteHandle} disabled={inviteSearching || busy || retryPending}
              onChange={(event) => {
                setInviteHandle(event.target.value);
                setInviteMessage(""); setInviteMessageIsError(false);
              }} placeholder="@username" autoComplete="off"/>
              <button className="community-secondary" type="submit"
                disabled={inviteSearching || busy || retryPending}>
                {inviteSearching ? "Checking…" : "Invite"}</button></div>
            <small>Invitations go only to accepted Cosign friends.</small>
            {inviteMessage && <p role={inviteMessageIsError ? "alert" : "status"}>
              {inviteMessage}</p>}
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
      <h2 id="creator-circles-heading">Discover Circles</h2>
      {access.create_unlocked && <button className="community-primary" type="button"
        onClick={() => setCreateOpen(true)}>Create a circle</button>}
    </div>
    <div className="circle-overview-grid">
    <ProgressCard access={access}/>
    <div className="circle-discovery">
    {notice && <div className="community-alert" role={noticeIsError ? "alert" : "status"}>
      <p>{notice}</p>
      {retryPending && <button type="button" disabled={busy} onClick={() => void retryAction()}>
        {busy ? "Checking…" : "Retry same action"}</button>}
      {noticeIsError && <button type="button" disabled={busy}
        onClick={() => setReload((value) => value + 1)}>Refresh</button>}
    </div>}
    {invitationTarget === "unavailable" && <p className="community-empty" role="status">
      <strong>This invitation is no longer available.</strong>
      Check the current invitations below.
    </p>}
    {invites.length > 0 && <section className="circle-invitations" aria-labelledby="circle-invites-heading">
      <h3 id="circle-invites-heading">Invitations for you</h3>
      <ul className="circle-card-list">
        {invites.map((invite) => <li key={invite.invitation_id}
          id={`circle-invitation-${invite.invitation_id}`} tabIndex={-1}
          aria-labelledby={`circle-invitation-name-${invite.invitation_id}`}
          aria-busy={busy && pendingCommand?.operation === "respond_invite"
            && pendingCommand.invitationId === invite.invitation_id}
          className={`circle-card${initialInvitationId === invite.invitation_id
            ? " circle-card--notification-target" : ""}`}>
          <span className="circle-mark circle-mark--violet" aria-hidden="true">
            {invite.circle_name.slice(0, 1).toUpperCase()}</span>
          <div className="circle-card__body"><h4 id={`circle-invitation-name-${invite.invitation_id}`}>{invite.circle_name}</h4>
            <p>{focusLabel(invite.focus, null)} · invited by @{invite.inviter_handle}</p>
            <small>{invite.purpose}</small></div>
          <div className="circle-card__actions">
            <button className="community-primary" type="button" disabled={busy || retryPending}
              aria-label={isPendingInvitationAction(invite.invitation_id, "accept")
                ? retryPending ? `Checking invitation to ${invite.circle_name}`
                  : `Accepting invitation to ${invite.circle_name}`
                : `Accept invitation to ${invite.circle_name}`}
              onClick={() => void runAction({ operation: "respond_invite",
                invitationId: invite.invitation_id, action: "accept" }, "You joined the Circle.",
                (result) => { if (result.circleId) setSelectedCircleId(result.circleId); })}>
              {isPendingInvitationAction(invite.invitation_id, "accept")
                ? retryPending ? "Checking…" : "Accepting…" : "Accept"}
            </button>
            <button className="community-secondary" type="button" disabled={busy || retryPending}
              aria-label={isPendingInvitationAction(invite.invitation_id, "decline")
                ? retryPending ? `Checking invitation to ${invite.circle_name}`
                  : `Declining invitation to ${invite.circle_name}`
                : `Decline invitation to ${invite.circle_name}`}
              onClick={() => void runAction({ operation: "respond_invite",
                invitationId: invite.invitation_id, action: "decline" }, "Invitation declined.")}>
              {isPendingInvitationAction(invite.invitation_id, "decline")
                ? retryPending ? "Checking…" : "Declining…" : "Decline"}
            </button>
          </div>
        </li>)}
      </ul>
    </section>}
    <div className="circle-directory-modes" role="group" aria-label="Circle directory view">
      <button className="community-secondary" type="button" aria-pressed={directoryMode === "discover"}
        onClick={() => setDirectoryMode("discover")}>Discover</button>
      <button className="community-secondary" type="button" aria-pressed={directoryMode === "joined"}
        onClick={() => {
          if (directoryMode === "joined") return;
          setJoined([]); setJoinedCursor(null); setJoinedState("loading"); setDirectoryMode("joined");
        }}>Your Circles</button>
    </div>
    {directoryMode === "discover" && <>
    <form className="community-search circle-directory-search" role="search" aria-label="Circle directory"
      onSubmit={(event) => {
        event.preventDefault();
        if (!validCircleSearch(searchInput)) return;
        const query = searchInput.trim();
        setSearchResult(null);
        if (searchQuery === query) setSearchRun((value) => value + 1);
        else setSearchQuery(query);
      }}>
      <label htmlFor="circle-directory-query">Search public Circles</label>
      <div>
        <input ref={searchField} id="circle-directory-query" type="search" placeholder="Circle name" minLength={2} maxLength={96}
          value={searchInput} onChange={(event) => setSearchInput(event.target.value)}/>
        <button type="submit" disabled={!validCircleSearch(searchInput)}>Search</button>
      </div>
      {searchQuery && <button className="circle-directory-clear" type="button" onClick={() => {
        setSearchInput(""); setSearchQuery(""); setSearchResult(null);
        searchField.current?.focus();
      }}>Clear search</button>}
    </form>
    {searchQuery && (!activeSearchResult
      ? <p className="community-empty" role="status">Searching public Circles…</p>
      : activeSearchResult.items === null
        ? <p className="community-empty" role="alert">Circle search couldn’t load. Try searching again.</p>
        : <p className="circle-directory-count" role="status">{activeSearchResult.items.length === 0
          ? "No public Circles found." : `${activeSearchResult.items.length} ${activeSearchResult.items.length === 1 ? "result" : "results"}`}</p>)}
    {!searchQuery && circles.length === 0 && <p className="community-empty" role="status">
      <strong>No Circles are available.</strong>
      Public Circles appear here. Private Circles require an invitation.
    </p>}
    </>}
    {directoryMode === "joined" && <>
      {joinedState === "loading" && <p className="community-empty" role="status">Loading your Circles…</p>}
      {joinedState === "error" && <div className="community-alert" role="alert">
        <p>Your Circles couldn’t load.</p><button type="button" onClick={() => void loadJoined()}>Try again</button>
      </div>}
      {joinedState === "ready" && joined.length === 0 && <p className="community-empty" role="status">You haven’t joined any Circles yet.</p>}
    </>}
    {directoryCircles.length > 0 && <ul className="circle-card-list">
      {directoryCircles.map((circle, index) => <li className="circle-card" key={circle.circle_id}
        aria-busy={isPendingJoin(circle.circle_id)}>
        <span className={"circle-mark circle-mark--" + focusColors[index % focusColors.length]}
          aria-hidden="true">{circle.name.trim().slice(0, 1).toUpperCase()}</span>
        <div className="circle-card__body">
          <h3>{circle.name}</h3>
          <p>{focusLabel(circle.focus, circle.other_focus)} · {circle.visibility === "private" ? "Private" : "Public"}</p>
          <small>{circle.purpose}</small>
          <span className="circle-card__meta">{memberCountLabel(circle.member_count)}
            {circle.my_role ? " · " + circle.my_role : ""}
            {circle.my_state === "invited" ? " · Invitation pending" : ""}
            {circle.my_state === "requested" ? " · Request pending" : ""}
            {directoryMode === "joined" && "state" in circle && circle.state === "closed" ? " · Closed" : ""}
          </span>
        </div>
        <div className="circle-card__actions">
          {circle.my_state === "member"
            ? <button className="community-primary" type="button"
              aria-label={`Open ${circle.name}`}
              onClick={() => setSelectedCircleId(circle.circle_id)}>Open circle</button>
            : circle.my_state === "requested"
              ? <span className="circle-card__locked">Request pending</span>
            : circle.my_state === "invited"
              ? <button className="community-secondary" type="button" disabled
                aria-label={`Invitation pending for ${circle.name}`}>Invitation pending</button>
              : circle.can_join
                ? <button className="community-primary" type="button" disabled={busy || retryPending}
                  aria-label={isPendingJoin(circle.circle_id)
                    ? retryPending ? `Checking whether you joined ${circle.name}`
                      : `Requesting access to ${circle.name}`
                    : `Request to join ${circle.name}`}
                  onClick={() => void runAction({ operation: "join", circleId: circle.circle_id },
                    "Request sent.",
                    (result) => {
                      if (result.membershipState === "member" && result.circleId) {
                        setNotice("You joined the Circle.");
                        setSelectedCircleId(result.circleId);
                      }
                    })}>
                  {isPendingJoin(circle.circle_id)
                    ? retryPending ? "Checking…" : "Requesting…" : "Request to join"}
                </button>
                : circle.visibility === "public"
                  ? <span className="circle-card__locked">{access.configuration_available
                    ? access.join_unlocked ? "Joining unavailable" : "Join at 25% of rank milestones"
                    : "Join access unavailable"}</span>
                  : null}
        </div>
      </li>)}
    </ul>}
    {directoryMode === "joined" && joinedState === "page-error" && <p role="alert">Couldn’t load more Circles.</p>}
    {directoryMode === "joined" && joinedCursor && <button className="community-secondary circle-directory-more"
      type="button" disabled={joinedState === "loading"} onClick={() => void loadJoined(joinedCursor)}>
      {joinedState === "page-error" ? "Retry loading more Circles" : "Load more Circles"}
    </button>}
    </div>
    </div>
    <details className="circle-safety-note">
      <summary>Safety and privacy</summary>
      <p>Private Circles require an accepted, unblocked friend invitation. Reports go privately to authorized safety reviewers.</p>
    </details>
    {createOpen && access.create_unlocked && <CircleCreateDialog
      canCreatePrivate={access.private_create_unlocked === true}
      busy={busy || retryPending}
      onClose={() => setCreateOpen(false)}
      onSubmit={(command) => void runAction(command, "Circle created.",
        (result) => { setCreateOpen(false); if (result.circleId) setSelectedCircleId(result.circleId); })}
    />}
  </section>;
}

function CircleCreateDialog({ busy, canCreatePrivate, onClose, onSubmit }: {
  busy: boolean;
  canCreatePrivate: boolean;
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
        purpose: purpose.trim(), visibility: canCreatePrivate ? visibility : "public", invitePolicy });
    }}>
      <div className="circle-create-dialog__header">
        <h2 id="circle-create-title">Create a circle</h2>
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
        <select value={canCreatePrivate ? visibility : "public"} onChange={(event) => setVisibility(event.target.value as "public" | "private")}>
          <option value="public">Public · approval required</option>
          <option value="private" disabled={!canCreatePrivate}>{canCreatePrivate
            ? "Private · invitation only" : "Private · top rank required"}</option>
        </select>
      </label>
      <label>Who can invite accepted friends?
        <select value={invitePolicy}
          onChange={(event) => setInvitePolicy(event.target.value as "managers_only" | "members")}>
          <option value="managers_only">Owner and moderators</option>
          <option value="members">Any Circle member</option>
        </select>
      </label>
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
