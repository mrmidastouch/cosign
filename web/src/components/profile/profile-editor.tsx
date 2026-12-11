"use client";

import Link from "next/link";
import { cloneElement, isValidElement, useCallback, useEffect, useMemo, useRef, useState, type FormEvent, type MouseEvent, type ReactElement, type ReactNode } from "react";
import { SignOutControl } from "@/components/auth/sign-out-control";
import { BrandBillingTrigger } from "@/components/brand/brand-billing";
import { PasswordRecoveryControl } from "@/components/profile/password-recovery-control";
import { DeskNavigation } from "@/components/desks/desk-navigation";
import { WorkspacePageHeading } from "@/components/desks/workspace-page-heading";
import { useProductAnalytics } from "@/components/analytics/product-analytics-provider";
import { createProfileEditorSaveGuard, isRetryableOwnerCheckError, isUnsentProfileConflict, withProfileSaveTimeout } from "@/lib/profile-editor-save-guard.mjs";
import {
  clearProfileSaveAttempt, profileSaveStorageKey, readBrandProfileSaveAttempt,
  readCreatorProfileSaveAttempt, storeProfileSaveAttempt, type ProfileSaveAttempt,
} from "@/lib/profile-save-attempt";
import { captureOwnerAccessToken, createOwnerAccessClient } from "@/lib/supabase/owner-access";
import { profileDraftKey, readProfileDraft, writeProfileDraft, clearProfileDraft, profileDraftDifferences, applyProfileDraftChoices } from "@/lib/profile-edit-draft";
import { CREATOR_NICHES, CREATIVE_SIGNATURE_TRAITS, creatorChoiceOptions, sameCreatorChoice } from "@/lib/creator-profile-options";
import { validateCreatorStep, validateIdentity } from "@/lib/onboarding-validation";
import {
  PROFILE_CAMPAIGN_TYPES,
  ProfileEditorError,
  loadMyBrandProfileForEdit,
  loadMyCreatorProfileForEdit,
  readConfirmedProfile,
  saveMyBrandProfile,
  saveMyCreatorProfile,
  type BrandEditableProfile,
  type BrandProfileSave,
  type CampaignType,
  type CreatorEditableProfile,
  type CreatorProfileSave,
} from "@/lib/supabase/profile-editor";
import { createBrowserSupabaseClient } from "@/lib/supabase/browser";
import layout from "./profile-editor.module.css";
import {
  createProfileMediaPreviewUrl,
  createProfileMediaUploadPlan,
  uploadAndRegisterProfileMedia,
  type ProfileMediaUploadPlan,
} from "@/lib/supabase/profile-media";
import type { CreatorDraftFields } from "@/lib/supabase/onboarding-drafts";

type SharedFields = {
  profile_id: string;
  handle: string;
  display_name: string;
  avatar_path: string | null;
  bio: string;
};

type CreatorFields = SharedFields & {
  experience: string;
  campaign_types: CampaignType[];
  niches: string[];
  creative_signature: string[];
  work_example_urls: string[];
};

type BrandFields = Omit<SharedFields, "avatar_path"> & {
  avatar_path: string;
  website: string;
  years_in_business: string;
  industry: string;
  about: string;
  campaign_types: CampaignType[];
  partnership_goal: string;
};

type Feedback = { kind: "status" | "error"; text: string } | null;
type SavePhase = "ready" | "saving" | "uncertain" | "conflict" | "readback";
function toCreatorFields(profile: CreatorProfileSave): CreatorFields {
  return {
    profile_id: profile.profile_id, handle: profile.handle,
    display_name: profile.display_name, avatar_path: profile.avatar_path,
    bio: profile.bio ?? "", experience: profile.experience,
    campaign_types: profile.campaign_types, niches: profile.niches,
    creative_signature: profile.creative_signature,
    work_example_urls: profile.work_example_urls,
  };
}

function toBrandFields(profile: BrandProfileSave): BrandFields {
  return {
    profile_id: profile.profile_id, handle: profile.handle,
    display_name: profile.display_name, avatar_path: profile.avatar_path,
    bio: profile.about ?? "", website: profile.website ?? "",
    years_in_business: String(profile.years_in_business), industry: profile.industry,
    about: profile.about ?? "", campaign_types: profile.campaign_types,
    partnership_goal: profile.partnership_goal ?? "",
  };
}

function focusFirstProfileIssue() {
  window.requestAnimationFrame(() => {
    const firstIssue = document.querySelector<HTMLElement>(
      ".profile-editor__field input[aria-invalid='true'], .profile-editor__field textarea[aria-invalid='true'], .profile-editor__list-row input[aria-invalid='true'], .profile-editor__fieldset[aria-invalid='true'] button:not(:disabled)",
    );
    if (!firstIssue) return;
    firstIssue.scrollIntoView({
      block: "center",
      behavior: window.matchMedia("(prefers-reduced-motion: reduce)").matches ? "auto" : "smooth",
    });
    firstIssue.focus({ preventScroll: true });
  });
}

function ProfileShell({ role, title, backHref, appearance = "system", appearanceHref,
  recoveryReady = false, recoverySiteOrigin = null, supportEnabled = false, billingEnabled = false,
  teamHref, workspaceId, navigationReady, identityName, hasUnsavedChanges = false, warnBeforeUnload, onDiscardDraft, children }: {
  role: "creator" | "brand";
  title: string;
  backHref: string;
  appearance?: "light" | "dark" | "system";
  appearanceHref?: string;
  recoveryReady?: boolean;
  recoverySiteOrigin?: string | null;
  supportEnabled?: boolean;
  billingEnabled?: boolean;
  teamHref?: string;
  workspaceId?: string;
  navigationReady?: Record<string, boolean>;
  identityName?: string;
  hasUnsavedChanges?: boolean;
  warnBeforeUnload?: () => boolean;
  onDiscardDraft?: () => void;
  children: ReactNode;
}) {
  useEffect(() => {
    if (!hasUnsavedChanges || !warnBeforeUnload) return;
    const onBeforeUnload = (event: BeforeUnloadEvent) => {
      if (!warnBeforeUnload()) return;
      event.preventDefault();
      event.returnValue = "";
    };
    window.addEventListener("beforeunload", onBeforeUnload);
    return () => window.removeEventListener("beforeunload", onBeforeUnload);
  }, [hasUnsavedChanges, warnBeforeUnload]);

  function confirmNavigation(event: MouseEvent<HTMLDivElement>) {
    if (!hasUnsavedChanges || event.defaultPrevented || event.button !== 0
        || event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) return;
    if (!(event.target instanceof Element)) return;
    const link = event.target.closest("a[href]");
    if (!(link instanceof HTMLAnchorElement) || link.hasAttribute("download")
        || (link.target && link.target !== "_self")) return;
    const destination = new URL(link.href, window.location.href);
    if (destination.origin !== window.location.origin) return;
    if (destination.pathname === window.location.pathname
        && destination.search === window.location.search) return;
    if (!window.confirm("Leave this page? Your unsaved profile changes will be lost.")) {
      event.preventDefault();
      event.stopPropagation();
    } else {
      onDiscardDraft?.();
    }
  }

  return <div onClickCapture={confirmNavigation} className={`role-desk role-desk--${role} role-desk--${appearance} profile-editor-page profile-editor-page--${appearance} ${layout.shell}`}>
    <header className="role-desk__header">
      <Link href="/" aria-label="Cosign home"><img src="/cosign-wordmark-aligned.png" alt="Cosign"/></Link>
      <span className="role-desk__role">{title}</span>
      {role === "creator" && <Link className="profile-editor__back" href={backHref}>Back to Desk</Link>}
    </header>
    <main className={`role-desk__main profile-editor ${layout.main}`} aria-labelledby="profile-editor-title">
      {children}
      <section className={`profile-editor__section ${layout.utility} ${layout.account}`} aria-labelledby="profile-account-heading">
        <h2 id="profile-account-heading">Account settings</h2>
        <div className={layout.accountGrid}>
          <div className={layout.accountGroup}>
            <h3>Sign-in</h3>
            <div className="profile-editor__password">
              <PasswordRecoveryControl ready={recoveryReady} siteOrigin={recoverySiteOrigin}/>
            </div>
            <SignOutControl destination="/" placement="inline"/>
          </div>
          <div className={layout.accountGroup}>
            <h3>Account and data</h3>
            <div className="profile-editor__support-links" aria-label="Account and policy links">
              {appearanceHref && <Link className="profile-editor__secondary" href={appearanceHref}>Appearance</Link>}
              {teamHref && <Link className="profile-editor__secondary" href={teamHref}>Team members</Link>}
              {role === "brand" && billingEnabled && <BrandBillingTrigger appearance={appearance}/>}
              <Link className="profile-editor__secondary" href="/settings/account">Account and data</Link>
              <Link className="profile-editor__secondary" href="/privacy">Privacy</Link>
              <Link className="profile-editor__secondary" href="/terms">Terms</Link>
              <Link className="profile-editor__secondary" href="/community-guidelines">Community guidelines</Link>
            </div>
          </div>
          <div className={layout.accountGroup}>
            <h3>Help</h3>
            <p className="profile-editor__hint">For account or campaign help, reach us on Discord.</p>
            <div className="profile-editor__support-links">
              <a className="profile-editor__secondary" href="https://discord.gg/GXcPAjk84h"
                target="_blank" rel="noopener noreferrer">Cosign Discord</a>
              {supportEnabled && <Link className="profile-editor__secondary" href="/app/support?mode=bug">Report a bug</Link>}
            </div>
          </div>
        </div>
      </section>
    </main>
    {role === "creator" && <DeskNavigation role="creator" current="Desk" identityName={identityName}/>}
    {role === "brand" && workspaceId && <DeskNavigation role="brand" current=""
      workspaceId={workspaceId} identityName={title} ready={navigationReady}/>}
  </div>;
}

function useProfileEditorSaveGuard(expectedUserId: string, scope: string) {
  const client = useMemo(() => createBrowserSupabaseClient(), []);
  const guard = useMemo(() => createProfileEditorSaveGuard(), []);
  const ownerClient = useCallback(async () => createOwnerAccessClient(
    await captureOwnerAccessToken(client, expectedUserId),
  ), [client, expectedUserId]);

  useEffect(() => {
    const { data: listener } = client.auth.onAuthStateChange((_event, session) => {
      if (session?.user.id.toLowerCase() === expectedUserId.toLowerCase()) return;
      guard.invalidate();
      window.location.reload();
    });
    return () => {
      guard.invalidate();
      listener.subscription.unsubscribe();
    };
  }, [client, expectedUserId, guard, scope]);

  return { client, guard, ownerClient };
}

function restoreProfileImage(
  path: string | null, prefix: string,
  ownerClient: () => Promise<ReturnType<typeof createOwnerAccessClient>>,
  show: (url: string) => void,
) {
  if (!path?.startsWith(prefix)) return;
  void ownerClient().then((client) => createProfileMediaPreviewUrl(client, path))
    .then(show).catch(() => { /* The exact save can still be retried. */ });
}

function Field({ label, hint, issue, htmlFor, children }: {
  label: string;
  hint?: string;
  issue?: string;
  htmlFor?: string;
  children: ReactNode;
}) {
  const describedBy = issue ? `${htmlFor}-error` : hint ? `${htmlFor}-hint` : undefined;
  const canDescribeControl = isValidElement(children)
    && (children.type === "input" || children.type === "textarea");
  const control = canDescribeControl
    ? cloneElement(children as ReactElement<{
      "aria-invalid"?: boolean;
      "aria-describedby"?: string;
    }>, {
      "aria-invalid": issue ? true : undefined,
      "aria-describedby": describedBy,
    })
    : children;
  return <div className="profile-editor__field">
    {htmlFor ? <label htmlFor={htmlFor}>{label}</label> : <span className="profile-editor__label">{label}</span>}
    {control}
    {issue ? <p id={htmlFor ? `${htmlFor}-error` : undefined} className="profile-editor__field-error">{issue}</p>
      : hint ? <p id={htmlFor ? `${htmlFor}-hint` : undefined} className="profile-editor__hint">{hint}</p> : null}
  </div>;
}

function CampaignTypePicker({ selected, onChange, disabled, issue }: {
  selected: CampaignType[];
  onChange: (next: CampaignType[]) => void;
  disabled: boolean;
  issue?: string;
}) {
  return <fieldset className="profile-editor__fieldset" aria-invalid={issue ? true : undefined}
    aria-describedby={issue ? "profile-campaign-error" : undefined}>
    <legend>Campaign types</legend>
    <p className="profile-editor__hint">Select the campaign formats you accept.</p>
    <div className="profile-editor__chips">
      {PROFILE_CAMPAIGN_TYPES.map(({ value, label }) => {
        const active = selected.includes(value);
        return <button key={value} type="button" aria-pressed={active} disabled={disabled}
          className={active ? "profile-editor__chip is-selected" : "profile-editor__chip"}
          onClick={() => onChange(active
            ? selected.filter((item) => item !== value) : [...selected, value])}>
          {label}<span aria-hidden="true">{active ? " ✓" : " +"}</span>
        </button>;
      })}
    </div>
    {issue && <p id="profile-campaign-error" className="profile-editor__field-error">{issue}</p>}
  </fieldset>;
}

function AvatarField({ profileId, kind, path, previewUrl, required, busy,
  ownerClient, guard,
  onChange, onUploadingChange }: {
  profileId: string;
  kind: "creator" | "brand";
  path: string | null;
  previewUrl: string | null;
  required: boolean;
  busy: boolean;
  ownerClient: () => Promise<ReturnType<typeof createOwnerAccessClient>>;
  guard: ReturnType<typeof createProfileEditorSaveGuard>;
  onChange: (path: string, previewUrl: string) => void;
  onUploadingChange: (uploading: boolean) => void;
}) {
  const fileRef = useRef<HTMLInputElement>(null);
  const pendingRef = useRef<{ plan: ProfileMediaUploadPlan; file: File } | null>(null);
  const mountedRef = useRef(true);
  const uploadScope = `${kind}:${profileId}`;
  const uploadScopeRef = useRef(uploadScope);
  const previousUploadScopeRef = useRef(uploadScope);
  uploadScopeRef.current = uploadScope;
  const [uploading, setUploading] = useState(false);
  const [error, setError] = useState<string | null>(null);

  useEffect(() => {
    mountedRef.current = true;
    return () => { mountedRef.current = false; };
  }, []);
  useEffect(() => {
    if (previousUploadScopeRef.current === uploadScope) return;
    previousUploadScopeRef.current = uploadScope;
    pendingRef.current = null;
    setUploading(false);
    setError(null);
    onUploadingChange(false);
  }, [onUploadingChange, uploadScope]);

  async function uploadPending() {
    const pending = pendingRef.current;
    if (!pending || uploading || busy) return;
    const requestScope = uploadScope;
    const uploadGeneration = guard.capture();
    setUploading(true);
    onUploadingChange(true);
    setError(null);
    try {
      const scopedClient = await ownerClient();
      if (!guard.isCurrent(uploadGeneration)
          || !mountedRef.current || uploadScopeRef.current !== requestScope) return;
      const savedPath = await uploadAndRegisterProfileMedia(scopedClient, pending.plan, pending.file);
      if (!guard.isCurrent(uploadGeneration)
          || !mountedRef.current || uploadScopeRef.current !== requestScope) return;
      const signedUrl = await createProfileMediaPreviewUrl(scopedClient, savedPath);
      if (!guard.isCurrent(uploadGeneration)
          || !mountedRef.current || uploadScopeRef.current !== requestScope) return;
      onChange(savedPath, signedUrl);
      pendingRef.current = null;
    } catch {
      if (guard.isCurrent(uploadGeneration)
          && mountedRef.current && uploadScopeRef.current === requestScope) {
        setError("The image could not be confirmed. Retry the same upload.");
      }
    } finally {
      if (guard.isCurrent(uploadGeneration)
          && mountedRef.current && uploadScopeRef.current === requestScope) {
        setUploading(false);
        onUploadingChange(false);
      }
    }
  }

  function choose(file: File | undefined) {
    if (!file || busy || uploading) return;
    try {
      pendingRef.current = { plan: createProfileMediaUploadPlan(profileId, kind, file), file };
      setError(null);
      void uploadPending();
    } catch (cause) {
      setError(cause instanceof Error ? cause.message : "Choose a JPEG, PNG, or WebP image under 5 MB.");
    }
  }

  return <div className="profile-editor__avatar-row" aria-busy={uploading}>
    <div className="profile-editor__avatar" role="img"
      aria-label={path ? "Current profile image" : "No profile image selected"}>
      {previewUrl ? <img src={previewUrl} alt=""/> : kind === "brand"
        ? <svg viewBox="0 0 24 24" aria-hidden="true">
          <rect x="3" y="3" width="18" height="18" rx="3"/>
          <circle cx="8.5" cy="8.5" r="1.5"/>
          <path d="m4 17 5-5 3 3 2-2 6 6"/>
        </svg>
        : <span aria-hidden="true">C</span>}
    </div>
    <div className="profile-editor__avatar-actions">
      <input ref={fileRef} className="profile-editor__file" type="file"
        accept="image/jpeg,image/png,image/webp" aria-label={kind === "creator" ? "Upload a profile photo" : "Upload a brand logo"}
        disabled={busy || uploading} onChange={(event) => {
          const file = event.target.files?.[0];
          event.target.value = "";
          choose(file);
        }}/>
      <button type="button" className="profile-editor__secondary" disabled={busy || uploading}
        onClick={() => fileRef.current?.click()}>
        {uploading ? "Uploading…" : path ? (kind === "creator" ? "Change photo" : "Change logo") : (kind === "creator" ? "Add a photo" : "Add a logo")}
      </button>
      {kind === "creator" && path && <button type="button" className="profile-editor__text-button"
        disabled={busy || uploading} onClick={() => onChange("", "")}>Remove photo</button>}
      <p className="profile-editor__hint" role={uploading ? "status" : undefined}
        aria-live={uploading ? "polite" : undefined}>
        {uploading ? "Uploading image…" : <>JPEG, PNG or WebP · max 5 MB · {required ? "Required" : "Optional"}</>}
      </p>
      {error && <p className="profile-editor__field-error" role="alert">{error}
        {pendingRef.current && <button type="button" className="profile-editor__text-button"
          disabled={busy || uploading} onClick={() => { void uploadPending(); }}>Retry upload</button>}
      </p>}
    </div>
  </div>;
}

export function CreatorProfileEditor({ initial, initialAvatarUrl, expectedUserId, appearance = "system",
  appearanceHref, recoveryReady = false, recoverySiteOrigin = null, supportEnabled = false }: {
  initial: CreatorEditableProfile;
  initialAvatarUrl: string | null;
  expectedUserId: string;
  appearance?: "light" | "dark" | "system";
  appearanceHref?: string;
  recoveryReady?: boolean;
  recoverySiteOrigin?: string | null;
  supportEnabled?: boolean;
}) {
  const { client, guard, ownerClient } = useProfileEditorSaveGuard(expectedUserId, `creator:${initial.profile_id}`);
  const productAnalytics = useProductAnalytics();
  const [fields, setFields] = useState(() => toCreatorFields(initial));
  const [savedFields, setSavedFields] = useState(() => toCreatorFields(initial));
  const [avatarUrl, setAvatarUrl] = useState(initialAvatarUrl);
  const avatarPreviewGeneration = useRef(0);
  const [avatarUploading, setAvatarUploading] = useState(false);
  const [revision, setRevision] = useState(initial.profile_revision);
  const [phase, setPhase] = useState<SavePhase>("ready");
  const [feedback, setFeedback] = useState<Feedback>(null);
  const handleAvatarUploading = useCallback((uploading: boolean) => {
    setAvatarUploading(uploading);
    if (uploading) setFeedback(null);
  }, []);
  const [issues, setIssues] = useState<Record<string, string>>({});
  const pendingKey = profileSaveStorageKey(expectedUserId, initial.profile_id);
  const draftKey = profileDraftKey(pendingKey);
  const [draftLoaded, setDraftLoaded] = useState(false);
  const [reviewStaleDraft, setReviewStaleDraft] = useState(false);
  const pendingRef = useRef<ProfileSaveAttempt<CreatorProfileSave> | null>(null);
  const saveInFlightRef = useRef(false);
  const locked = phase !== "ready";
  const dirty = JSON.stringify(fields) !== JSON.stringify(savedFields);
  const ownerGeneration = guard.capture();

  useEffect(() => {
    const attempt = readCreatorProfileSaveAttempt(pendingKey, initial.profile_id);
    if (!attempt) return;
    pendingRef.current = attempt;
    setFields(toCreatorFields(attempt));
    if (attempt.avatar_path !== initial.avatar_path) {
      setAvatarUrl(null);
      const generation = guard.capture();
      const previewGeneration = ++avatarPreviewGeneration.current;
      restoreProfileImage(attempt.avatar_path, `public-profile-media/${initial.profile_id}/`, ownerClient, (url) => {
        if (guard.isCurrent(generation) && avatarPreviewGeneration.current === previewGeneration && pendingRef.current?.requestId === attempt.requestId) setAvatarUrl(url);
      });
    }
    setPhase("uncertain");
    setFeedback({ kind: "status", text: "Previous save is awaiting confirmation." });
  }, [guard, initial.avatar_path, initial.profile_id, ownerClient, pendingKey]);

  useEffect(() => {
    try {
      // Never replace an uncertain save with an unsubmitted draft.
      if (!readCreatorProfileSaveAttempt(pendingKey, initial.profile_id)) {
        const draft = readProfileDraft(window.sessionStorage, draftKey, toCreatorFields(initial));
        if (draft) {
          setFields(draft.fields);
          if (draft.fields.avatar_path !== initial.avatar_path) {
            setAvatarUrl(null);
            const generation = guard.capture();
            const previewGeneration = ++avatarPreviewGeneration.current;
            restoreProfileImage(draft.fields.avatar_path, `public-profile-media/${initial.profile_id}/`, ownerClient, (url) => {
              if (guard.isCurrent(generation) && avatarPreviewGeneration.current === previewGeneration) setAvatarUrl(url);
            });
          }
          if (draft.revision !== initial.profile_revision) {
            setPhase("conflict");
            setReviewStaleDraft(true);
            setFeedback({ kind: "error", text: "Your restored edit is based on an older profile. Compare the differences before continuing." });
          } else {
            setFeedback({ kind: "status", text: "Your unsaved profile changes were restored." });
          }
        }
      }
    } catch { /* Storage can be unavailable. */ }
    setDraftLoaded(true);
  // Initial profile and scope are pinned by the route's component key.
  // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [draftKey]);

  useEffect(() => {
    if (!draftLoaded || phase !== "ready") return;
    try {
      if (dirty) writeProfileDraft(window.sessionStorage, draftKey, revision, fields);
      else clearProfileDraft(window.sessionStorage, draftKey);
    } catch { /* Editing still works without storage. */ }
  }, [dirty, draftKey, draftLoaded, fields, phase, revision]);

  function discardDraft() {
    try { clearProfileDraft(window.sessionStorage, draftKey); } catch { /* Storage can be unavailable. */ }
  }

  function set<K extends keyof CreatorFields>(key: K, value: CreatorFields[K]) {
    setFields((previous) => ({ ...previous, [key]: value }));
    setIssues((previous) => Object.fromEntries(
      Object.entries(previous).filter(([field]) => field !== key && !field.startsWith(`${key}.`)),
    ));
    setFeedback(null);
  }

  function updateList(key: "niches" | "creative_signature" | "work_example_urls", index: number, value: string) {
    const items = [...fields[key]];
    items[index] = value;
    set(key, items as CreatorFields[typeof key]);
  }

  async function performSave(attempt: ProfileSaveAttempt<CreatorProfileSave>) {
    // The phase state disables the form after React commits. This synchronous
    // lock also closes the same-tick double-submit window before that render.
    if (saveInFlightRef.current) return;
    saveInFlightRef.current = true;
    pendingRef.current = attempt;
    discardDraft();
    storeProfileSaveAttempt(pendingKey, attempt);
    const generation = guard.capture();
    setPhase("saving");
    setFeedback(null);
    try {
      const { data: owner, error: ownerError } = await withProfileSaveTimeout(client.auth.getUser());
      if (!guard.isCurrent(generation)) return;
      if (isRetryableOwnerCheckError(ownerError)) throw new ProfileEditorError("retryable");
      if (ownerError || owner.user?.id.toLowerCase() !== expectedUserId.toLowerCase()) {
        guard.invalidate();
        window.location.reload();
        return;
      }
      const scopedClient = await withProfileSaveTimeout(ownerClient());
      if (!guard.isCurrent(generation)) return;
      const readCurrent = () => loadMyCreatorProfileForEdit(scopedClient, attempt.profile_id);
      const observed = await withProfileSaveTimeout(readConfirmedProfile(readCurrent, attempt.expectedRevision));
      if (!guard.isCurrent(generation)) return;
      if (!observed) throw new ProfileEditorError("retryable");
      // A new attempt cannot have committed yet. An uncertain attempt must
      // still replay its original ID: the newer revision may be its own save.
      if (isUnsentProfileConflict(phase, observed.profile_revision, attempt.expectedRevision)) {
        throw new ProfileEditorError("conflict");
      }
      const confirmedRevision = await withProfileSaveTimeout(saveMyCreatorProfile(scopedClient, attempt));
      if (!guard.isCurrent(generation)) return;
      const current = await withProfileSaveTimeout(readConfirmedProfile(readCurrent, confirmedRevision));
      if (!guard.isCurrent(generation)) return;
      const currentAvatarUrl = current && (current.avatar_path !== fields.avatar_path || (current.avatar_path && !avatarUrl))
        ? current.avatar_path ? await withProfileSaveTimeout(createProfileMediaPreviewUrl(scopedClient, current.avatar_path)).catch(() => null) : null
        : avatarUrl;
      const { data: savedOwner, error: savedOwnerError } = await withProfileSaveTimeout(client.auth.getUser());
      if (!guard.isCurrent(generation)) return;
      if (isRetryableOwnerCheckError(savedOwnerError)) throw new ProfileEditorError("retryable");
      if (savedOwnerError || savedOwner.user?.id.toLowerCase() !== expectedUserId.toLowerCase()) {
        guard.invalidate();
        window.location.reload();
        return;
      }
      productAnalytics?.track("profile_saved");
      pendingRef.current = null;
      clearProfileSaveAttempt(pendingKey, attempt.requestId);
      if (!current) {
        setPhase("readback");
        setFeedback({ kind: "status", text: "Saved. Reload the latest profile to continue editing." });
        return;
      }
      setRevision(current.profile_revision);
      avatarPreviewGeneration.current++;
      setAvatarUrl(currentAvatarUrl);
      const saved = toCreatorFields(current);
      setFields(saved);
      setSavedFields(saved);
      setPhase("ready");
      setFeedback({ kind: "status", text: current.profile_revision > confirmedRevision
        ? "Save confirmed. A newer profile edit is shown." : "Your profile is up to date." });
    } catch (cause) {
      if (!guard.isCurrent(generation)) return;
      const error = cause instanceof ProfileEditorError ? cause : new ProfileEditorError("retryable");
      if (error.operation === "retryable") {
        setPhase("uncertain");
        setFeedback({ kind: "error", text: error.message });
        return;
      }
      pendingRef.current = null;
      clearProfileSaveAttempt(pendingKey, attempt.requestId);
      if (error.operation === "conflict") {
        setPhase("conflict");
        setFeedback({ kind: "error", text: error.message });
      } else {
        setPhase("ready");
        setFeedback({ kind: "error", text: error.operation === "unavailable"
          ? "This Creator profile is no longer available to this account."
          : error.operation === "handle-unavailable"
            ? error.message
          : "The server could not save these details. Check your handle, required fields and links." });
      }
    } finally {
      saveInFlightRef.current = false;
    }
  }

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (phase === "uncertain" && pendingRef.current) {
      await performSave(pendingRef.current);
      return;
    }
    if (phase !== "ready") return;
    if (avatarUploading) return;
    const normalized = {
      ...fields, handle: fields.handle.trim(), display_name: fields.display_name.trim(),
      experience: fields.experience.trim(), niches: fields.niches.map((item) => item.trim()),
      creative_signature: fields.creative_signature.map((item) => item.trim()),
      work_example_urls: fields.work_example_urls.map((item) => item.trim()),
    };
    const draft: CreatorDraftFields = {
      current_screen: "CON-ONB-005", avatar_path: fields.avatar_path || null,
      experience: normalized.experience, campaign_types: fields.campaign_types,
      bio: fields.bio.trim() || null, niches: normalized.niches,
      creative_signature: normalized.creative_signature,
      work_example_urls: normalized.work_example_urls,
    };
    const validation = [
      ...validateIdentity({ handle: normalized.handle, displayName: normalized.display_name }),
      ...validateCreatorStep(draft, "CON-ONB-005"),
    ];
    setIssues(Object.fromEntries(validation.map(({ field, message }) => [field, message])));
    if (validation.length) {
      setFeedback({ kind: "error", text: "Review the highlighted fields." });
      focusFirstProfileIssue();
      return;
    }
    setFeedback(null);
    const attempt: ProfileSaveAttempt<CreatorProfileSave> = {
      ...fields, handle: normalized.handle, display_name: normalized.display_name,
      avatar_path: fields.avatar_path || null, bio: fields.bio.trim() || null,
      experience: normalized.experience, niches: normalized.niches,
      creative_signature: normalized.creative_signature,
      work_example_urls: normalized.work_example_urls,
      expectedRevision: revision, requestId: crypto.randomUUID(),
    };
    await performSave(attempt);
  }

  const nicheOptions = creatorChoiceOptions(CREATOR_NICHES, fields.niches);
  const traitOptions = creatorChoiceOptions(CREATIVE_SIGNATURE_TRAITS, fields.creative_signature);

  return <ProfileShell role="creator" title="Creator profile" backHref="/app/creator/desk"
    appearance={appearance} appearanceHref={appearanceHref} recoveryReady={recoveryReady}
    recoverySiteOrigin={recoverySiteOrigin} supportEnabled={supportEnabled} identityName={savedFields.display_name}
    hasUnsavedChanges={dirty || avatarUploading}
    warnBeforeUnload={phase === "ready" ? () => guard.isCurrent(ownerGeneration) : undefined}
    onDiscardDraft={discardDraft}>
    <WorkspacePageHeading id="profile-editor-title" className={layout.pageHeading} title="Edit your profile"/>
    <div className={layout.visibilitySummary} role="group" aria-label="Public profile and verification">
      <div className={layout.visibilityItem}>
        <strong>Public profile</strong>
        <p>Your saved details appear to Brands.</p>
      </div>
      <div className={layout.visibilityItem}>
        <strong>Verified accounts</strong>
        <p>Only active, verified accounts appear publicly.</p>
        <Link className={layout.visibilityLink} href="/app/creator/profile/accounts">
          Connected accounts <span aria-hidden="true">→</span>
        </Link>
      </div>
    </div>
    <form className={`profile-editor__form ${layout.form}`} aria-busy={phase === "saving" || avatarUploading}
      onSubmit={(event) => { void submit(event); }}>
      {reviewStaleDraft && <StaleDraftReview current={savedFields} draft={fields} role="creator"
        currentAvatarUrl={initialAvatarUrl} draftAvatarUrl={avatarUrl}
        onApply={(next) => {
          setFields(next);
          setReviewStaleDraft(false);
          setPhase("ready");
          setFeedback({ kind: "status", text: "Review your choices, then save when ready." });
          const previewGeneration = ++avatarPreviewGeneration.current;
          setAvatarUrl(next.avatar_path === initial.avatar_path ? initialAvatarUrl : null);
          if (next.avatar_path && next.avatar_path !== initial.avatar_path) {
            const generation = guard.capture();
            restoreProfileImage(next.avatar_path, `public-profile-media/${initial.profile_id}/`, ownerClient, (url) => {
              if (guard.isCurrent(generation) && avatarPreviewGeneration.current === previewGeneration) setAvatarUrl(url);
            });
          }
        }}/>}
      <section className={`profile-editor__section ${layout.identity}`} aria-labelledby="creator-identity-heading">
        <h2 id="creator-identity-heading">Identity</h2>
        <AvatarField profileId={fields.profile_id} kind="creator" path={fields.avatar_path}
          ownerClient={ownerClient} guard={guard}
          previewUrl={avatarUrl} required={false} busy={locked}
          onChange={(path, preview) => { avatarPreviewGeneration.current++; set("avatar_path", path || null); setAvatarUrl(preview || null); }}
          onUploadingChange={handleAvatarUploading}/>
        <Field label="Display name" htmlFor="creator-profile-name" issue={issues.displayName}>
          <input id="creator-profile-name" value={fields.display_name} disabled={locked} autoComplete="name"
            onChange={(event) => set("display_name", event.target.value)}/>
        </Field>
        <Field label="Creator handle" htmlFor="creator-profile-handle" issue={issues.handle}
          hint="Used in your public profile URL.">
          <div className="profile-editor__handle"><span aria-hidden="true">@</span><input id="creator-profile-handle" value={fields.handle} disabled={locked}
            aria-invalid={issues.handle ? true : undefined}
            aria-describedby={issues.handle ? "creator-profile-handle-error" : undefined}
            autoCapitalize="none" autoComplete="username" onChange={(event) => set("handle", event.target.value)}/></div>
        </Field>
      </section>

      <section className={`profile-editor__section ${layout.details}`} aria-labelledby="creator-profile-heading">
        <h2 id="creator-profile-heading">About</h2>
        <Field label="About you (optional)" htmlFor="creator-profile-bio">
          <textarea id="creator-profile-bio" rows={5} value={fields.bio} disabled={locked}
            onChange={(event) => set("bio", event.target.value)}/>
        </Field>
        <Field label="Your experience" htmlFor="creator-profile-experience" issue={issues.experience}>
          <textarea id="creator-profile-experience" rows={4} value={fields.experience} disabled={locked}
            onChange={(event) => set("experience", event.target.value)}/>
        </Field>
      </section>

      <section className={`profile-editor__section ${layout.wide} ${layout.preferencesSection}`} aria-labelledby="creator-style-heading">
        <div className={layout.sectionHeading}>
          <h2 id="creator-style-heading">Work preferences</h2>
          <p className="profile-editor__hint">Choose the work, niches, and traits that fit you.</p>
        </div>
        <div className={layout.preferenceGrid}>
          <CampaignTypePicker selected={fields.campaign_types} disabled={locked}
            issue={issues.campaign_types} onChange={(next) => set("campaign_types", next)}/>
          <ChoicePicker title="Niches" options={nicheOptions} selected={fields.niches}
            max={5} minimum={1} disabled={locked}
            errorId="creator-profile-niches-error" issue={issues.niches} onChange={(next) => set("niches", next)}/>
          <ChoicePicker title="Creative signature" options={traitOptions} selected={fields.creative_signature}
            max={5} minimum={3} disabled={locked}
            errorId="creator-profile-signature-error" issue={issues.creative_signature} onChange={(next) => set("creative_signature", next)}/>
          <ListEditor title="Work examples" rows={fields.work_example_urls} placeholder="https://"
            countHint="3–6 links required." disabled={locked}
            issue={issues.work_example_urls || Object.entries(issues).find(([key]) => key.startsWith("work_example_urls."))?.[1]}
            onChange={(index, value) => updateList("work_example_urls", index, value)}
            onAdd={() => set("work_example_urls", [...fields.work_example_urls, ""])}
            onRemove={(index) => set("work_example_urls", fields.work_example_urls.filter((_, item) => item !== index))}/>
        </div>
      </section>

      <SaveControls phase={phase} feedback={feedback} dirty={dirty} avatarUploading={avatarUploading}
        onReload={() => { discardDraft(); window.location.reload(); }}
        nextHref={savedFields.handle.trim()
          ? `/profiles/${encodeURIComponent(savedFields.handle.trim())}` : undefined}
        copyProfileHref={savedFields.handle.trim()
          ? `/profiles/${encodeURIComponent(savedFields.handle.trim())}` : undefined}
        nextLabel="View saved public profile"/>
    </form>
  </ProfileShell>;
}

function ChoicePicker({ title, options, selected, minimum, max, disabled, issue, errorId, onChange }: {
  title: string; options: string[]; selected: string[];
  minimum: number; max: number; disabled: boolean; issue?: string;
  errorId: string;
  onChange: (next: string[]) => void;
}) {
  return <fieldset className="profile-editor__fieldset" aria-invalid={issue ? true : undefined}
    aria-describedby={issue ? errorId : undefined}>
    <legend>{title}</legend><p className="profile-editor__hint">{selected.length}/{max} selected · at least {minimum}</p>
    <div className="profile-editor__chips">
      {options.map((item) => {
        const active = selected.some((value) => sameCreatorChoice(value, item));
        const blocked = !active && selected.length >= max;
        return <button key={item} type="button" aria-pressed={active} disabled={disabled || blocked}
          className={active ? "profile-editor__chip is-selected" : "profile-editor__chip"}
          onClick={() => {
            if (active) onChange(selected.filter((value) => !sameCreatorChoice(value, item)));
            else if (!blocked) onChange([...selected, item]);
          }}><span className="profile-editor__chip-label">{item}</span>
          <span aria-hidden="true">{active ? "✓" : "+"}</span></button>;
      })}
    </div>
    {issue && <p id={errorId} className="profile-editor__field-error">{issue}</p>}
    {selected.length < minimum && <span className="profile-editor__sr-only">At least {minimum} selection(s) required.</span>}
  </fieldset>;
}

function ListEditor({ title, rows, placeholder, countHint, disabled, issue, onChange, onAdd, onRemove }: {
  title: string; rows: string[]; placeholder: string; countHint: string; disabled: boolean;
  issue?: string; onChange: (index: number, value: string) => void;
  onAdd: () => void; onRemove: (index: number) => void;
}) {
  const id = title.toLowerCase().replace(/[^a-z0-9]+/g, "-").replace(/^-|-$/g, "");
  return <fieldset className="profile-editor__fieldset" aria-invalid={issue ? true : undefined}
    aria-describedby={issue ? `profile-list-${id}-error` : undefined}>
    <legend>{title}</legend><p className="profile-editor__hint">{countHint}</p>
    <div className="profile-editor__rows">
      {rows.map((row, index) => <div className="profile-editor__list-row" key={index}>
        <label className="profile-editor__sr-only" htmlFor={`profile-list-${id}-${index}`}>{title} link {index + 1}</label>
        <input id={`profile-list-${id}-${index}`} type="url" inputMode="url" placeholder={placeholder}
          value={row} disabled={disabled} aria-invalid={issue ? true : undefined}
          aria-describedby={issue ? `profile-list-${id}-error` : undefined}
          onChange={(event) => onChange(index, event.target.value)}/>
        <button type="button" className="profile-editor__remove" aria-label={`Remove ${title.toLowerCase()} ${index + 1}`}
          disabled={disabled || rows.length <= 3} onClick={() => onRemove(index)}>−</button>
      </div>)}
    </div>
    {rows.length < 6 && <button type="button" className="profile-editor__text-button"
      disabled={disabled} onClick={onAdd}>+ Add another link</button>}
    {issue && <p id={`profile-list-${id}-error`} className="profile-editor__field-error">{issue}</p>}
  </fieldset>;
}

export function BrandProfileEditor({ initial, initialAvatarUrl, expectedUserId, workspaceId, workspaceName,
  navigationReady, appearance = "system", appearanceHref, recoveryReady = false,
  recoverySiteOrigin = null, supportEnabled = false, billingEnabled = false }: {
  initial: BrandEditableProfile;
  initialAvatarUrl: string | null;
  expectedUserId: string;
  workspaceId: string;
  workspaceName: string;
  navigationReady: Record<string, boolean>;
  appearance?: "light" | "dark" | "system";
  appearanceHref?: string;
  recoveryReady?: boolean;
  recoverySiteOrigin?: string | null;
  supportEnabled?: boolean;
  billingEnabled?: boolean;
}) {
  const { client, guard, ownerClient } = useProfileEditorSaveGuard(expectedUserId, `brand:${workspaceId}:${initial.profile_id}`);
  const productAnalytics = useProductAnalytics();
  const [fields, setFields] = useState(() => toBrandFields(initial));
  const [savedFields, setSavedFields] = useState(() => toBrandFields(initial));
  const [avatarUrl, setAvatarUrl] = useState(initialAvatarUrl);
  const avatarPreviewGeneration = useRef(0);
  const [avatarUploading, setAvatarUploading] = useState(false);
  const [revision, setRevision] = useState(initial.profile_revision);
  const [phase, setPhase] = useState<SavePhase>("ready");
  const [contact, setContact] = useState<Pick<BrandEditableProfile, "contact_email" | "work_email_verified">>(initial);
  const [feedback, setFeedback] = useState<Feedback>(null);
  const handleAvatarUploading = useCallback((uploading: boolean) => {
    setAvatarUploading(uploading);
    if (uploading) setFeedback(null);
  }, []);
  const [issues, setIssues] = useState<Record<string, string>>({});
  const pendingKey = profileSaveStorageKey(expectedUserId, initial.profile_id, workspaceId);
  const draftKey = profileDraftKey(pendingKey);
  const [draftLoaded, setDraftLoaded] = useState(false);
  const [reviewStaleDraft, setReviewStaleDraft] = useState(false);
  const pendingRef = useRef<ProfileSaveAttempt<BrandProfileSave> | null>(null);
  const saveInFlightRef = useRef(false);
  const locked = phase !== "ready";
  const dirty = JSON.stringify(fields) !== JSON.stringify(savedFields);
  const ownerGeneration = guard.capture();

  useEffect(() => {
    const attempt = readBrandProfileSaveAttempt(pendingKey, initial.profile_id);
    if (!attempt) return;
    pendingRef.current = attempt;
    setFields(toBrandFields(attempt));
    if (attempt.avatar_path !== initial.avatar_path) {
      setAvatarUrl(null);
      const generation = guard.capture();
      const previewGeneration = ++avatarPreviewGeneration.current;
      restoreProfileImage(attempt.avatar_path, `brand-public-media/${initial.profile_id}/`, ownerClient, (url) => {
        if (guard.isCurrent(generation) && avatarPreviewGeneration.current === previewGeneration && pendingRef.current?.requestId === attempt.requestId) setAvatarUrl(url);
      });
    }
    setPhase("uncertain");
    setFeedback({ kind: "status", text: "Previous save is awaiting confirmation." });
  }, [guard, initial.avatar_path, initial.profile_id, ownerClient, pendingKey]);

  useEffect(() => {
    try {
      // Never replace an uncertain save with an unsubmitted draft.
      if (!readBrandProfileSaveAttempt(pendingKey, initial.profile_id)) {
        const draft = readProfileDraft(window.sessionStorage, draftKey, toBrandFields(initial));
        if (draft) {
          setFields(draft.fields);
          if (draft.fields.avatar_path !== initial.avatar_path) {
            setAvatarUrl(null);
            const generation = guard.capture();
            const previewGeneration = ++avatarPreviewGeneration.current;
            restoreProfileImage(draft.fields.avatar_path, `brand-public-media/${initial.profile_id}/`, ownerClient, (url) => {
              if (guard.isCurrent(generation) && avatarPreviewGeneration.current === previewGeneration) setAvatarUrl(url);
            });
          }
          if (draft.revision !== initial.profile_revision) {
            setPhase("conflict");
            setReviewStaleDraft(true);
            setFeedback({ kind: "error", text: "Your restored edit is based on an older profile. Compare the differences before continuing." });
          } else {
            setFeedback({ kind: "status", text: "Your unsaved profile changes were restored." });
          }
        }
      }
    } catch { /* Storage can be unavailable. */ }
    setDraftLoaded(true);
  // Initial profile and scope are pinned by the route's component key.
  // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [draftKey]);

  useEffect(() => {
    if (!draftLoaded || phase !== "ready") return;
    try {
      if (dirty) writeProfileDraft(window.sessionStorage, draftKey, revision, fields);
      else clearProfileDraft(window.sessionStorage, draftKey);
    } catch { /* Editing still works without storage. */ }
  }, [dirty, draftKey, draftLoaded, fields, phase, revision]);

  function discardDraft() {
    try { clearProfileDraft(window.sessionStorage, draftKey); } catch { /* Storage can be unavailable. */ }
  }

  function set<K extends keyof BrandFields>(key: K, value: BrandFields[K]) {
    setFields((previous) => ({ ...previous, [key]: value }));
    setIssues((previous) => Object.fromEntries(
      Object.entries(previous).filter(([field]) => field !== key && !field.startsWith(`${key}.`)),
    ));
    setFeedback(null);
  }

  async function performSave(attempt: ProfileSaveAttempt<BrandProfileSave>) {
    if (saveInFlightRef.current) return;
    saveInFlightRef.current = true;
    pendingRef.current = attempt;
    discardDraft();
    storeProfileSaveAttempt(pendingKey, attempt);
    const generation = guard.capture();
    setPhase("saving");
    setFeedback(null);
    try {
      const { data: owner, error: ownerError } = await withProfileSaveTimeout(client.auth.getUser());
      if (!guard.isCurrent(generation)) return;
      if (isRetryableOwnerCheckError(ownerError)) throw new ProfileEditorError("retryable");
      if (ownerError || owner.user?.id.toLowerCase() !== expectedUserId.toLowerCase()) {
        guard.invalidate();
        window.location.reload();
        return;
      }
      const scopedClient = await withProfileSaveTimeout(ownerClient());
      if (!guard.isCurrent(generation)) return;
      const readCurrent = () => loadMyBrandProfileForEdit(scopedClient, attempt.profile_id);
      const observed = await withProfileSaveTimeout(readConfirmedProfile(readCurrent, attempt.expectedRevision));
      if (!guard.isCurrent(generation)) return;
      if (!observed) throw new ProfileEditorError("retryable");
      if (isUnsentProfileConflict(phase, observed.profile_revision, attempt.expectedRevision)) {
        throw new ProfileEditorError("conflict");
      }
      const confirmedRevision = await withProfileSaveTimeout(saveMyBrandProfile(scopedClient, attempt));
      if (!guard.isCurrent(generation)) return;
      const current = await withProfileSaveTimeout(readConfirmedProfile(readCurrent, confirmedRevision));
      if (!guard.isCurrent(generation)) return;
      const currentAvatarUrl = current && (current.avatar_path !== fields.avatar_path || (current.avatar_path && !avatarUrl))
        ? current.avatar_path ? await withProfileSaveTimeout(createProfileMediaPreviewUrl(scopedClient, current.avatar_path)).catch(() => null) : null
        : avatarUrl;
      const { data: savedOwner, error: savedOwnerError } = await withProfileSaveTimeout(client.auth.getUser());
      if (!guard.isCurrent(generation)) return;
      if (isRetryableOwnerCheckError(savedOwnerError)) throw new ProfileEditorError("retryable");
      if (savedOwnerError || savedOwner.user?.id.toLowerCase() !== expectedUserId.toLowerCase()) {
        guard.invalidate();
        window.location.reload();
        return;
      }
      productAnalytics?.track("profile_saved");
      pendingRef.current = null;
      clearProfileSaveAttempt(pendingKey, attempt.requestId);
      if (!current) {
        setPhase("readback");
        setFeedback({ kind: "status", text: "Saved. Reload the latest profile to continue editing." });
        return;
      }
      setRevision(current.profile_revision);
      avatarPreviewGeneration.current++;
      setAvatarUrl(currentAvatarUrl);
      setContact({ contact_email: current.contact_email, work_email_verified: current.work_email_verified });
      const saved = toBrandFields(current);
      setFields(saved);
      setSavedFields(saved);
      setPhase("ready");
      setFeedback({ kind: "status", text: current.profile_revision > confirmedRevision
        ? "Save confirmed. A newer profile edit is shown." : "Saved." });
    } catch (cause) {
      if (!guard.isCurrent(generation)) return;
      const error = cause instanceof ProfileEditorError ? cause : new ProfileEditorError("retryable");
      if (error.operation === "retryable") {
        setPhase("uncertain");
        setFeedback({ kind: "error", text: error.message });
        return;
      }
      pendingRef.current = null;
      clearProfileSaveAttempt(pendingKey, attempt.requestId);
      if (error.operation === "conflict") {
        setPhase("conflict");
        setFeedback({ kind: "error", text: error.message });
      } else {
        setPhase("ready");
        setFeedback({ kind: "error", text: error.operation === "unavailable"
          ? "This Brand profile is no longer available to this account."
          : error.operation === "handle-unavailable"
            ? error.message
          : "The server could not save these details. Check the handle, industry, years and website." });
      }
    } finally {
      saveInFlightRef.current = false;
    }
  }

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (phase === "uncertain" && pendingRef.current) {
      await performSave(pendingRef.current);
      return;
    }
    if (phase !== "ready") return;
    if (avatarUploading) return;
    const validation = validateIdentity({ handle: fields.handle, displayName: fields.display_name });
    const years = Number(fields.years_in_business);
    if (!fields.years_in_business.trim() || !Number.isInteger(years) || years < 0) {
      validation.push({ field: "years_in_business", message: "Enter zero or more whole years." });
    }
    if (!fields.industry.trim()) validation.push({ field: "industry", message: "Enter an industry or focus." });
    if (fields.website.trim()) {
      try {
        const url = new URL(fields.website);
        if (url.protocol !== "http:" && url.protocol !== "https:") throw new Error();
      } catch { validation.push({ field: "website", message: "Enter a web address starting with http:// or https://." }); }
    }
    if (!fields.campaign_types.length || new Set(fields.campaign_types).size !== fields.campaign_types.length) {
      validation.push({ field: "campaign_types", message: "Choose at least one campaign type." });
    }
    setIssues(Object.fromEntries(validation.map(({ field, message }) => [field, message])));
    if (validation.length) {
      setFeedback({ kind: "error", text: "Review the highlighted fields." });
      focusFirstProfileIssue();
      return;
    }
    setFeedback(null);
    const attempt: ProfileSaveAttempt<BrandProfileSave> = {
      profile_id: fields.profile_id, handle: fields.handle.trim(),
      display_name: fields.display_name.trim(), avatar_path: fields.avatar_path,
      website: fields.website.trim() || null, years_in_business: years,
      industry: fields.industry.trim(), about: fields.about.trim() || null,
      campaign_types: fields.campaign_types,
      partnership_goal: fields.partnership_goal.trim() || null,
      expectedRevision: revision, requestId: crypto.randomUUID(),
    };
    await performSave(attempt);
  }

  return <ProfileShell role="brand" title={savedFields.display_name || workspaceName}
    backHref={`/app/brand/desk?workspace=${encodeURIComponent(workspaceId)}`}
    appearance={appearance} appearanceHref={appearanceHref} recoveryReady={recoveryReady}
    recoverySiteOrigin={recoverySiteOrigin} supportEnabled={supportEnabled}
    billingEnabled={billingEnabled}
    teamHref={`/app/brand/team?workspace=${encodeURIComponent(workspaceId)}`} workspaceId={workspaceId}
    navigationReady={navigationReady} hasUnsavedChanges={dirty || avatarUploading}
    warnBeforeUnload={phase === "ready" ? () => guard.isCurrent(ownerGeneration) : undefined}
    onDiscardDraft={discardDraft}>
    <Link className={layout.pageBack} href={`/app/brand/desk?workspace=${encodeURIComponent(workspaceId)}`}>
      ← Back to Brand desk
    </Link>
    <WorkspacePageHeading id="profile-editor-title" title="Edit company profile"/>
    <form className={`profile-editor__form ${layout.form}`} aria-busy={phase === "saving" || avatarUploading}
      onSubmit={(event) => { void submit(event); }}>
      {reviewStaleDraft && <StaleDraftReview current={savedFields} draft={fields} role="brand"
        currentAvatarUrl={initialAvatarUrl} draftAvatarUrl={avatarUrl}
        onApply={(next) => {
          setFields(next);
          setReviewStaleDraft(false);
          setPhase("ready");
          setFeedback({ kind: "status", text: "Review your choices, then save when ready." });
          const previewGeneration = ++avatarPreviewGeneration.current;
          setAvatarUrl(next.avatar_path === initial.avatar_path ? initialAvatarUrl : null);
          if (next.avatar_path && next.avatar_path !== initial.avatar_path) {
            const generation = guard.capture();
            restoreProfileImage(next.avatar_path, `brand-public-media/${initial.profile_id}/`, ownerClient, (url) => {
              if (guard.isCurrent(generation) && avatarPreviewGeneration.current === previewGeneration) setAvatarUrl(url);
            });
          }
        }}/>}
      <section className={`profile-editor__section ${layout.wide}`} aria-labelledby="brand-identity-heading">
        <h2 id="brand-identity-heading">Company identity</h2>
        <div className={layout.brandIdentityGrid}>
          <div className={layout.identityPrimary}>
            <AvatarField profileId={fields.profile_id} kind="brand" path={fields.avatar_path}
              ownerClient={ownerClient} guard={guard}
              previewUrl={avatarUrl} required busy={locked}
              onChange={(path, preview) => { avatarPreviewGeneration.current++; set("avatar_path", path); setAvatarUrl(preview); }}
              onUploadingChange={handleAvatarUploading}/>
            <Field label="Company name" htmlFor="brand-profile-name" issue={issues.displayName}>
              <input id="brand-profile-name" value={fields.display_name} disabled={locked} autoComplete="organization"
                onChange={(event) => set("display_name", event.target.value)}/>
            </Field>
            <Field label="Cosign handle" htmlFor="brand-profile-handle" issue={issues.handle}>
              <div className="profile-editor__handle"><span aria-hidden="true">@</span><input id="brand-profile-handle" value={fields.handle} disabled={locked}
                aria-invalid={issues.handle ? true : undefined}
                aria-describedby={issues.handle ? "brand-profile-handle-error" : undefined}
                autoCapitalize="none" autoComplete="username" onChange={(event) => set("handle", event.target.value)}/></div>
            </Field>
          </div>
          <div className={layout.identitySecondary}>
            <Field label="Work email" htmlFor="brand-profile-contact-email">
              <div className="profile-editor__verified-field">
                <output id="brand-profile-contact-email" className={layout.verifiedEmail}>{contact.contact_email ?? ""}</output>
                <span>{contact.work_email_verified ? "Verified" : "Not verified"}</span>
              </div>
            </Field>
            <Field label="Website (optional)" htmlFor="brand-profile-website" issue={issues.website}>
              <input id="brand-profile-website" type="url" inputMode="url" placeholder="https://" value={fields.website}
                disabled={locked} onChange={(event) => set("website", event.target.value)}/>
            </Field>
          </div>
        </div>
      </section>
      <section className={`profile-editor__section ${layout.wide}`} aria-labelledby="brand-details-heading">
        <h2 id="brand-details-heading">Business details</h2>
        <div className={layout.businessGrid}>
          <div className={layout.businessPrimary}>
            <Field label="Years in business" htmlFor="brand-profile-years" issue={issues.years_in_business}>
              <input id="brand-profile-years" type="number" min="0" step="1" inputMode="numeric"
                value={fields.years_in_business} disabled={locked} onChange={(event) => set("years_in_business", event.target.value)}/>
            </Field>
            <Field label="Industry or focus" htmlFor="brand-profile-industry" issue={issues.industry}>
              <input id="brand-profile-industry" value={fields.industry} disabled={locked}
                onChange={(event) => set("industry", event.target.value)}/>
            </Field>
          </div>
          <Field label="About the brand (optional)" htmlFor="brand-profile-about">
            <textarea id="brand-profile-about" rows={5} value={fields.about} disabled={locked}
              onChange={(event) => set("about", event.target.value)}/>
          </Field>
        </div>
      </section>

      <section className={`profile-editor__section ${layout.wide}`} aria-labelledby="brand-partnership-heading">
        <h2 id="brand-partnership-heading">Partnership focus</h2>
        <CampaignTypePicker selected={fields.campaign_types} disabled={locked}
          issue={issues.campaign_types} onChange={(next) => set("campaign_types", next)}/>
        <Field label="Partnership goal (optional)" htmlFor="brand-profile-goal">
          <textarea id="brand-profile-goal" rows={4} value={fields.partnership_goal} disabled={locked}
            onChange={(event) => set("partnership_goal", event.target.value)}/>
        </Field>
      </section>
      <SaveControls phase={phase} feedback={feedback} dirty={dirty} avatarUploading={avatarUploading}
        onReload={() => { discardDraft(); window.location.reload(); }}/>
    </form>
  </ProfileShell>;
}

const staleFieldLabels: Record<string, string> = {
  handle: "Handle", display_name: "Name", avatar_path: "Profile photo", bio: "About you",
  experience: "Experience", campaign_types: "Campaign types", niches: "Niches",
  creative_signature: "Creative signature", work_example_urls: "Work examples", website: "Website",
  years_in_business: "Years in business", industry: "Industry", about: "About the brand",
  partnership_goal: "Partnership goal",
};

function StaleDraftReview<T extends CreatorFields | BrandFields>({ current, draft, role, currentAvatarUrl, draftAvatarUrl, onApply }: {
  current: T; draft: T; role: "creator" | "brand"; currentAvatarUrl: string | null; draftAvatarUrl: string | null; onApply: (next: T) => void;
}) {
  const [choices, setChoices] = useState<Record<string, "current" | "draft">>({});
  const keys = profileDraftDifferences(current, draft, role);
  function describe(value: unknown) {
    if (Array.isArray(value)) return value.length ? value.join(", ") : "None";
    return value == null || value === "" ? "None" : String(value);
  }
  return <section className={`profile-editor__section ${layout.wide} ${layout.draftReview}`} aria-labelledby="profile-draft-review-heading">
    <h2 id="profile-draft-review-heading">Review your restored edits</h2>
    <p>The saved profile changed while you were away. Choose which value to keep for each difference. Nothing is saved until you submit the profile.</p>
    {keys.map((key) => <fieldset key={key} className={layout.draftChoice}>
      <legend>{staleFieldLabels[key] ?? key}</legend>
      {(["current", "draft"] as const).map((choice) => <label key={choice}>
        <input type="radio" name={`draft-choice-${key}`} checked={choices[key] === choice}
          onChange={() => setChoices((previous) => ({ ...previous, [key]: choice }))}/>
        <span><strong>{choice === "current" ? "Current profile" : "Your restored edit"}</strong>
          {key === "avatar_path" ? (() => {
            const path = (choice === "current" ? current : draft).avatar_path;
            const url = choice === "current" ? currentAvatarUrl : draftAvatarUrl;
            return <DraftPhotoPreview key={url ?? path ?? "empty"} path={path} url={url}/>;
          })() : <span>{describe((choice === "current" ? current : draft)[key as keyof T])}</span>}</span>
      </label>)}
    </fieldset>)}
    <button type="button" className="profile-editor__secondary" disabled={keys.some((key) => !choices[key])}
      onClick={() => {
        onApply(applyProfileDraftChoices(current, draft, keys, choices));
      }}>Continue with these choices</button>
  </section>;
}

function DraftPhotoPreview({ path, url }: { path: string | null; url: string | null }) {
  const [failed, setFailed] = useState(false);
  if (!path) return <span>No photo</span>;
  if (!url || failed) return <span>Photo preview unavailable</span>;
  return <img className={layout.draftPhoto} src={url} alt="" onError={() => setFailed(true)}/>;
}

function CopyProfileLink({ href }: { href: string }) {
  const [manualUrl, setManualUrl] = useState<string | null>(null);
  const [message, setMessage] = useState("");
  const inputRef = useRef<HTMLInputElement>(null);

  useEffect(() => {
    if (!manualUrl || !inputRef.current) return;
    inputRef.current.focus();
    inputRef.current.select();
  }, [manualUrl]);

  async function copy() {
    const url = new URL(href, window.location.origin).href;
    try {
      if (!navigator.clipboard?.writeText) throw new Error("Clipboard unavailable");
      await navigator.clipboard.writeText(url);
      setManualUrl(null);
      setMessage("Profile link copied.");
    } catch {
      setManualUrl(url);
      setMessage("Copy is unavailable here. Select the link to copy it.");
    }
  }

  return <div className={layout.profileShare}>
    <button type="button" className="profile-editor__secondary" onClick={() => { void copy(); }}>
      Copy profile link
    </button>
    {message && <p className={layout.profileShareStatus} role="status" aria-live="polite">{message}</p>}
    {manualUrl && <input ref={inputRef} className={layout.profileShareInput} type="url"
      aria-label="Public profile link" readOnly value={manualUrl}/>}
  </div>;
}

function SaveControls({ phase, feedback, dirty, avatarUploading, onReload, nextHref, nextLabel, copyProfileHref }: {
  phase: SavePhase;
  feedback: Feedback;
  dirty: boolean;
  avatarUploading: boolean;
  onReload: () => void;
  nextHref?: string;
  nextLabel?: string;
  copyProfileHref?: string;
}) {
  return <div className={`profile-editor__save-area ${layout.saveArea}`}>
    {feedback && <p className={feedback.kind === "status" ? "profile-editor__saved" : "profile-editor__error"}
      role={feedback.kind === "status" ? "status" : "alert"} aria-atomic="true">
      {feedback.text}
    </p>}
    {!feedback && dirty && phase === "ready" && <p className={layout.unsaved}>Unsaved changes</p>}
    {(phase === "conflict" || phase === "readback") && <button type="button" className="profile-editor__secondary" onClick={() => {
      if (phase === "readback" || !dirty || window.confirm("Reload the latest profile? Unsaved changes will be lost.")) onReload();
    }}>
      Reload the latest profile
    </button>}
    {nextHref && phase === "ready" && !dirty && !avatarUploading && <div className={layout.publicActions}>
      <Link className="profile-editor__secondary" href={nextHref}>{nextLabel ?? "Continue"}</Link>
      {copyProfileHref && <CopyProfileLink href={copyProfileHref}/>}
    </div>}
    <button className="profile-editor__save" type="submit"
      aria-busy={phase === "saving" || avatarUploading}
      disabled={avatarUploading || phase === "saving" || phase === "conflict" || phase === "readback" || (phase === "ready" && !dirty)}>
      {phase === "saving" ? "Saving…" : avatarUploading ? "Uploading image…"
        : phase === "uncertain" ? "Retry save" : "Save changes"}
    </button>
  </div>;
}

export function ProfileEditorLoadFailure({ role, backHref, retryHref, appearance = "system",
  workspaceId, workspaceName, navigationReady }: {
  role: "creator" | "brand"; backHref: string; retryHref: string;
  appearance?: "light" | "dark" | "system";
  workspaceId?: string;
  workspaceName?: string;
  navigationReady?: Record<string, boolean>;
}) {
  return <ProfileShell role={role} title={workspaceName || `${role === "creator" ? "Creator" : "Brand"} profile`}
    backHref={backHref} appearance={appearance} workspaceId={workspaceId} navigationReady={navigationReady}>
    {role === "brand" && <Link className={layout.pageBack} href={backHref}>← Back to Brand desk</Link>}
    <div className="profile-editor__failure" role="alert">
      <h1 id="profile-editor-title">Your profile could not load</h1>
      <p>Your saved profile is unchanged. Check your connection and retry.</p>
      <a className="profile-editor__save" href={retryHref}>Try again</a>
    </div>
  </ProfileShell>;
}
