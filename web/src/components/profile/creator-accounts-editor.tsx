"use client";

import Link from "next/link";
import { useCallback, useEffect, useMemo, useRef, useState, type ReactNode } from "react";
import { useRouter } from "next/navigation";
import {
  canFeatureCreatorAccount,
  CreatorProfileAccountsError,
  loadMyCreatorAccountSettings,
  saveMyFeaturedCreatorAccounts,
  type CreatorProfileAccounts,
  type CreatorSocialAccount,
  type FeaturedAccountsAttempt,
  type SocialPlatform,
} from "@/lib/supabase/creator-profile-accounts";
import { createBrowserSupabaseClient } from "@/lib/supabase/browser";
import { getSupabaseConfig } from "@/lib/supabase/config";
import { captureOwnerAccessToken, createOwnerAccessClient } from "@/lib/supabase/owner-access";
import { createProfileEditorSaveGuard } from "@/lib/profile-editor-save-guard.mjs";
import { DeskNavigation } from "@/components/desks/desk-navigation";
import {
  parseTikTokDisconnectResponse,
  parseTikTokWebAuthorizationURL,
  tiktokConnectionErrorMessage,
  type TikTokConnectionCompletion,
} from "@/lib/tiktok-web-connection.mjs";
import {
  instagramConnectionErrorMessage,
  parseInstagramDisconnectResponse,
  parseInstagramWebAuthorizationURL,
} from "@/lib/instagram-web-connection.mjs";
import { WorkspacePageHeading } from "@/components/desks/workspace-page-heading";
import layout from "./profile-editor.module.css";

type InstagramConnectionCompletion = "connected" | "cancelled" | "failed";

const platformLabels: Record<SocialPlatform, string> = {
  tiktok: "TikTok", tiktok_shop: "TikTok Shop", instagram: "Instagram",
  facebook: "Facebook", youtube: "YouTube",
};

function connectionState(state: CreatorSocialAccount["state"]): string {
  switch (state) {
    case "authorization_pending": return "Authorization pending";
    case "connected": return "Connected";
    case "sync_pending": return "Sync pending";
    case "healthy": return "Connected and synced";
    case "permission_limited": return "Limited provider permissions";
    case "disconnected": return "Disconnected";
    case "revoked": return "Provider access revoked";
    case "provider_unavailable": return "Provider unavailable";
  }
}

function publicAvailability(account: CreatorSocialAccount): string | null {
  if (canFeatureCreatorAccount(account)) return null;
  if (account.state === "authorization_pending") return "Not shown publicly while authorization is pending.";
  if (account.state === "disconnected" || account.state === "revoked") {
    return "Not shown publicly while the account is disconnected or access is revoked.";
  }
  if (account.state === "provider_unavailable") {
    return "Not shown publicly while the provider is unavailable.";
  }
  if (!account.ownership_verified_at) {
    return "Not shown publicly until ownership is verified.";
  }
  return "Not shown publicly until the connection is active.";
}

function featuredIds(connections: CreatorSocialAccount[]): string[] {
  return connections.filter((account) => account.is_featured && canFeatureCreatorAccount(account))
    .map((account) => account.connection_id).sort();
}

function lastSynced(value: string | null): string | null {
  if (!value || !Number.isFinite(Date.parse(value))) return null;
  return `Last synced ${new Date(value).toLocaleDateString()}`;
}

async function safeFunctionErrorCode(error: unknown): Promise<string> {
  if (!error || typeof error !== "object" || !("context" in error)) return "";
  const context = (error as { context?: unknown }).context;
  if (!(context instanceof Response)) return "";
  try {
    const body = await context.clone().json() as { error?: unknown };
    return typeof body.error === "string" ? body.error : "";
  } catch {
    return "";
  }
}

function initialConnectionFeedback(result: {
  provider: "tiktok" | "instagram";
  result: TikTokConnectionCompletion | InstagramConnectionCompletion;
} | null) {
  if (!result) return null;
  const provider = result.provider === "instagram" ? "Instagram" : "TikTok";
  if (result.result === "connected") return {
    kind: "status" as const,
    text: `${provider} connected and ownership verified. Choose whether to show it on your public profile.`,
  };
  if (result.result === "cancelled") return {
    kind: "status" as const,
    text: `${provider} sign-in was cancelled. Your accounts are unchanged.`,
  };
  if (result.result === "failed") return {
    kind: "error" as const,
    text: `Cosign couldn’t verify the ${provider} connection. Try again.`,
  };
  return null;
}

function AccountsShell({ children, appearance = "system", identityName }: {
  children: ReactNode; appearance?: "light" | "dark" | "system"; identityName?: string;
}) {
  return <div className={`role-desk role-desk--creator role-desk--${appearance} profile-editor-page profile-editor-page--${appearance} ${layout.shell}`}>
    <header className="role-desk__header">
      <Link href="/" aria-label="Cosign home"><img src="/cosign-wordmark-aligned.png" alt="Cosign"/></Link>
      <span className="role-desk__role">Connected accounts</span>
      <Link className="profile-editor__back" href="/app/creator/profile/edit">Back to profile</Link>
    </header>
    <main className={`role-desk__main profile-editor creator-accounts ${layout.main} ${layout.accountsMain}`} aria-labelledby="creator-accounts-title">
      {children}
    </main>
    <DeskNavigation role="creator" current="Desk" identityName={identityName}/>
  </div>;
}

function AccountRow({ account, selected, disabled, canManageTikTok, canManageInstagram, confirmingDisconnect,
  onToggle, onRequestDisconnect, onConfirmDisconnect, onCancelDisconnect }: {
  account: CreatorSocialAccount;
  selected: boolean;
  disabled: boolean;
  canManageTikTok: boolean;
  canManageInstagram: boolean;
  confirmingDisconnect: boolean;
  onToggle: (id: string) => void;
  onRequestDisconnect: (id: string) => void;
  onConfirmDisconnect: (id: string) => void;
  onCancelDisconnect: () => void;
}) {
  const eligible = canFeatureCreatorAccount(account);
  const syncText = lastSynced(account.last_synced_at);
  const stateId = `creator-account-state-${account.connection_id}`;
  const ownershipId = `creator-account-ownership-${account.connection_id}`;
  const availabilityId = `creator-account-availability-${account.connection_id}`;
  const availability = publicAvailability(account);
  return <article className={`creator-accounts__row ${layout.accountRow}`}>
    <div className={`creator-accounts__identity ${layout.accountIdentity}`}>
      <h3>{platformLabels[account.platform]}</h3>
      <p><span className="visually-hidden">Account identity: </span>
        {account.display_handle || (account.provider_display_name
          ? `${account.provider_display_name} · display name` : "Account identity unavailable")}</p>
      <span id={stateId} className="creator-accounts__state">
        <span aria-hidden="true">{eligible ? "✓" : "•"}</span> {connectionState(account.state)}
      </span>
      <span id={ownershipId} className={account.ownership_verified_at ? "creator-accounts__verified" : "creator-accounts__state"}>
        {account.ownership_verified_at ? "Ownership verified" : "Ownership not verified"}
      </span>
      {availability && <small id={availabilityId}>{availability}</small>}
      {syncText && <small>{syncText}</small>}
    </div>
    <label className={`creator-accounts__toggle ${layout.accountToggle}`}>
      <input type="checkbox" checked={selected}
        disabled={disabled || (!selected && !eligible)}
        onChange={() => onToggle(account.connection_id)}
        aria-describedby={availability
          ? `${stateId} ${ownershipId} ${availabilityId}` : `${stateId} ${ownershipId}`}
        aria-label={`${selected ? "Shown on" : "Show on"} your public profile: ${platformLabels[account.platform]} ${account.display_handle ?? "account"}`}/>
      <span>{selected ? "Shown on public profile" : "Show on public profile"}</span>
    </label>
    {account.platform === "tiktok" && canManageTikTok && <div className={layout.accountManage}>
      {!confirmingDisconnect
        ? <button type="button" className="profile-editor__secondary" disabled={disabled}
            onClick={() => onRequestDisconnect(account.connection_id)}>Disconnect TikTok</button>
        : <div className={layout.disconnectConfirm} role="group" aria-label="Disconnect TikTok account">
          <p>Cosign will remove this account’s verification and try to revoke its TikTok access. Your TikTok account stays intact.</p>
          <button type="button" className="profile-editor__secondary" disabled={disabled}
            onClick={() => onConfirmDisconnect(account.connection_id)}>Confirm disconnect</button>
          <button type="button" className="profile-editor__secondary" disabled={disabled}
            onClick={onCancelDisconnect}>Keep connected</button>
        </div>}
    </div>}
    {account.platform === "instagram" && canManageInstagram && <div className={layout.accountManage}>
      {!confirmingDisconnect
        ? <button type="button" className="profile-editor__secondary" disabled={disabled}
            onClick={() => onRequestDisconnect(account.connection_id)}>Disconnect Instagram</button>
        : <div className={layout.disconnectConfirm} role="group" aria-label="Disconnect Instagram account">
          <p>Cosign will remove this account’s verification and stored access. Your Instagram account stays intact. Revoke Cosign’s access with Instagram if you want to remove that authorization too.</p>
          <button type="button" className="profile-editor__secondary" disabled={disabled}
            onClick={() => onConfirmDisconnect(account.connection_id)}>Confirm disconnect</button>
          <button type="button" className="profile-editor__secondary" disabled={disabled}
            onClick={onCancelDisconnect}>Keep connected</button>
        </div>}
    </div>}
  </article>;
}

export function CreatorAccountsEditor({ profileId, initial, appearance = "system", ownerID,
  canConnectTikTok, canConnectInstagram, connectionResult = null, identityName }: {
  profileId: string;
  initial: CreatorProfileAccounts;
  appearance?: "light" | "dark" | "system";
  ownerID: string;
  canConnectTikTok: boolean;
  canConnectInstagram: boolean;
  identityName?: string;
  connectionResult?: {
    provider: "tiktok" | "instagram";
    result: TikTokConnectionCompletion | InstagramConnectionCompletion;
  } | null;
}) {
  const client = useMemo(() => createBrowserSupabaseClient(), []);
  const router = useRouter();
  const ownerClient = useCallback(async () => createOwnerAccessClient(
    await captureOwnerAccessToken(client, ownerID),
  ), [client, ownerID]);
  const saveGuard = useMemo(() => createProfileEditorSaveGuard(), []);
  const [snapshot, setSnapshot] = useState(initial);
  const [featured, setFeatured] = useState(() => featuredIds(initial.connections));
  const [savedFeatured, setSavedFeatured] = useState(() => featuredIds(initial.connections));
  const [busy, setBusy] = useState(false);
  const [conflict, setConflict] = useState(false);
  const [feedback, setFeedback] = useState<{ kind: "status" | "error"; text: string } | null>(
    () => initialConnectionFeedback(connectionResult),
  );
  const [currentOwner, setCurrentOwner] = useState(true);
  const [confirmingDisconnectID, setConfirmingDisconnectID] = useState<string | null>(null);
  const pendingRef = useRef<FeaturedAccountsAttempt | null>(null);
  const connectionActionLock = useRef(false);
  const currentOwnerRef = useRef(ownerID);
  const dirty = JSON.stringify([...featured].sort()) !== JSON.stringify(savedFeatured);
  const verifiedCount = snapshot.connections.filter(canFeatureCreatorAccount).length;
  const featuredCount = featured.filter((id) => snapshot.connections.some((account) =>
    account.connection_id === id && canFeatureCreatorAccount(account))).length;

  useEffect(() => {
    const { data: { subscription } } = client.auth.onAuthStateChange((_event, session) => {
      if (session?.user.id.toLowerCase() === ownerID.toLowerCase()) return;
      saveGuard.invalidate();
      currentOwnerRef.current = "";
      pendingRef.current = null;
      connectionActionLock.current = false;
      setBusy(false);
      setCurrentOwner(false);
      setSnapshot({ profile_revision: initial.profile_revision, connections: [] });
      setFeatured([]);
      setSavedFeatured([]);
      setConfirmingDisconnectID(null);
      setFeedback({ kind: "error", text: "Your account changed. Reload connected accounts to continue." });
      router.refresh();
    });
    return () => {
      saveGuard.invalidate();
      subscription.unsubscribe();
    };
  }, [client, initial.profile_revision, ownerID, router, saveGuard]);

  useEffect(() => {
    if (!connectionResult) return;
    const url = new URL(window.location.href);
    url.searchParams.delete("provider");
    url.searchParams.delete("result");
    window.history.replaceState(window.history.state, "", `${url.pathname}${url.search}${url.hash}`);
  }, [connectionResult]);

  async function stillOwnsPage(): Promise<boolean> {
    if (currentOwnerRef.current.toLowerCase() !== ownerID.toLowerCase()) return false;
    try {
      const { data, error } = await client.auth.getUser();
      if (!error && data.user?.id.toLowerCase() === ownerID.toLowerCase()) return true;
    } catch {
      // Fail closed if the current account cannot be confirmed.
    }
    currentOwnerRef.current = "";
    saveGuard.invalidate();
    pendingRef.current = null;
    connectionActionLock.current = false;
    setBusy(false);
    setCurrentOwner(false);
    setSnapshot({ profile_revision: initial.profile_revision, connections: [] });
    setFeatured([]);
    setSavedFeatured([]);
    setConfirmingDisconnectID(null);
    router.refresh();
    return false;
  }

  function toggle(id: string) {
    setFeatured((current) => current.includes(id)
      ? current.filter((value) => value !== id)
      : [...current, id]);
    setFeedback(null);
  }

  async function performSave(attempt: FeaturedAccountsAttempt) {
    const generation = saveGuard.capture();
    setBusy(true);
    setConflict(false);
    setFeedback(null);
    try {
      if (!await stillOwnsPage()) throw new CreatorProfileAccountsError("unavailable");
      const scopedClient = await ownerClient();
      if (!saveGuard.isCurrent(generation)) return;
      const revision = await saveMyFeaturedCreatorAccounts(scopedClient, attempt);
      if (!saveGuard.isCurrent(generation) || !await stillOwnsPage()) return;
      const next = [...attempt.connectionIds].sort();
      pendingRef.current = null;
      setSnapshot((current) => ({ ...current, profile_revision: revision,
        connections: current.connections.map((account) => ({
          ...account, is_featured: next.includes(account.connection_id),
        })) }));
      setFeatured(next);
      setSavedFeatured(next);
      setFeedback({ kind: "status", text: "Featured accounts updated." });
    } catch (cause) {
      if (!saveGuard.isCurrent(generation)) return;
      const error = cause instanceof CreatorProfileAccountsError
        ? cause : new CreatorProfileAccountsError("retryable");
      if (error.operation === "retryable") {
        pendingRef.current = attempt;
        setFeedback({ kind: "error", text: error.message });
      } else if (error.operation === "conflict") {
        pendingRef.current = null;
        setConflict(true);
        setFeedback({ kind: "error", text: error.message });
      } else {
        pendingRef.current = null;
        setFeedback({ kind: "error", text: error.message });
      }
    } finally {
      if (saveGuard.isCurrent(generation)) setBusy(false);
    }
  }

  async function save() {
    if (busy) return;
    if (!await stillOwnsPage()) {
      setFeedback({ kind: "error", text: "Your sign-in changed. Reload connected accounts before saving." });
      return;
    }
    if (pendingRef.current) {
      await performSave(pendingRef.current);
      return;
    }
    const attempt: FeaturedAccountsAttempt = {
      profileId,
      expectedRevision: snapshot.profile_revision,
      requestId: crypto.randomUUID(),
      connectionIds: [...featured].sort(),
    };
    pendingRef.current = attempt;
    await performSave(attempt);
  }

  async function reload() {
    const generation = saveGuard.capture();
    setBusy(true);
    setFeedback(null);
    try {
      if (!await stillOwnsPage()) throw new CreatorProfileAccountsError("unavailable");
      const scopedClient = await ownerClient();
      if (!saveGuard.isCurrent(generation)) return;
      const fresh = await loadMyCreatorAccountSettings(scopedClient, profileId);
      if (!saveGuard.isCurrent(generation) || !await stillOwnsPage()) return;
      const ids = featuredIds(fresh.connections);
      setSnapshot(fresh);
      setFeatured(ids);
      setSavedFeatured(ids);
      pendingRef.current = null;
      setConflict(false);
      setFeedback({ kind: "status", text: "Account settings reloaded." });
    } catch (cause) {
      if (!saveGuard.isCurrent(generation)) return;
      const error = cause instanceof CreatorProfileAccountsError
        ? cause : new CreatorProfileAccountsError("retryable");
      setFeedback({ kind: "error", text: error.operation === "retryable"
        ? "Account settings could not reload. Try again."
        : error.message });
    } finally {
      if (saveGuard.isCurrent(generation)) setBusy(false);
    }
  }

  async function connectTikTok() {
    if (!canConnectTikTok || busy || connectionActionLock.current) return;
    const generation = saveGuard.capture();
    connectionActionLock.current = true;
    setBusy(true);
    setFeedback(null);
    try {
      if (!await stillOwnsPage()) throw new Error("auth_required");
      const scopedClient = await ownerClient();
      if (!saveGuard.isCurrent(generation)) return;
      const { data, error } = await scopedClient.functions.invoke("tiktok-connection", {
        body: { action: "start", surface: "web" },
      });
      if (!saveGuard.isCurrent(generation) || !await stillOwnsPage()) return;
      if (error) throw new Error(await safeFunctionErrorCode(error));
      const { url } = getSupabaseConfig();
      const start = parseTikTokWebAuthorizationURL(data, url);
      if (!start) throw new Error("invalid_response");
      window.location.assign(start.authorizationURL);
    } catch (cause) {
      if (!saveGuard.isCurrent(generation)) return;
      const code = cause instanceof Error ? cause.message : "";
      setFeedback({ kind: "error", text: code === "invalid_response"
        ? "TikTok returned an invalid sign-in link. Your accounts are unchanged."
        : tiktokConnectionErrorMessage(code) });
    } finally {
      connectionActionLock.current = false;
      if (saveGuard.isCurrent(generation)) setBusy(false);
    }
  }

  async function connectInstagram() {
    if (!canConnectInstagram || busy || connectionActionLock.current) return;
    const generation = saveGuard.capture();
    connectionActionLock.current = true;
    setBusy(true);
    setFeedback(null);
    try {
      if (!await stillOwnsPage()) throw new Error("auth_required");
      const scopedClient = await ownerClient();
      if (!saveGuard.isCurrent(generation)) return;
      const { data, error } = await scopedClient.functions.invoke("instagram-connection", {
        body: { action: "start", surface: "web" },
      });
      if (!saveGuard.isCurrent(generation) || !await stillOwnsPage()) return;
      if (error) throw new Error(await safeFunctionErrorCode(error));
      const { url } = getSupabaseConfig();
      const start = parseInstagramWebAuthorizationURL(data, url);
      if (!start) throw new Error("invalid_response");
      window.location.assign(start.authorizationURL);
    } catch (cause) {
      if (!saveGuard.isCurrent(generation)) return;
      const code = cause instanceof Error ? cause.message : "";
      setFeedback({ kind: "error", text: code === "invalid_response"
        ? "Instagram returned an invalid sign-in link. Your accounts are unchanged."
        : instagramConnectionErrorMessage(code) });
    } finally {
      connectionActionLock.current = false;
      if (saveGuard.isCurrent(generation)) setBusy(false);
    }
  }

  async function disconnectTikTok(connectionID: string) {
    if (busy || connectionActionLock.current) return;
    const generation = saveGuard.capture();
    connectionActionLock.current = true;
    setBusy(true);
    setFeedback(null);
    try {
      if (!await stillOwnsPage()) throw new Error("auth_required");
      const scopedClient = await ownerClient();
      if (!saveGuard.isCurrent(generation)) return;
      const { data, error } = await scopedClient.functions.invoke("tiktok-connection", {
        body: { action: "disconnect", connection_id: connectionID },
      });
      if (!saveGuard.isCurrent(generation)) return;
      if (error) throw new Error(await safeFunctionErrorCode(error));
      const receipt = parseTikTokDisconnectResponse(data, connectionID);
      if (!receipt) throw new Error("invalid_response");
      if (!await stillOwnsPage()) return;
      const fresh = await loadMyCreatorAccountSettings(scopedClient, profileId);
      if (!saveGuard.isCurrent(generation) || !await stillOwnsPage()) return;
      const ids = featuredIds(fresh.connections);
      setSnapshot(fresh);
      setFeatured(ids);
      setSavedFeatured(ids);
      setConfirmingDisconnectID(null);
      setFeedback({
        kind: receipt.providerRevocation === "pending" ? "error" : "status",
        text: receipt.providerRevocation === "pending"
          ? "Cosign stopped using this account. TikTok access revocation is pending; retry the disconnect shortly."
          : "TikTok disconnected. It is no longer verified or shown on your public profile.",
      });
    } catch (cause) {
      if (!saveGuard.isCurrent(generation)) return;
      const code = cause instanceof Error ? cause.message : "";
      setFeedback({ kind: "error", text: code === "invalid_response"
        ? "Cosign couldn’t confirm the disconnect. Retry the same account to check its status."
        : tiktokConnectionErrorMessage(code) });
    } finally {
      connectionActionLock.current = false;
      if (saveGuard.isCurrent(generation)) setBusy(false);
    }
  }

  async function disconnectInstagram(connectionID: string) {
    if (busy || connectionActionLock.current) return;
    const generation = saveGuard.capture();
    connectionActionLock.current = true;
    setBusy(true);
    setFeedback(null);
    try {
      if (!await stillOwnsPage()) throw new Error("auth_required");
      const scopedClient = await ownerClient();
      if (!saveGuard.isCurrent(generation)) return;
      const { data, error } = await scopedClient.functions.invoke("instagram-connection", {
        body: { action: "disconnect", connection_id: connectionID },
      });
      if (!saveGuard.isCurrent(generation)) return;
      if (error) throw new Error(await safeFunctionErrorCode(error));
      const receipt = parseInstagramDisconnectResponse(data, connectionID);
      if (!receipt) throw new Error("invalid_response");
      if (!await stillOwnsPage()) return;
      const fresh = await loadMyCreatorAccountSettings(scopedClient, profileId);
      if (!saveGuard.isCurrent(generation) || !await stillOwnsPage()) return;
      const ids = featuredIds(fresh.connections);
      setSnapshot(fresh);
      setFeatured(ids);
      setSavedFeatured(ids);
      setConfirmingDisconnectID(null);
      setFeedback({ kind: "status", text:
        "Instagram disconnected. Cosign removed its stored access and verification." });
    } catch (cause) {
      if (!saveGuard.isCurrent(generation)) return;
      const code = cause instanceof Error ? cause.message : "";
      setFeedback({ kind: "error", text: code === "invalid_response"
        ? "Cosign couldn’t confirm the disconnect. Reload your accounts to check its status."
        : instagramConnectionErrorMessage(code) });
    } finally {
      connectionActionLock.current = false;
      if (saveGuard.isCurrent(generation)) setBusy(false);
    }
  }

  return <AccountsShell appearance={appearance} identityName={identityName}>
    <WorkspacePageHeading id="creator-accounts-title" className={layout.accountsHeading} title="Connected accounts"/>

    <section className="profile-editor__section creator-accounts__section" aria-labelledby="account-connections-title">
      <h2 id="account-connections-title">Your accounts <span className="profile-editor__hint">{snapshot.connections.length}</span></h2>
      {snapshot.connections.length === 0
        ? <p className="creator-accounts__empty">No social accounts are connected.</p>
        : <div className="creator-accounts__list" aria-label="Your connected accounts">
          {snapshot.connections.map((account) => <AccountRow key={account.connection_id}
            account={account} selected={featured.includes(account.connection_id)}
            disabled={busy || conflict || pendingRef.current !== null || !currentOwner}
            canManageTikTok={account.platform === "tiktok"}
            canManageInstagram={account.platform === "instagram" && canConnectInstagram}
            confirmingDisconnect={confirmingDisconnectID === account.connection_id}
            onToggle={toggle}
            onRequestDisconnect={setConfirmingDisconnectID}
            onConfirmDisconnect={(id) => {
              const selected = snapshot.connections.find((item) => item.connection_id === id);
              if (selected?.platform === "instagram") void disconnectInstagram(id);
              else void disconnectTikTok(id);
            }}
            onCancelDisconnect={() => setConfirmingDisconnectID(null)}/>) }
        </div>}
      <section className={layout.publicVisibility} aria-labelledby="featured-accounts-title">
        <h3 id="featured-accounts-title">Public profile</h3>
      {verifiedCount > 0 && <p className="profile-editor__hint">
        {featuredCount} of {verifiedCount} active, verified accounts shown.
      </p>}
      {verifiedCount === 0
        ? <>
          <p className="creator-accounts__empty">No active, verified accounts are available to show.</p>
          <Link className="profile-editor__secondary" href="/app/creator/profile/edit">Edit profile</Link>
        </>
        : <p className="profile-editor__hint">Choose verified accounts to show, then save.</p>}
      {conflict && <button type="button" className="profile-editor__secondary" disabled={busy}
        onClick={() => { void reload(); }}>Reload latest settings</button>}
      <button type="button" className="profile-editor__save" disabled={busy || conflict || !dirty}
        onClick={() => { void save(); }}>
        {busy ? "Saving…" : pendingRef.current ? "Retry same save" : "Save featured accounts"}
      </button>
      </section>
    </section>

    <section className="profile-editor__section creator-accounts__section" aria-labelledby="social-connection-title">
      <h2 id="social-connection-title">Connect a social account</h2>
      <p className="profile-editor__hint">Cosign verifies ownership through each provider. Provider access is stored securely and limited to what’s needed to verify your account.</p>
      <div className="creator-accounts__connectors">
        <div><strong>TikTok</strong><button type="button" className="profile-editor__save"
          disabled={!canConnectTikTok || busy || !currentOwner}
          onClick={() => { void connectTikTok(); }}>
          {busy ? "Connecting…" : "Continue with TikTok"}
        </button></div>
        <div><strong>Instagram</strong><button type="button" className="profile-editor__save"
          disabled={!canConnectInstagram || busy || !currentOwner}
          onClick={() => { void connectInstagram(); }}>
          {busy ? "Connecting…" : "Continue with Instagram"}
        </button></div>
      </div>
      {!canConnectTikTok && <p className="profile-editor__hint" role="status">
        TikTok linking is unavailable until provider access and the secure connection service are configured.
      </p>}
      {!canConnectInstagram && <p className="profile-editor__hint" role="status">
        Instagram linking is unavailable until the provider is configured for this Staging site.
      </p>}
      {feedback && <p className={feedback.kind === "error" ? "profile-editor__field-error" : "profile-editor__saved"}
        role={feedback.kind === "error" ? "alert" : "status"}>{feedback.text}</p>}
    </section>
  </AccountsShell>;
}

export function CreatorAccountsLoadFailure({ appearance = "system" }: {
  appearance?: "light" | "dark" | "system";
}) {
  return <AccountsShell appearance={appearance}>
    <div className="profile-editor__failure" role="alert">
      <h1 id="creator-accounts-title">Account settings could not load</h1>
      <p>Your current selections are unchanged. Check your connection and retry.</p>
      <form action="" method="get"><button className="profile-editor__save" type="submit">Try again</button></form>
    </div>
  </AccountsShell>;
}
