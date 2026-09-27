"use client";

import Image from "next/image";
import { useRef, useState, type FormEvent } from "react";
import { useDraftAutosave } from "@/lib/use-draft-autosave";
import type { CreatorDraft, CreatorDraftFields } from "@/lib/supabase/onboarding-drafts";
import type { CreatorSocialConnection } from "@/lib/supabase/applications";
import { createProfileMediaUploadPlan, type ProfileMediaUploadPlan } from "@/lib/supabase/profile-media";
import type { OnboardingAppearance } from "./appearance-choice";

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
  onSaved: (draft: CreatorDraft) => void;
  onBack: () => void;
};

export function CreatorAccountsStep({ appearance, displayName, handle, connections, draft, onUploadPhoto, onSave, onSaved, onBack }: Props) {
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
  const autosave = useDraftAutosave(draft, fields, onSave);
  const pendingPhoto = useRef<{ plan: ProfileMediaUploadPlan; file: File } | null>(null);
  const [photoName, setPhotoName] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);

  function updateAvatar(path: string) {
    const next = { ...fieldsRef.current, avatar_path: path };
    fieldsRef.current = next;
    setFields(next);
    autosave.update(next);
  }

  async function selectPhoto(file: File | undefined) {
    if (!file || busy) return;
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
    if (!pending || busy) return;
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
      setBusy(false);
    }
  }

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (busy) return;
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
      setError("Couldn’t save this step. Your entries are still here. Retry before continuing.");
    } finally {
      setBusy(false);
    }
  }

  async function goBack() {
    if (busy) return;
    setBusy(true);
    setError(null);
    try {
      await autosave.flush();
      onBack();
    } catch {
      setError("Couldn’t save your latest changes. Retry the draft save before leaving this step.");
    } finally {
      setBusy(false);
    }
  }

  return (
    <main className={`brand-business brand-business--${appearance}`} aria-labelledby="creator-accounts-title">
      <div className="brand-business__inner">
        <button className="brand-business__back" type="button" disabled={busy} onClick={() => { void goBack(); }}>← Back</button>
        <Image className="brand-business__wordmark" src="/cosign-wordmark.png" alt="Cosign" width={500} height={140} priority />
        <p className="brand-business__step">Creator setup · 1 of 5</p>
        <h1 id="creator-accounts-title">Tell us about you</h1>
        <p className="brand-business__intro">Your public identity is saved to your Creator profile.</p>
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
            <legend>Your public social accounts</legend>
            <div className="creator-accounts__list">
              {PLATFORMS.map((platform) => {
                const accounts = connections.filter((connection) => platform.keys.includes(connection.platform));
                return <div className="creator-accounts__row" key={platform.label}>
                  <span>{platform.label}</span>
                  <span>{accounts.length ? accounts.map((account) =>
                    `${account.display_handle ?? "Account"} · ${connectionStatus(account)}`).join("; ") : "No account linked"}</span>
                </div>;
              })}
            </div>
            <p className="brand-business__hint">Social account linking isn’t available in this build. You can save your profile, but Creator setup can’t finish until a provider verifies account ownership.</p>
          </fieldset>
          {error && <p className="brand-business__error" role="alert">{error}</p>}
          <p className="brand-business__save-status" role="status">{autosave.status === "saved" ? "Draft saved" : autosave.status === "saving" ? "Saving draft…" : autosave.status === "error" ? "Draft couldn’t save. Your entries are still here." : "Unsaved changes"}</p>
          {autosave.status === "error" && <button className="brand-business__retry" type="button" disabled={busy}
            onClick={() => { void autosave.flush().then(() => setError(null)).catch(() => setError("Draft still couldn’t save. Retry again.")); }}>Retry draft save</button>}
          <button className="brand-business__continue" type="submit" disabled={busy}>{busy ? "Saving…" : "Continue"}</button>
        </form>
      </div>
    </main>
  );
}
