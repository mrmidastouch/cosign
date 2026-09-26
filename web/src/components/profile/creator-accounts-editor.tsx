"use client";

import Link from "next/link";
import { useMemo, useRef, useState, type ReactNode } from "react";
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

const platformLabels: Record<SocialPlatform, string> = {
  tiktok: "TikTok", tiktok_shop: "TikTok Shop", instagram: "Instagram",
  facebook: "Facebook", youtube: "YouTube",
};
const connectionButtons: SocialPlatform[] = ["tiktok", "tiktok_shop", "instagram", "youtube", "facebook"];

function connectionState(state: CreatorSocialAccount["state"]): string {
  switch (state) {
    case "authorization_pending": return "Authorization pending";
    case "connected": return "Connected";
    case "sync_pending": return "Sync pending";
    case "healthy": return "Connected and up to date";
    case "permission_limited": return "Limited provider permissions";
    case "disconnected": return "Disconnected";
    case "revoked": return "Provider access revoked";
    case "provider_unavailable": return "Provider unavailable";
  }
}

function lastSynced(value: string | null): string | null {
  if (!value || !Number.isFinite(Date.parse(value))) return null;
  return `Last synced ${new Date(value).toLocaleDateString()}`;
}

function AccountsShell({ children, appearance = "system" }: {
  children: ReactNode; appearance?: "light" | "dark" | "system";
}) {
  return <div className={`role-desk role-desk--creator role-desk--${appearance} profile-editor-page profile-editor-page--${appearance}`}>
    <header className="role-desk__header">
      <Link href="/" aria-label="Cosign home"><img src="/cosign-wordmark.png" alt="Cosign"/></Link>
      <span className="role-desk__role">Connected accounts</span>
      <Link className="profile-editor__back" href="/app/creator/profile/edit">Back to profile</Link>
    </header>
    <main className="role-desk__main profile-editor creator-accounts" aria-labelledby="creator-accounts-title">
      {children}
    </main>
  </div>;
}

function AccountRow({ account, selected, disabled, onToggle }: {
  account: CreatorSocialAccount;
  selected: boolean;
  disabled: boolean;
  onToggle: (id: string) => void;
}) {
  const eligible = canFeatureCreatorAccount(account);
  const syncText = lastSynced(account.last_synced_at);
  return <article className="creator-accounts__row">
    <div className="creator-accounts__identity">
      <h3>{platformLabels[account.platform]}</h3>
      <p>{account.display_handle || "Account handle unavailable"}</p>
      <span className="creator-accounts__state">
        <span aria-hidden="true">{eligible ? "✓" : "•"}</span> {connectionState(account.state)}
        {account.ownership_verified_at && <span className="creator-accounts__verified"> · Ownership verified</span>}
      </span>
      {syncText && <small>{syncText}</small>}
    </div>
    <label className="creator-accounts__toggle">
      <input type="checkbox" checked={selected}
        disabled={disabled || (!selected && !eligible)}
        onChange={() => onToggle(account.connection_id)}
        aria-label={`${selected ? "Remove" : "Feature"} ${platformLabels[account.platform]} ${account.display_handle ?? "account"} on your public profile`}/>
      <span>Show on public profile</span>
    </label>
  </article>;
}

export function CreatorAccountsEditor({ profileId, initial, appearance = "system" }: {
  profileId: string;
  initial: CreatorProfileAccounts;
  appearance?: "light" | "dark" | "system";
}) {
  const client = useMemo(() => createBrowserSupabaseClient(), []);
  const [snapshot, setSnapshot] = useState(initial);
  const [featured, setFeatured] = useState(() =>
    initial.connections.filter((account) => account.is_featured).map((account) => account.connection_id).sort());
  const [savedFeatured, setSavedFeatured] = useState(() =>
    initial.connections.filter((account) => account.is_featured).map((account) => account.connection_id).sort());
  const [busy, setBusy] = useState(false);
  const [conflict, setConflict] = useState(false);
  const [feedback, setFeedback] = useState<{ kind: "status" | "error"; text: string } | null>(null);
  const pendingRef = useRef<FeaturedAccountsAttempt | null>(null);
  const dirty = JSON.stringify([...featured].sort()) !== JSON.stringify(savedFeatured);

  function toggle(id: string) {
    setFeatured((current) => current.includes(id)
      ? current.filter((value) => value !== id)
      : [...current, id]);
    setFeedback(null);
  }

  async function performSave(attempt: FeaturedAccountsAttempt) {
    setBusy(true);
    setConflict(false);
    setFeedback(null);
    try {
      const revision = await saveMyFeaturedCreatorAccounts(client, attempt);
      const next = [...attempt.connectionIds].sort();
      pendingRef.current = null;
      setSnapshot((current) => ({ ...current, profile_revision: revision,
        connections: current.connections.map((account) => ({
          ...account, is_featured: next.includes(account.connection_id),
        })) }));
      setFeatured(next);
      setSavedFeatured(next);
      setFeedback({ kind: "status", text: "Your featured accounts are saved." });
    } catch (cause) {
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
      setBusy(false);
    }
  }

  async function save() {
    if (busy) return;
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
    setBusy(true);
    setFeedback(null);
    try {
      const fresh = await loadMyCreatorAccountSettings(client, profileId);
      const ids = fresh.connections.filter((account) => account.is_featured)
        .map((account) => account.connection_id).sort();
      setSnapshot(fresh);
      setFeatured(ids);
      setSavedFeatured(ids);
      pendingRef.current = null;
      setConflict(false);
      setFeedback({ kind: "status", text: "Latest account settings loaded." });
    } catch (cause) {
      const error = cause instanceof CreatorProfileAccountsError
        ? cause : new CreatorProfileAccountsError("retryable");
      setFeedback({ kind: "error", text: error.message });
    } finally {
      setBusy(false);
    }
  }

  return <AccountsShell appearance={appearance}>
    <p className="role-desk__eyebrow">Creator profile</p>
    <h1 id="creator-accounts-title">Connected accounts</h1>
    <p className="profile-editor__intro">
      Choose which verified accounts are visible to Brands. Accounts attached to a campaign or deal stay private to that work.
    </p>

    <section className="profile-editor__section creator-accounts__section" aria-labelledby="account-connections-title">
      <h2 id="account-connections-title">Provider connections</h2>
      <p className="profile-editor__hint">
        Cosign cannot connect, reconnect, or remove provider access until its real authorization setup is complete.
      </p>
      <div className="creator-accounts__connectors">
        {connectionButtons.map((platform) => <button type="button" key={platform} disabled
          title="Provider authorization is not configured yet">
          Connect {platformLabels[platform]}
        </button>)}
      </div>
      {snapshot.connections.length === 0
        ? <p className="creator-accounts__empty">No provider-verified accounts are connected yet.</p>
        : <div className="creator-accounts__list" aria-label="Your connected accounts">
          {snapshot.connections.map((account) => <AccountRow key={account.connection_id}
            account={account} selected={featured.includes(account.connection_id)}
            disabled={busy || pendingRef.current !== null}
            onToggle={toggle}/>) }
        </div>}
    </section>

    <section className="profile-editor__section creator-accounts__section" aria-labelledby="featured-accounts-title">
      <h2 id="featured-accounts-title">Featured on your public profile</h2>
      <p className="profile-editor__hint">
        Only provider-confirmed accounts can be shown. Disconnected accounts keep their history in your settings and disappear from public view.
      </p>
      {feedback && <p className={feedback.kind === "error" ? "profile-editor__field-error" : "profile-editor__saved"}
        role={feedback.kind === "error" ? "alert" : "status"}>{feedback.text}</p>}
      {conflict && <button type="button" className="profile-editor__secondary" disabled={busy}
        onClick={() => { void reload(); }}>Reload latest account settings</button>}
      <button type="button" className="profile-editor__save" disabled={busy || conflict || !dirty}
        onClick={() => { void save(); }}>
        {busy ? "Saving…" : pendingRef.current ? "Retry save" : "Save featured accounts"}
      </button>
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
