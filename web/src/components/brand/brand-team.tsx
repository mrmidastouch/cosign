"use client";

import Link from "next/link";
import { useCallback, useEffect, useMemo, useRef, useState, type FormEvent } from "react";
import { DeskNavigation } from "@/components/desks/desk-navigation";
import { RoleWorkspaceHeader } from "@/components/desks/role-workspace-header";
import { WorkspacePageHeading } from "@/components/desks/workspace-page-heading";
import { BrandWorkspaceOwnership } from "@/components/brand/brand-workspace-ownership";
import { createBrowserSupabaseClient } from "@/lib/supabase/browser";
import { loadBrandOwnershipOptions, type BrandOwnershipOptions } from "@/lib/supabase/brand-workspace-ownership";
import { OwnerSessionMismatchError, runWithOwnerAccess } from "@/lib/supabase/owner-access";
import {
  acceptBrandWorkspaceInvitation,
  canInviteBrandWorkspaceMembers,
  brandTeamErrorMessage,
  BrandTeamError,
  cancelBrandWorkspaceInvitation,
  changeBrandWorkspaceMemberRole,
  listBrandWorkspaceCampaignAccessTargets,
  listBrandWorkspaceMemberAccess,
  listBrandWorkspaceTeam,
  parseBrandWorkspaceTeamRows,
  removeBrandWorkspaceMember,
  sendBrandWorkspaceInvitation,
  type BrandTeamRole,
  type BrandTeamPermissionKey,
  type BrandTeamPermissions,
  type BrandWorkspaceCampaignAccessTarget,
  type BrandWorkspaceMemberAccess,
  type BrandWorkspaceTeamEntry,
  saveBrandWorkspaceMemberAccess,
} from "@/lib/supabase/brand-team";
import { emailAuthSignInHref } from "@/lib/supabase/email-auth-routing.mjs";
import { BrandTeamOwnerFence, type BrandTeamOwnerRead } from "@/lib/brand-team-owner-fence";
import { startVisibleOnlineRefreshPoll } from "@/lib/visible-online-refresh-poll";
import styles from "./brand-team.module.css";

type Appearance = "light" | "dark" | "system";
type ViewState = "checking" | "owner" | "invite_manager" | "member" | "signed_out" | "no_access" | "error" | "invite_error";
type Actor = { id: string; email: string | null };
type AccessDraft = {
  memberUserId: string;
  memberEmail: string | null;
  teamVersion: number;
  accessVersion: number;
  permissions: BrandTeamPermissions;
  campaignIds: string[];
};

const emptyPermissions: BrandTeamPermissions = {
  can_view_campaigns: false,
  can_edit_campaigns: false,
  can_review_applications: false,
  can_approve_deliverables: false,
  can_message_creators: false,
  can_view_budget: false,
  can_manage_spend: false,
  can_invite_members: false,
};
const permissionLabels: ReadonlyArray<{ key: BrandTeamPermissionKey; label: string; group: string }> = [
  { key: "can_view_campaigns", label: "View assigned campaigns", group: "Campaigns" },
  { key: "can_edit_campaigns", label: "Edit campaign briefs", group: "Campaigns" },
  { key: "can_review_applications", label: "Review applications", group: "Creator work" },
  { key: "can_approve_deliverables", label: "Approve deliverables", group: "Creator work" },
  { key: "can_message_creators", label: "Message Creators", group: "Creator work" },
  { key: "can_view_budget", label: "View campaign budget", group: "Budget" },
  { key: "can_manage_spend", label: "Manage campaign spend", group: "Budget" },
  { key: "can_invite_members", label: "Invite teammates", group: "Team" },
];

const inviteTokenPattern = /^[A-Za-z0-9_-]{43}$/;
const uuidPattern = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;

function formatDate(value: string | null): string {
  if (!value) return "Date unavailable";
  const date = new Date(value);
  return Number.isFinite(date.getTime())
    ? new Intl.DateTimeFormat(undefined, { dateStyle: "medium" }).format(date)
    : "Date unavailable";
}

function roleTitle(role: BrandTeamRole): string {
  switch (role) {
    case "owner": return "Owner";
    case "editor": return "Editor";
    default: return "Member";
  }
}

function statusTitle(status: BrandWorkspaceTeamEntry["status"]): string {
  switch (status) {
    case "active": return "Active";
    case "revoked": return "Removed";
    case "sending": return "Sending";
    case "pending": return "Invitation sent";
    case "delivery_failed": return "Email not delivered";
    case "expired": return "Expired";
  }
}

function requestId(): string {
  return globalThis.crypto.randomUUID();
}

function accessErrorCopy(error: unknown): string {
  if (error instanceof BrandTeamError && error.code === "invalid_request") {
    return "Campaign permissions require at least one assigned campaign. Review the selections and try again.";
  }
  return brandTeamErrorMessage(error);
}

async function readOwnMembership(client: ReturnType<typeof createBrowserSupabaseClient>,
  workspaceId: string, actor: Actor): Promise<BrandWorkspaceTeamEntry | null> {
  const userId = actor.id.toLowerCase();
  const workspace = workspaceId.toLowerCase();
  const { data, error } = await client.from("brand_memberships")
    .select("workspace_id,user_id,role,created_at,revoked_at")
    .eq("workspace_id", workspace).eq("user_id", userId).maybeSingle();
  if (error) throw error;
  if (!data || data.workspace_id !== workspace || data.user_id !== userId
      || !["owner", "member", "editor"].includes(data.role)) return null;
  return parseBrandWorkspaceTeamRows([{
    entry_type: "member", entry_id: data.user_id, user_id: data.user_id, email: actor.email,
    role: data.role, status: data.revoked_at ? "revoked" : "active",
    created_at: data.created_at, expires_at: null, version: 1,
  }])[0];
}

export function BrandTeamPage({ workspaceId, appearance = "system", workspaceName = null,
  navigationReady = {}, transferReady = false }: {
  workspaceId: string;
  appearance?: Appearance;
  workspaceName?: string | null;
  navigationReady?: Record<string, boolean>;
  transferReady?: boolean;
}) {
  const client = useMemo(() => createBrowserSupabaseClient(), []);
  const storageKey = `cosign:brand-team-invite:${workspaceId.toLowerCase()}`;
  const teamPath = `/app/brand/team?workspace=${encodeURIComponent(workspaceId)}`;
  const signInHref = emailAuthSignInHref(teamPath, "/app");
  const signUpHref = `/auth?${new URLSearchParams({
    mode: "signup", role: "brand", next: teamPath,
  }).toString()}`;

  const [actor, setActor] = useState<Actor | null>(null);
  const [authReady, setAuthReady] = useState(false);
  const [view, setView] = useState<ViewState>("checking");
  const [entries, setEntries] = useState<BrandWorkspaceTeamEntry[]>([]);
  const [ownMembership, setOwnMembership] = useState<BrandWorkspaceTeamEntry | null>(null);
  const [memberAccess, setMemberAccess] = useState<BrandWorkspaceMemberAccess[]>([]);
  const [campaignTargets, setCampaignTargets] = useState<BrandWorkspaceCampaignAccessTarget[]>([]);
  const [ownershipOptions, setOwnershipOptions] = useState<BrandOwnershipOptions | null>(null);
  const [accessDraft, setAccessDraft] = useState<AccessDraft | null>(null);
  const [accessSaving, setAccessSaving] = useState(false);
  const [accessError, setAccessError] = useState<string | null>(null);
  const [pendingToken, setPendingToken] = useState<string | null>(null);
  const [tokenIssue, setTokenIssue] = useState<string | null>(null);
  const [notice, setNotice] = useState<string | null>(null);
  const [errorMessage, setErrorMessage] = useState<string | null>(null);
  const [inviteEmail, setInviteEmail] = useState("");
  const [sending, setSending] = useState(false);
  const [busyEntry, setBusyEntry] = useState<string | null>(null);
  const [retryingSend, setRetryingSend] = useState(false);
  const generation = useRef(0);
  const authGeneration = useRef(0);
  const ownerFence = useRef(new BrandTeamOwnerFence());
  const accessAttempt = useRef<{ draft: AccessDraft; requestId: string } | null>(null);
  const inviteAttempt = useRef<{ email: string; requestId: string } | null>(null);
  const acceptAttempt = useRef<string | null>(null);

  const clearTeamActions = useCallback(() => {
    setAccessDraft(null); setAccessError(null); setAccessSaving(false);
    setNotice(null); setErrorMessage(null);
    setInviteEmail(""); setSending(false); setBusyEntry(null); setRetryingSend(false);
    accessAttempt.current = null; inviteAttempt.current = null; acceptAttempt.current = null;
  }, []);

  const adoptActor = useCallback((nextActor: Actor | null) => {
    const normalizedActor = nextActor ? { ...nextActor, id: nextActor.id.toLowerCase() } : null;
    const ownerChanged = ownerFence.current.setOwner(normalizedActor?.id ?? null);
    if (ownerChanged) {
      authGeneration.current += 1;
      generation.current += 1;
      setEntries([]); setOwnMembership(null); setMemberAccess([]); setCampaignTargets([]);
      setOwnershipOptions(null);
      setView(normalizedActor ? "checking" : "signed_out");
      clearTeamActions();
    }
    setActor(normalizedActor);
    setAuthReady(true);
  }, [clearTeamActions]);

  const loadTeam = useCallback(async (token: string | null) => {
    const ownerRead = ownerFence.current.begin();
    if (!ownerRead) {
      setEntries([]); setOwnMembership(null); setView("signed_out");
      return;
    }
    const request = ++generation.current;
    const isCurrent = () => request === generation.current
      && ownerFence.current.isCurrent(ownerRead);
    setView("checking");
    setEntries([]); setOwnMembership(null); setMemberAccess([]); setCampaignTargets([]);
    setOwnershipOptions(null);
    setAccessDraft(null); setAccessError(null);
    try {
      const { data, error } = await client.auth.getUser();
      if (!isCurrent()) return;
      if (error || !data.user) {
        adoptActor(null);
        return;
      }
      const currentActor = { id: data.user.id, email: data.user.email ?? null };
      if (currentActor.id.toLowerCase() !== ownerRead.ownerId) {
        adoptActor(currentActor);
        return;
      }
      setActor(currentActor);

      if (token && acceptAttempt.current !== token) {
        acceptAttempt.current = token;
        try {
          const accepted = await acceptBrandWorkspaceInvitation(client, token);
          if (!isCurrent()) return;
          sessionStorage.removeItem(storageKey);
          setPendingToken(null);
          acceptAttempt.current = null;
          if (accepted.workspaceId !== workspaceId.toLowerCase()) {
            window.location.replace(`/app/brand/team?workspace=${encodeURIComponent(accepted.workspaceId)}`);
            return;
          }
          setNotice("Invitation accepted. This account now has access to the Brand workspace.");
        } catch (error) {
          if (!isCurrent()) return;
          acceptAttempt.current = null;
          if (error instanceof BrandTeamError
              && ["email_mismatch", "account_role_conflict"].includes(error.code)) {
            setView("invite_error");
            setErrorMessage(brandTeamErrorMessage(error));
            return;
          }
          setErrorMessage(brandTeamErrorMessage(error));
          setTokenIssue("This invitation could not be accepted. Check that it has not expired, then open the invitation email again if needed.");
        }
      }

      try {
        const roster = await listBrandWorkspaceTeam(client, workspaceId);
        const confirmed = await client.auth.getUser();
        if (!isCurrent()) return;
        if (confirmed.error || !confirmed.data.user) {
          adoptActor(null);
          return;
        }
        if (confirmed.data.user.id.toLowerCase() !== currentActor.id.toLowerCase()) {
          adoptActor({ id: confirmed.data.user.id, email: confirmed.data.user.email ?? null });
          return;
        }
        const self = roster.find((entry) => entry.entryType === "member"
          && entry.userId === currentActor.id.toLowerCase()) ?? null;
        if (self?.role === "owner" && self.status === "active") {
          setEntries(roster);
          setOwnMembership(self);
          setAccessError(null);
          const [accessResult, campaignResult, transferResult] = await Promise.allSettled([
            listBrandWorkspaceMemberAccess(client, workspaceId),
            listBrandWorkspaceCampaignAccessTargets(client, workspaceId),
            transferReady ? runWithOwnerAccess(client, currentActor.id,
              (owner) => loadBrandOwnershipOptions(owner, workspaceId)) : null,
          ]);
          if (!isCurrent()) return;
          if (accessResult.status === "fulfilled") setMemberAccess(accessResult.value);
          else setAccessError(accessErrorCopy(accessResult.reason));
          if (campaignResult.status === "fulfilled") setCampaignTargets(campaignResult.value);
          else setAccessError(accessErrorCopy(campaignResult.reason));
          if (transferResult.status === "fulfilled") setOwnershipOptions(transferResult.value);
          setView("owner");
          return;
        }
        if (self?.status === "active" && await canInviteBrandWorkspaceMembers(client, workspaceId)) {
          if (!isCurrent()) return;
          setEntries(roster);
          setOwnMembership(self);
          setMemberAccess([]);
          setCampaignTargets([]);
          setView("invite_manager");
          return;
        }
        throw new BrandTeamError("owner_required");
      } catch (error) {
        if (!isCurrent()) return;
        if (!(error instanceof BrandTeamError) || error.code !== "owner_required") throw error;
        const own = await readOwnMembership(client, workspaceId, currentActor);
        if (!isCurrent()) return;
        setOwnMembership(own);
        setEntries([]);
        setMemberAccess([]);
        setCampaignTargets([]);
        setView(own?.status === "active" ? "member" : "no_access");
      }
    } catch (error) {
      if (!isCurrent()) return;
      setEntries([]);
      setOwnMembership(null);
      setMemberAccess([]);
      setCampaignTargets([]);
      setAccessDraft(null);
      setView("error");
      setErrorMessage(brandTeamErrorMessage(error));
    }
  }, [adoptActor, client, storageKey, transferReady, workspaceId]);

  useEffect(() => {
    if (!uuidPattern.test(workspaceId)) {
      setView("error");
      setAuthReady(true);
      setErrorMessage("This workspace link is invalid.");
      return;
    }
    const hash = window.location.hash.startsWith("#")
      ? window.location.hash.slice(1) : window.location.hash;
    const fragmentToken = new URLSearchParams(hash).get("token");
    if (fragmentToken) {
      if (inviteTokenPattern.test(fragmentToken)) {
        sessionStorage.setItem(storageKey, fragmentToken);
        setPendingToken(fragmentToken);
      } else {
        sessionStorage.removeItem(storageKey);
        setTokenIssue("This invitation link is invalid. Ask the workspace owner to send a new one.");
      }
      window.history.replaceState(null, "", `${window.location.pathname}${window.location.search}`);
    } else {
      const savedToken = sessionStorage.getItem(storageKey);
      if (savedToken && inviteTokenPattern.test(savedToken)) setPendingToken(savedToken);
    }

    let active = true;
    const bootstrapGeneration = authGeneration.current;
    const { data: authListener } = client.auth.onAuthStateChange((_event, session) => {
      if (!active) return;
      adoptActor(session?.user ? { id: session.user.id, email: session.user.email ?? null } : null);
    });
    void client.auth.getUser().then(({ data, error }) => {
      if (!active || authGeneration.current !== bootstrapGeneration) return;
      adoptActor(!error && data.user
        ? { id: data.user.id, email: data.user.email ?? null }
        : null);
    }).catch(() => {
      if (active && authGeneration.current === bootstrapGeneration) adoptActor(null);
    });
    return () => {
      active = false;
      generation.current += 1;
      authListener.subscription.unsubscribe();
    };
  }, [adoptActor, client, storageKey, workspaceId]);

  useEffect(() => {
    if (!authReady) return;
    if (!actor) {
      setEntries([]);
      setOwnMembership(null);
      setView("signed_out");
      return;
    }
    void loadTeam(pendingToken);
  }, [actor?.id, authReady, loadTeam, pendingToken]);

  const actorId = actor?.id ?? null;
  const actorEmail = actor?.email ?? null;
  const ownRole = ownMembership?.role ?? null;
  useEffect(() => {
    if (!actorId || pendingToken || view === "checking" || view === "signed_out" || view === "invite_error") return;
    let active = true;
    let inFlight = false;

    async function checkAccess() {
      if (!active || inFlight || document.visibilityState !== "visible" || navigator.onLine === false) return;
      const ownerRead = ownerFence.current.begin(actorId);
      if (!ownerRead) return;
      const request = generation.current;
      inFlight = true;
      try {
        const { nextView, role } = await runWithOwnerAccess(client, ownerRead.ownerId, async (ownerClient) => {
          const membership = await readOwnMembership(ownerClient, workspaceId, { id: ownerRead.ownerId, email: actorEmail });
          if (membership?.status !== "active") return { nextView: "no_access", role: null };
          if (membership.role === "owner") return { nextView: "owner", role: membership.role };
          const canInvite = await canInviteBrandWorkspaceMembers(ownerClient, workspaceId);
          return { nextView: canInvite ? "invite_manager" : "member", role: membership.role };
        });
        if (!active || request !== generation.current || !ownerFence.current.isCurrent(ownerRead)) return;
        if (view === nextView && (nextView === "no_access" || ownRole === role)) return;

        // The same signed-in user changed access. Retire privileged work before
        // loading only what the new access level permits.
        ownerFence.current.invalidate();
        clearTeamActions();
        await loadTeam(null);
      } catch {
        // A failed network check leaves the last confirmed view in place.
      } finally {
        inFlight = false;
      }
    }

    const refreshAccess = () => { void checkAccess(); };
    const stopPoll = startVisibleOnlineRefreshPoll(refreshAccess);
    window.addEventListener("focus", refreshAccess);
    window.addEventListener("pageshow", refreshAccess);
    window.addEventListener("online", refreshAccess);
    document.addEventListener("visibilitychange", refreshAccess);
    return () => {
      active = false;
      stopPoll();
      window.removeEventListener("focus", refreshAccess);
      window.removeEventListener("pageshow", refreshAccess);
      window.removeEventListener("online", refreshAccess);
      document.removeEventListener("visibilitychange", refreshAccess);
    };
  }, [actorEmail, actorId, clearTeamActions, client, loadTeam, ownRole, pendingToken, view, workspaceId]);

  async function refresh() {
    if (!authReady) return;
    setErrorMessage(null);
    setNotice(null);
    if (!actor) {
      setView("signed_out");
      return;
    }
    acceptAttempt.current = null;
    await loadTeam(pendingToken);
  }

  function beginOwnerAction(): BrandTeamOwnerRead | null {
    if (!actor || (view !== "owner" && view !== "invite_manager")) return null;
    return ownerFence.current.begin(actor.id);
  }

  function isCurrentOwnerAction(read: BrandTeamOwnerRead): boolean {
    return !!actor && ownerFence.current.isCurrent(read, actor.id);
  }

  async function submitInvite(event: FormEvent<HTMLFormElement>, retry = false) {
    event.preventDefault();
    const ownerRead = beginOwnerAction();
    if (!ownerRead || sending) return;
    const email = inviteEmail.trim().toLowerCase();
    const priorAttempt = inviteAttempt.current;
    const attempt = retry && priorAttempt?.email === email
      ? priorAttempt
      : { email, requestId: requestId() };
    inviteAttempt.current = attempt;
    setSending(true);
    setRetryingSend(retry);
    setErrorMessage(null);
    setNotice(null);
    try {
      const result = await sendBrandWorkspaceInvitation(client, {
        workspaceId, email, requestId: attempt.requestId,
      });
      if (!isCurrentOwnerAction(ownerRead)) return;
      if (result.status === "delivery_failed") {
        inviteAttempt.current = null;
        throw new BrandTeamError("delivery_failed", result.invitationId);
      }
      inviteAttempt.current = null;
      setInviteEmail("");
      setNotice(result.status === "sent"
        ? `Invitation sent to ${email}.`
        : result.status === "already_sent" || result.status === "sending"
          ? `An invitation for ${email} is already being sent or is awaiting acceptance.`
          : `Invitation status: ${result.status.replaceAll("_", " ")}.`);
      await loadTeam(null);
    } catch (error) {
      if (!isCurrentOwnerAction(ownerRead)) return;
      setErrorMessage(brandTeamErrorMessage(error));
      if (error instanceof BrandTeamError && ["delivery_failed", "invalid_request", "account_role_conflict", "already_a_member"].includes(error.code)) {
        inviteAttempt.current = null;
      }
      await loadTeam(null).catch(() => undefined);
    } finally {
      if (isCurrentOwnerAction(ownerRead)) {
        setSending(false);
        setRetryingSend(false);
      }
    }
  }

  async function runEntryAction(entry: BrandWorkspaceTeamEntry, action: "cancel" | "remove" | "promote" | "demote") {
    const ownerRead = beginOwnerAction();
    if (!ownerRead || busyEntry) return;
    setBusyEntry(entry.entryId);
    setErrorMessage(null);
    setNotice(null);
    try {
      const actionRequestId = requestId();
      if (action === "cancel") {
        await cancelBrandWorkspaceInvitation(client, {
          workspaceId, invitationId: entry.entryId,
          expectedVersion: entry.version, requestId: actionRequestId,
        });
        if (!isCurrentOwnerAction(ownerRead)) return;
        setNotice(`Invitation for ${entry.email ?? "this address"} was cancelled.`);
      } else if (action === "remove") {
        if (!entry.userId) throw new BrandTeamError("invalid_request");
        await removeBrandWorkspaceMember(client, {
          workspaceId, memberUserId: entry.userId,
          expectedVersion: entry.version, requestId: actionRequestId,
        });
        if (!isCurrentOwnerAction(ownerRead)) return;
        setNotice(`${entry.email || "Member"} no longer has workspace access.`);
      } else {
        if (!entry.userId) throw new BrandTeamError("invalid_request");
        const role = action === "promote" ? "owner" : "member";
        await changeBrandWorkspaceMemberRole(client, {
          workspaceId, memberUserId: entry.userId, role,
          expectedVersion: entry.version, requestId: actionRequestId,
        });
        if (!isCurrentOwnerAction(ownerRead)) return;
        setNotice(`${entry.email || "Member"} is now a ${role}.`);
      }
      await loadTeam(null);
    } catch (error) {
      if (!isCurrentOwnerAction(ownerRead)) return;
      setErrorMessage(brandTeamErrorMessage(error));
      await loadTeam(null).catch(() => undefined);
    } finally {
      if (isCurrentOwnerAction(ownerRead)) setBusyEntry(null);
    }
  }

  async function resendInvite(entry: BrandWorkspaceTeamEntry) {
    const ownerRead = beginOwnerAction();
    if (!ownerRead || !entry.email || sending || busyEntry) return;
    setInviteEmail(entry.email);
    inviteAttempt.current = { email: entry.email.toLowerCase(), requestId: requestId() };
    setSending(true);
    setRetryingSend(true);
    setErrorMessage(null);
    setNotice(null);
    try {
      const attempt = inviteAttempt.current;
      const result = await sendBrandWorkspaceInvitation(client, {
        workspaceId, email: attempt.email, requestId: attempt.requestId,
      });
      if (!isCurrentOwnerAction(ownerRead)) return;
      inviteAttempt.current = null;
      setInviteEmail("");
      setNotice(result.status === "sent"
        ? `A new invitation was sent to ${attempt.email}. The earlier link has been replaced.`
        : `Invitation status: ${result.status.replaceAll("_", " ")}.`);
      await loadTeam(null);
    } catch (error) {
      if (!isCurrentOwnerAction(ownerRead)) return;
      setErrorMessage(brandTeamErrorMessage(error));
      if (error instanceof BrandTeamError && ["delivery_failed", "invalid_request", "account_role_conflict", "already_a_member"].includes(error.code)) {
        inviteAttempt.current = null;
      }
      await loadTeam(null).catch(() => undefined);
    } finally {
      if (isCurrentOwnerAction(ownerRead)) {
        setSending(false);
        setRetryingSend(false);
      }
    }
  }

  async function switchAccount() {
    const token = pendingToken ?? sessionStorage.getItem(storageKey);
    if (token && inviteTokenPattern.test(token)) sessionStorage.setItem(storageKey, token);
    await client.auth.signOut();
    window.location.assign(signInHref);
  }

  async function retryAccept() {
    const token = pendingToken ?? sessionStorage.getItem(storageKey);
    if (!token || !inviteTokenPattern.test(token)) return;
    acceptAttempt.current = null;
    setPendingToken(token);
    await loadTeam(token);
  }

  const members = entries.filter((entry) => entry.entryType === "member");
  const invitations = entries.filter((entry) => entry.entryType === "invitation");
  const visibleWorkspaceName = view === "signed_out" || view === "no_access" || view === "invite_error"
    ? null : workspaceName;
  const profileHref = `/app/brand/profile/edit?workspace=${encodeURIComponent(workspaceId)}`;
  const scopedPermissionKeys: BrandTeamPermissionKey[] = [
    "can_view_campaigns", "can_edit_campaigns", "can_review_applications",
    "can_approve_deliverables", "can_message_creators", "can_view_budget", "can_manage_spend",
  ];
  const accessHasCampaignScope = !!accessDraft
    && scopedPermissionKeys.some((key) => accessDraft.permissions[key]);
  const accessNeedsConfirmation = !!accessDraft && accessAttempt.current?.draft === accessDraft;

  function openAccessEditor(entry: BrandWorkspaceTeamEntry) {
    if (view !== "owner" || !entry.userId || entry.role === "owner" || entry.status !== "active") return;
    const saved = memberAccess.find((item) => item.memberUserId === entry.userId);
    accessAttempt.current = null;
    setAccessError(null);
    setAccessDraft({
      memberUserId: entry.userId,
      memberEmail: entry.email,
      teamVersion: entry.version,
      accessVersion: saved?.accessVersion ?? 0,
      permissions: saved ? { ...saved.permissions } : { ...emptyPermissions },
      campaignIds: saved ? [...saved.campaignIds] : [],
    });
  }

  function updateAccessPermission(key: BrandTeamPermissionKey, enabled: boolean) {
    setAccessDraft((draft) => {
      if (!draft) return draft;
      const permissions = { ...draft.permissions, [key]: enabled };
      let campaignIds = draft.campaignIds;
      if (key === "can_view_campaigns" && !enabled) {
        campaignIds = [];
        for (const scopedKey of scopedPermissionKeys) permissions[scopedKey] = false;
      } else if (enabled && key === "can_manage_spend") {
        permissions.can_view_budget = true;
        permissions.can_view_campaigns = true;
      } else if (enabled && key !== "can_invite_members") {
        permissions.can_view_campaigns = true;
      } else if (key === "can_view_budget" && !enabled) {
        permissions.can_manage_spend = false;
      }
      return { ...draft, permissions, campaignIds };
    });
  }

  function toggleCampaignAssignment(campaignId: string) {
    setAccessDraft((draft) => {
      if (!draft) return draft;
      const campaignIds = new Set(draft.campaignIds);
      if (campaignIds.has(campaignId)) campaignIds.delete(campaignId);
      else campaignIds.add(campaignId);
      return { ...draft, campaignIds: [...campaignIds] };
    });
  }

  async function saveAccessDraft() {
    const ownerRead = view === "owner" ? beginOwnerAction() : null;
    const draft = accessDraft;
    if (!ownerRead || !draft || accessSaving
        || (accessHasCampaignScope && draft.campaignIds.length === 0)) return;
    const attempt = accessAttempt.current?.draft === draft
      ? accessAttempt.current : { draft, requestId: requestId() };
    accessAttempt.current = attempt;
    setAccessSaving(true);
    setAccessError(null);
    setErrorMessage(null);
    try {
      const refreshed = await runWithOwnerAccess(client, ownerRead.ownerId, async (ownerClient) => {
        await saveBrandWorkspaceMemberAccess(ownerClient, {
          workspaceId,
          memberUserId: draft.memberUserId,
          expectedTeamVersion: draft.teamVersion,
          expectedAccessVersion: draft.accessVersion,
          permissions: draft.permissions,
          campaignIds: draft.campaignIds,
          requestId: attempt.requestId,
        });
        return listBrandWorkspaceMemberAccess(ownerClient, workspaceId);
      });
      if (!isCurrentOwnerAction(ownerRead)) return;
      accessAttempt.current = null;
      setMemberAccess(refreshed);
      setAccessDraft(null);
      setNotice(`Access updated for ${draft.memberEmail || "this teammate"}.`);
    } catch (error) {
      if (!isCurrentOwnerAction(ownerRead)) return;
      if (error instanceof OwnerSessionMismatchError) {
        accessAttempt.current = null;
        setAccessError("Check your sign-in, then refresh the team list.");
      } else if (error instanceof BrandTeamError && error.code !== "unavailable") {
        accessAttempt.current = null;
        setAccessError(accessErrorCopy(error));
      } else {
        setAccessError("Cosign couldn’t confirm the access change. Check its status to continue.");
      }
    } finally {
      if (isCurrentOwnerAction(ownerRead)) setAccessSaving(false);
    }
  }

  return <div className={`role-desk role-desk--brand role-desk--${appearance} ${styles.page}`}>
    {visibleWorkspaceName && <RoleWorkspaceHeader role="brand" name={visibleWorkspaceName}
      profileHref={profileHref} avatarUrl={null} notifications={null}/>}
    <main className={`role-desk__main ${styles.main}`} aria-busy={view === "checking" || sending || busyEntry !== null}>
      <Link className={styles.backLink}
        href={`/app/brand/desk?workspace=${encodeURIComponent(workspaceId)}`}>← Back to Brand desk</Link>
      <WorkspacePageHeading title="Team members"/>

      {tokenIssue && <p className={styles.alert} role="alert">{tokenIssue}</p>}
      {errorMessage && <p className={styles.alert} role="alert">{errorMessage}</p>}
      {notice && <p className={styles.notice} role="status">{notice}</p>}

      {transferReady && actor && <BrandWorkspaceOwnership key={`${actor.id}:${workspaceId}`}
        workspaceId={workspaceId} userId={actor.id}
        primaryOwner={view === "owner" && ownershipOptions?.ownerId === actor.id}
        checking={view === "checking"}
        candidates={view === "owner" && ownershipOptions?.ownerId === actor.id
          ? entries.filter((entry) => entry.entryType === "member" && entry.status === "active"
            && entry.userId !== null && ownershipOptions.eligibleIds.includes(entry.userId))
          : []}
        onTransfer={() => { void loadTeam(null); }}
        onRefresh={() => { void loadTeam(null); }} />}

      {view === "checking" && <section className={styles.panel} role="status">Checking workspace access…</section>}

      {view === "signed_out" && <section className={styles.panel} aria-labelledby="team-sign-in-title">
        <h2 id="team-sign-in-title">Sign in to continue</h2>
        <p>{pendingToken
          ? "Your invitation will be here after you sign in."
          : "Sign in with an active Brand account to view team access."}</p>
        <div className={styles.actions}>
          <Link className={styles.primary} href={signInHref}>Sign in</Link>
          {pendingToken && <Link className={styles.secondary} href={signUpHref}>Create a Brand account</Link>}
        </div>
      </section>}

      {view === "invite_error" && <section className={styles.panel} aria-labelledby="team-invite-error-title">
        <h2 id="team-invite-error-title">This account can’t accept the invitation</h2>
        <p>{errorMessage || "Sign in with the verified email address that received the invitation."}</p>
        <div className={styles.actions}>
          <button className={styles.primary} type="button" onClick={() => { void switchAccount(); }}>Switch account</button>
          <button className={styles.secondary} type="button" onClick={() => { void retryAccept(); }}>Try again</button>
        </div>
      </section>}

      {view === "error" && <section className={styles.panel} aria-labelledby="team-error-title">
        <h2 id="team-error-title">Team members couldn’t load</h2>
        <p>{errorMessage || "Refresh to check workspace access again."}</p>
        <button className={styles.primary} type="button" onClick={() => { void refresh(); }}>Try again</button>
      </section>}

      {view === "no_access" && <section className={styles.panel} aria-labelledby="team-no-access-title">
        <h2 id="team-no-access-title">This account has no access</h2>
        <p>Ask an active workspace owner to invite this verified email address.</p>
      </section>}

      {view === "member" && ownMembership && <section className={styles.panel} aria-labelledby="team-own-access-title">
        <div className={styles.panelHeading}>
          <h2 id="team-own-access-title">Your access · {roleTitle(ownMembership.role)}</h2>
          <span className={styles.status}>{statusTitle(ownMembership.status)}</span>
        </div>
        <p>{ownMembership.email || actor?.email || "Signed-in account"}</p>
        <p className={styles.muted}>Owners manage invitations and access.</p>
      </section>}

      {view === "invite_manager" && ownMembership && <section className={styles.panel} aria-labelledby="team-invite-access-title">
        <div className={styles.panelHeading}>
          <h2 id="team-invite-access-title">Your access · Invite teammate</h2>
          <span className={styles.status}>{roleTitle(ownMembership.role)}</span>
        </div>
        <p>{ownMembership.email || actor?.email || "Signed-in account"}</p>
        <p className={styles.muted}>You can invite teammates. Workspace owners manage campaign, budget, role, and member access.</p>
      </section>}

      {(view === "owner" || view === "invite_manager") && <>
        <section className={styles.panel} aria-labelledby="team-invite-title">
          <div className={styles.panelHeading}>
            <h2 id="team-invite-title">Invite a teammate</h2>
            <span className={styles.status}>{view === "owner" ? "Owner" : "Invite access"}</span>
          </div>
          <p>Verified email · expires after 7 days.</p>
          <form className={styles.inviteForm} onSubmit={(event) => { void submitInvite(event, inviteAttempt.current?.email === inviteEmail.trim().toLowerCase()); }}>
            <label htmlFor="brand-team-invite-email">Email address</label>
            <div className={styles.inviteControls}>
              <input id="brand-team-invite-email" type="email" autoComplete="email" required maxLength={320}
                value={inviteEmail} onChange={(event) => setInviteEmail(event.target.value)}
                placeholder="teammate@company.com" disabled={sending || busyEntry !== null}/>
              <button className={styles.primary} type="submit" disabled={sending || busyEntry !== null || !inviteEmail.trim()}>
                {sending ? retryingSend ? "Checking invite…" : "Sending…" : inviteAttempt.current?.email === inviteEmail.trim().toLowerCase() ? "Check send status" : "Send invitation"}
              </button>
            </div>
            <p className={styles.muted}>New teammates join as members.</p>
          </form>
        </section>

        {view === "owner" && <section className={styles.panel} aria-labelledby="team-roster-title">
          <div className={styles.panelHeading}>
            <h2 id="team-roster-title">Members</h2>
            <button className={styles.textButton} type="button" onClick={() => { void refresh(); }}>Refresh</button>
          </div>
          {members.length === 0 ? <p>No members were returned for this workspace.</p> : <ul className={styles.list}>
            {members.map((entry) => {
              const isEditing = accessDraft?.memberUserId === entry.userId;
              const saved = memberAccess.find((item) => item.memberUserId === entry.userId);
              const isPrimary = ownershipOptions?.ownerId === entry.userId;
              return <li className={styles.memberItem} key={entry.entryId}>
                <div className={styles.row}>
                  <div className={styles.rowCopy}>
                    <strong>{entry.email || (entry.userId === actor?.id ? "You" : "Member account")}</strong>
                    <span>{entry.userId === actor?.id ? "You · " : ""}
                      {isPrimary && entry.role === "owner" ? "Primary owner" : roleTitle(entry.role)} · Joined {formatDate(entry.createdAt)}</span>
                    {entry.status !== "active" && <span className={styles.muted}>{statusTitle(entry.status)}</span>}
                    {entry.role !== "owner" && entry.status === "active" && saved && <span className={styles.muted}>
                      {permissionLabels.filter(({ key }) => saved.permissions[key]).length} permissions · {saved.campaignIds.length} campaigns
                    </span>}
                  </div>
                  {entry.status === "active" && <div className={styles.rowActions}>
                    {entry.role !== "owner" && <button className={styles.textButton} type="button"
                      disabled={accessSaving || busyEntry !== null || accessError !== null}
                      title={accessError ? "Access settings are unavailable. Refresh the page and try again." : undefined}
                      aria-expanded={isEditing}
                      onClick={() => isEditing ? setAccessDraft(null) : openAccessEditor(entry)}>
                      {isEditing ? "Close access" : "Manage access"}
                    </button>}
                    {entry.userId !== actor?.id && (entry.role === "owner"
                      ? !isPrimary && <button className={styles.textButton} type="button" disabled={busyEntry !== null}
                        onClick={() => { void runEntryAction(entry, "demote"); }}>Make member</button>
                      : <button className={styles.textButton} type="button" disabled={busyEntry !== null}
                        onClick={() => { void runEntryAction(entry, "promote"); }}>Make owner</button>)}
                    {entry.userId !== actor?.id && !isPrimary && <button className={styles.dangerButton} type="button" disabled={busyEntry !== null}
                      onClick={() => { void runEntryAction(entry, "remove"); }}>Remove</button>}
                  </div>}
                </div>
                {isEditing && accessDraft && <section className={styles.accessEditor}
                  aria-label={`Access for ${entry.email || "member"}`}>
                  <div className={styles.panelHeading}>
                    <div><h3>Access and campaigns</h3>
                      <p className={styles.muted}>Choose what this teammate can do, then assign the campaigns those permissions apply to.</p>
                    </div>
                  </div>
                  {(["Campaigns", "Creator work", "Budget", "Team"] as const).map((group) =>
                    <fieldset className={styles.permissionGroup} key={group} disabled={accessSaving || accessNeedsConfirmation}>
                      <legend>{group}</legend>
                      {permissionLabels.filter((permission) => permission.group === group).map(({ key, label }) =>
                        <label className={styles.permissionRow} key={key}>
                          <input type="checkbox" checked={accessDraft.permissions[key]}
                            onChange={(event) => updateAccessPermission(key, event.target.checked)} />
                          <span>{label}</span>
                        </label>)}
                      {group === "Budget" && <p className={styles.muted}>Payment methods and Stripe account access stay with the workspace owner.</p>}
                    </fieldset>
                  )}
                  <fieldset className={styles.permissionGroup} disabled={accessSaving || accessNeedsConfirmation}>
                    <legend>Assigned campaigns</legend>
                    <p className={styles.muted}>Campaign permissions require at least one assignment. Team invitations apply to the workspace.</p>
                    {campaignTargets.length === 0 ? <p className={styles.muted}>There are no campaigns to assign yet.</p>
                      : <div className={styles.campaignAssignments}>{campaignTargets.map((campaign) =>
                        <label className={styles.permissionRow} key={campaign.campaignId}>
                          <input type="checkbox" checked={accessDraft.campaignIds.includes(campaign.campaignId)}
                            disabled={!accessDraft.permissions.can_view_campaigns}
                            onChange={() => toggleCampaignAssignment(campaign.campaignId)} />
                          <span><strong>{campaign.title?.trim() || "Untitled campaign"}</strong>
                            <small>{campaign.campaignType.replaceAll("_", " ")} · {campaign.campaignState.replaceAll("_", " ")}</small></span>
                        </label>)}</div>}
                  </fieldset>
                  {accessHasCampaignScope && accessDraft.campaignIds.length === 0 &&
                    <p className={styles.inlineAlert} role="alert">Assign at least one campaign before saving these permissions.</p>}
                  {accessError && <p className={styles.inlineAlert} role="alert">{accessError}</p>}
                  <div className={styles.rowActions}>
                    <button className={styles.secondary} type="button" disabled={accessSaving}
                      onClick={() => setAccessDraft(null)}>Cancel</button>
                    <button className={styles.primary} type="button" disabled={accessSaving
                      || (accessHasCampaignScope && accessDraft.campaignIds.length === 0)}
                      onClick={() => { void saveAccessDraft(); }}>
                      {accessSaving ? "Saving…" : accessNeedsConfirmation ? "Check save status" : "Save access"}
                    </button>
                  </div>
                </section>}
              </li>;
            })}
          </ul>}
          {accessError && !accessDraft && <p className={styles.inlineAlert} role="alert">{accessError}</p>}
        </section>}

        <section className={styles.panel} aria-labelledby="team-invitations-title">
          <div className={styles.panelHeading}>
            <h2 id="team-invitations-title">Invitations</h2>
            <span className={styles.status}>{invitations.length}</span>
          </div>
          {invitations.length === 0 ? <p>No invitations yet.</p> : <ul className={styles.list}>
            {invitations.map((entry) => <li className={styles.row} key={entry.entryId}>
              <div className={styles.rowCopy}>
                <strong>{entry.email || "Email unavailable"}</strong>
                <span>{statusTitle(entry.status)} · Sent {formatDate(entry.createdAt)}</span>
                {entry.status === "delivery_failed" && <span className={styles.failure}>Email delivery failed. Send a new invitation to retry.</span>}
                {entry.expiresAt && <span className={styles.muted}>Expires {formatDate(entry.expiresAt)}</span>}
              </div>
              <div className={styles.rowActions}>
                {entry.email && <button className={styles.textButton} type="button" disabled={sending || busyEntry !== null}
                  onClick={() => { void resendInvite(entry); }}>Resend</button>}
                {view === "owner" && entry.status !== "expired" && <button className={styles.dangerButton} type="button" disabled={busyEntry !== null}
                  onClick={() => { void runEntryAction(entry, "cancel"); }}>Cancel</button>}
              </div>
            </li>)}
          </ul>}
        </section>
      </>}

      {ownRole === "editor" && view === "member" && <p className={styles.muted}>This account has legacy editor access. An owner can promote it or change it to member access.</p>}
    </main>
    {visibleWorkspaceName && <DeskNavigation role="brand" current="Team" workspaceId={workspaceId}
      identityName={visibleWorkspaceName} ready={navigationReady}/>}
  </div>;
}
