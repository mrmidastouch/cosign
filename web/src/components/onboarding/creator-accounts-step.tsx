"use client";

import Image from "next/image";
import { useRef, useState, type FormEvent } from "react";
import { useDraftAutosave } from "@/lib/use-draft-autosave";
import type { CreatorDraft, CreatorDraftFields } from "@/lib/supabase/onboarding-drafts";
import type { CreatorSocialConnection } from "@/lib/supabase/applications";
import { createProfileMediaUploadPlan, type ProfileMediaUploadPlan } from "@/lib/supabase/profile-media";
import type { OnboardingAppearance } from "./appearance-mode";
import styles from "./setup-steps.module.css";

const PLATFORMS = [
  { label: "TikTok", keys: ["tiktok", "tiktok_shop"] },
  { label: "Instagram", keys: ["instagram"] },
  { label: "YouTube", keys: ["youtube"] },
  { label: "Facebook", keys: ["facebook"] },
];

function connectionStatus(connection: CreatorSocialConnection) {
  switch (connection.state) {
    case "connected":
    case "healthy": return "Provider verified";
    case "sync_pending": return "Sync pending";
    case "permission_limited": return "Needs permission";
    case "disconnected":
    case "revoked": return "Disconnected";
    case "provider_unavailable": return "Provider unavailable";
    default: return "Connection pending";
  }
}

type Props = {
  appearance: OnboardingAppearance;
  displayName: string;
  handle: string;
  connections: CreatorSocialConnection[];
  draft: CreatorDraft;
  onUploadPhoto: (plan: ProfileMediaUploadPlan, file: File) => Promise<string>;
  onSave: (draft: CreatorDraft, fields: CreatorDraftFields) => Promise<CreatorDraft>;
  onReload: (draft: CreatorDraft) => Promise<CreatorDraft | null>;
  onSaved: (draft: CreatorDraft) => void;
  onBack: () => void;
  canConnectYouTube: boolean;
  onConnectYouTube: () => void;
};

export function CreatorAccountsStep({ appearance, displayName, handle, connections, draft, onUploadPhoto, onSave, onReload, onSaved, onBack, canConnectYouTube, onConnectYouTube }: Props) {
  const [fields, setFields] = useState<CreatorDraftFields>({
    current_screen: "CON-ONB-001",
    avatar_path: draft.avatar_path,
    experience: draft.experience,
    campaign_types: draft.campaign_types,
    bio: draft.bio,
    niches: draft.niches,
    creative_signature: draft.creative_signature,
    work_example_urls: draft.work_example_urls,
  });
  const fieldsRef = useRef(fields);
  const autosave = useDraftAutosave(draft, fields, onSave, onReload);
  const pendingPhoto = useRef<{ plan: ProfileMediaUploadPlan; file: File } | null>(null);
  const [photoName, setPhotoName] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const actionInFlight = useRef(false);
  const linkedPlatforms = PLATFORMS.map((platform) => ({
    ...platform,
    accounts: connections.filter((connection) => platform.keys.includes(connection.platform)),
  })).filter((platform) => platform.accounts.length > 0);

  function updateAvatar(path: string) {
    const next = { ...fieldsRef.current, avatar_path: path };
    fieldsRef.current = next;
    setFields(next);
    autosave.update(next);
  }

  async function retryDraftSave() {
    if (busy || actionInFlight.current) return;
    actionInFlight.current = true;
    setBusy(true);
    try {
      if (autosave.status === "conflict") {
        await autosave.applyChangesToLatestDraft();
        const next = autosave.currentFields();
        fieldsRef.current = next;
        setFields(next);
      } else await autosave.flush();
      setError(null);
    } catch {
      setError("Draft save failed. Retry again.");
    } finally {
      actionInFlight.current = false;
      setBusy(false);
    }
  }

  async function selectPhoto(file: File | undefined) {
    if (!file || busy || actionInFlight.current) return;
    try {
      pendingPhoto.current = { plan: createProfileMediaUploadPlan(draft.profile_id, "creator", file), file };
    } catch (cause) {
      pendingPhoto.current = null;
      setError(cause instanceof Error ? cause.message : "Choose a JPEG, PNG, or WebP image under 5 MB.");
      return;
    }
    await uploadPendingPhoto();
  }

  async function uploadPendingPhoto() {
    const pending = pendingPhoto.current;
    if (!pending || busy || actionInFlight.current) return;
    actionInFlight.current = true;
    setBusy(true);
    setError(null);
    try {
      const path = await onUploadPhoto(pending.plan, pending.file);
      updateAvatar(path);
      setPhotoName(pending.file.name);
      pendingPhoto.current = null;
    } catch (cause) {
      setError(cause instanceof Error ? cause.message : "Couldn’t upload your photo. Retry with the same file.");
    } finally {
      actionInFlight.current = false;
      setBusy(false);
    }
  }

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (busy || actionInFlight.current) return;
    actionInFlight.current = true;
    setBusy(true);
    setError(null);
    try {
      const next = { ...fieldsRef.current, current_screen: "CON-ONB-002" as const };
      fieldsRef.current = next;
      autosave.update(next);
      const saved = await autosave.flush();
      if (saved.current_screen !== "CON-ONB-002") throw new Error("Draft confirmation failed.");
      onSaved(saved);
    } catch {
      setError("Couldn’t save. Retry to continue.");
    } finally {
      actionInFlight.current = false;
      setBusy(false);
    }
  }

  async function goBack() {
    if (busy || actionInFlight.current) return;
    actionInFlight.current = true;
    setBusy(true);
    setError(null);
    try {
      await autosave.flush();
      onBack();
    } catch {
      setError("Couldn’t save. Retry before going back.");
    } finally {
      actionInFlight.current = false;
      setBusy(false);
    }
  }

  async function connectYouTube() {
    if (busy || actionInFlight.current) return;
    actionInFlight.current = true;
    setBusy(true);
    setError(null);
    try {
      await autosave.flush();
      onConnectYouTube();
    } catch {
      setError("Couldn’t save your draft. Retry before connecting an account.");
      actionInFlight.current = false;
      setBusy(false);
    }
  }

  return (
    <main className={`brand-business brand-business--${appearance} ${styles.shell}`} data-setup-step="creator-1" aria-labelledby="creator-accounts-title">
      <div className="brand-business__inner">
        <button className="brand-business__back" type="button" disabled={busy} onClick={() => { void goBack(); }}>← Back</button>
        <Image className="brand-business__wordmark" src="/cosign-wordmark-aligned.png" alt="Cosign" width={2100} height={540} priority />
        <p className="brand-business__step">Creator setup · 1 of 5</p>
        <h1 id="creator-accounts-title">Your profile</h1>
        <form onSubmit={submit} onBlur={() => { void autosave.flush().catch(() => {}); }}>
          <div className="brand-business__field">
            <label htmlFor="creator-accounts-name">Display name</label>
            <input id="creator-accounts-name" value={displayName} readOnly />
          </div>
          <div className="brand-business__field">
            <label htmlFor="creator-accounts-handle">Cosign handle</label>
            <input id="creator-accounts-handle" value={`@${handle}`} readOnly />
          </div>
          <div className="brand-business__field">
            <span className="brand-business__field-label">Profile photo <span>Optional</span></span>
            <label className="brand-business__upload">
              <input id="creator-accounts-photo" type="file" accept="image/jpeg,image/png,image/webp" disabled={busy}
                aria-describedby="creator-accounts-photo-hint"
                onChange={(event) => {
                  const file = event.target.files?.[0];
                  event.target.value = "";
                  void selectPhoto(file);
                }} />
              <span className="brand-business__upload-mark" aria-hidden="true">+</span>
              <span>{fields.avatar_path ? "Change saved photo" : "Choose a photo"}</span>
            </label>
            <p id="creator-accounts-photo-hint" className="brand-business__hint">
              {busy ? "Uploading and registering your photo…" : photoName ? `${photoName} saved` : fields.avatar_path ? "Photo saved to this draft" : "JPEG, PNG, or WebP · under 5 MB"}
            </p>
            {pendingPhoto.current && error && <button className="brand-business__retry" type="button" disabled={busy}
              onClick={() => { void uploadPendingPhoto(); }}>Retry photo upload</button>}
          </div>
          <fieldset className="brand-business__fieldset">
            <legend>Social accounts</legend>
            <div className="creator-accounts__list">
              {linkedPlatforms.map((platform) => <div className="creator-accounts__row" key={platform.label}>
                <span>{platform.label}</span>
                <span>{platform.accounts.map((account) =>
                  `${account.display_handle ?? "Account"} · ${connectionStatus(account)}`).join("; ")}</span>
              </div>)}
            </div>
            {canConnectYouTube && <button className="brand-business__retry" type="button" disabled={busy}
              onClick={() => { void connectYouTube(); }}>Connect YouTube</button>}
            {linkedPlatforms.length === 0 && !canConnectYouTube && <p className="brand-business__hint">Account linking is currently unavailable.</p>}
          </fieldset>
          {error && <p className="brand-business__error" role="alert">{error}</p>}
          <p className="brand-business__save-status" role="status">{autosave.status === "saved" ? "Saved" : autosave.status === "saving" ? "Saving…" : autosave.status === "conflict" ? "Draft changed elsewhere" : autosave.status === "error" ? "Couldn’t save" : "Unsaved changes"}</p>
          {(autosave.status === "error" || autosave.status === "conflict") && <button className="brand-business__retry" type="button" disabled={busy}
            onClick={() => { void retryDraftSave(); }}>{autosave.status === "conflict" ? "Apply my changes" : "Retry draft save"}</button>}
          <button className="brand-business__continue" type="submit" disabled={busy}>{busy ? "Saving…" : "Continue"}</button>
        </form>
      </div>
    </main>
  );
}
