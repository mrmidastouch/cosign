"use client";

import Link from "next/link";
import { cloneElement, isValidElement, useMemo, useRef, useState, type FormEvent, type ReactElement, type ReactNode } from "react";
import { SignOutControl } from "@/components/auth/sign-out-control";
import { BrandBillingTrigger } from "@/components/brand/brand-billing";
import { PasswordRecoveryControl } from "@/components/profile/password-recovery-control";
import { CREATOR_NICHES, CREATIVE_SIGNATURE_TRAITS } from "@/lib/creator-profile-options";
import { validateCreatorStep, validateIdentity } from "@/lib/onboarding-validation";
import {
  PROFILE_CAMPAIGN_TYPES,
  ProfileEditorError,
  saveMyBrandProfile,
  saveMyCreatorProfile,
  type BrandEditableProfile,
  type BrandProfileSave,
  type CampaignType,
  type CreatorEditableProfile,
  type CreatorProfileSave,
} from "@/lib/supabase/profile-editor";
import { createBrowserSupabaseClient } from "@/lib/supabase/browser";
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
type PendingSave<T> = T & { expectedRevision: number; requestId: string };

function toCreatorFields(profile: CreatorEditableProfile): CreatorFields {
  return {
    profile_id: profile.profile_id, handle: profile.handle,
    display_name: profile.display_name, avatar_path: profile.avatar_path,
    bio: profile.bio ?? "", experience: profile.experience,
    campaign_types: profile.campaign_types, niches: profile.niches,
    creative_signature: profile.creative_signature,
    work_example_urls: profile.work_example_urls,
  };
}

function toBrandFields(profile: BrandEditableProfile): BrandFields {
  return {
    profile_id: profile.profile_id, handle: profile.handle,
    display_name: profile.display_name, avatar_path: profile.avatar_path,
    bio: profile.about ?? "", website: profile.website ?? "",
    years_in_business: String(profile.years_in_business), industry: profile.industry,
    about: profile.about ?? "", campaign_types: profile.campaign_types,
    partnership_goal: profile.partnership_goal ?? "",
  };
}

function ProfileShell({ role, title, backHref, appearance = "system", appearanceHref,
  recoveryReady = false, recoverySiteOrigin = null, supportEnabled = false, billingEnabled = false, children }: {
  role: "creator" | "brand";
  title: string;
  backHref: string;
  appearance?: "light" | "dark" | "system";
  appearanceHref?: string;
  recoveryReady?: boolean;
  recoverySiteOrigin?: string | null;
  supportEnabled?: boolean;
  billingEnabled?: boolean;
  children: ReactNode;
}) {
  return <div className={`role-desk role-desk--${role} role-desk--${appearance} profile-editor-page profile-editor-page--${appearance}`}>
    <header className="role-desk__header">
      <Link href="/" aria-label="Cosign home"><img src="/cosign-wordmark.png" alt="Cosign"/></Link>
      <span className="role-desk__role">{title}</span>
      <Link className="profile-editor__back" href={backHref}>Back to Desk</Link>
    </header>
    <main className="role-desk__main profile-editor" aria-labelledby="profile-editor-title">
      {children}
      <section className="profile-editor__section" aria-labelledby="profile-account-heading">
        <h2 id="profile-account-heading">Account and policies</h2>
        <p className="profile-editor__hint">Signing out ends this session; it does not delete your account. Account deletion is not available in this preview.</p>
        <div className="profile-editor__password">
          <h3>Password and sign-in</h3>
          <PasswordRecoveryControl ready={recoveryReady} siteOrigin={recoverySiteOrigin}/>
        </div>
        <div className="profile-editor__support-links" aria-label="Account and policy links">
          {appearanceHref && <Link className="profile-editor__secondary" href={appearanceHref}>Appearance</Link>}
          {role === "brand" && billingEnabled && <BrandBillingTrigger appearance={appearance}/>}
          <Link className="profile-editor__secondary" href="/account-deletion">Account deletion status</Link>
          <Link className="profile-editor__secondary" href="/privacy">Privacy status</Link>
          <Link className="profile-editor__secondary" href="/terms">Terms status</Link>
          <Link className="profile-editor__secondary" href="/community-guidelines">Community status</Link>
        </div>
        <SignOutControl destination="/" placement="inline"/>
      </section>
      <section className="profile-editor__section profile-editor__support"
        aria-labelledby="profile-help-title">
        <h2 id="profile-help-title">Help and support</h2>
        <p className="profile-editor__hint">Join the Cosign Discord for help. Keep passwords and private account or campaign details out of public channels.</p>
        <div className="profile-editor__support-links">
          <a className="profile-editor__secondary" href="https://discord.gg/GXcPAjk84h"
            target="_blank" rel="noopener noreferrer">Join Cosign on Discord</a>
          {supportEnabled && <Link className="profile-editor__secondary" href="/app/support?mode=bug">Report a bug</Link>}
        </div>
      </section>
    </main>
  </div>;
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
    <p className="profile-editor__hint">Choose the kinds of work you want to be considered for.</p>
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
  onChange }: {
  profileId: string;
  kind: "creator" | "brand";
  path: string | null;
  previewUrl: string | null;
  required: boolean;
  busy: boolean;
  onChange: (path: string, previewUrl: string) => void;
}) {
  const client = useMemo(() => createBrowserSupabaseClient(), []);
  const fileRef = useRef<HTMLInputElement>(null);
  const pendingRef = useRef<{ plan: ProfileMediaUploadPlan; file: File } | null>(null);
  const [uploading, setUploading] = useState(false);
  const [error, setError] = useState<string | null>(null);

  async function uploadPending() {
    const pending = pendingRef.current;
    if (!pending || uploading || busy) return;
    setUploading(true);
    setError(null);
    try {
      const savedPath = await uploadAndRegisterProfileMedia(client, pending.plan, pending.file);
      const signedUrl = await createProfileMediaPreviewUrl(client, savedPath);
      onChange(savedPath, signedUrl);
      pendingRef.current = null;
    } catch {
      setError("The image could not be confirmed. Retry the same upload.");
    } finally {
      setUploading(false);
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

  return <div className="profile-editor__avatar-row">
    <div className="profile-editor__avatar" aria-label={path ? "Current profile image" : "No profile image selected"}>
      {previewUrl ? <img src={previewUrl} alt=""/> : <span aria-hidden="true">{kind === "creator" ? "C" : "B"}</span>}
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
      <p className="profile-editor__hint">JPEG, PNG or WebP · under 5 MB{required ? " · a logo is required" : " · optional"}</p>
      {error && <p className="profile-editor__field-error" role="alert">{error}
        {pendingRef.current && <button type="button" className="profile-editor__text-button"
          disabled={busy || uploading} onClick={() => { void uploadPending(); }}>Retry upload</button>}
      </p>}
    </div>
  </div>;
}

export function CreatorProfileEditor({ initial, initialAvatarUrl, appearance = "system",
  appearanceHref, recoveryReady = false, recoverySiteOrigin = null, supportEnabled = false }: {
  initial: CreatorEditableProfile;
  initialAvatarUrl: string | null;
  appearance?: "light" | "dark" | "system";
  appearanceHref?: string;
  recoveryReady?: boolean;
  recoverySiteOrigin?: string | null;
  supportEnabled?: boolean;
}) {
  const client = useMemo(() => createBrowserSupabaseClient(), []);
  const [fields, setFields] = useState(() => toCreatorFields(initial));
  const [savedFields, setSavedFields] = useState(() => toCreatorFields(initial));
  const [avatarUrl, setAvatarUrl] = useState(initialAvatarUrl);
  const [revision, setRevision] = useState(initial.profile_revision);
  const [phase, setPhase] = useState<"ready" | "saving" | "uncertain" | "conflict">("ready");
  const [feedback, setFeedback] = useState<Feedback>(null);
  const [issues, setIssues] = useState<Record<string, string>>({});
  const pendingRef = useRef<PendingSave<CreatorProfileSave> | null>(null);
  const locked = phase !== "ready";
  const dirty = JSON.stringify(fields) !== JSON.stringify(savedFields);

  function set<K extends keyof CreatorFields>(key: K, value: CreatorFields[K]) {
    setFields((previous) => ({ ...previous, [key]: value }));
    setIssues((previous) => ({ ...previous, [key]: "" }));
    setFeedback(null);
  }

  function updateList(key: "niches" | "creative_signature" | "work_example_urls", index: number, value: string) {
    const items = [...fields[key]];
    items[index] = value;
    set(key, items as CreatorFields[typeof key]);
  }

  async function performSave(attempt: PendingSave<CreatorProfileSave>) {
    setPhase("saving");
    setFeedback(null);
    try {
      const nextRevision = await saveMyCreatorProfile(client, attempt);
      pendingRef.current = null;
      setRevision(nextRevision);
      const saved = toCreatorFields({ ...initial, ...attempt, profile_revision: nextRevision });
      setFields(saved);
      setSavedFields(saved);
      setPhase("ready");
      setFeedback({ kind: "status", text: "Profile saved." });
    } catch (cause) {
      const error = cause instanceof ProfileEditorError ? cause : new ProfileEditorError("retryable");
      if (error.operation === "retryable") {
        pendingRef.current = attempt;
        setPhase("uncertain");
        setFeedback({ kind: "error", text: error.message });
      } else if (error.operation === "conflict") {
        pendingRef.current = null;
        setPhase("conflict");
        setFeedback({ kind: "error", text: error.message });
      } else {
        pendingRef.current = null;
        setPhase("ready");
        setFeedback({ kind: "error", text: error.operation === "unavailable"
          ? "This Creator profile is no longer available to this account."
          : error.operation === "handle-unavailable"
            ? error.message
          : "The server could not save these details. Check your handle, required fields and links." });
      }
    }
  }

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (phase === "uncertain" && pendingRef.current) {
      await performSave(pendingRef.current);
      return;
    }
    if (phase !== "ready") return;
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
    setFeedback(null);
    if (validation.length) return;
    const attempt: PendingSave<CreatorProfileSave> = {
      ...fields, handle: normalized.handle, display_name: normalized.display_name,
      avatar_path: fields.avatar_path || null, bio: fields.bio.trim() || null,
      experience: normalized.experience, niches: normalized.niches,
      creative_signature: normalized.creative_signature,
      work_example_urls: normalized.work_example_urls,
      expectedRevision: revision, requestId: crypto.randomUUID(),
    };
    pendingRef.current = attempt;
    await performSave(attempt);
  }

  const nicheOptions = [...CREATOR_NICHES, ...fields.niches.filter((item) => !(CREATOR_NICHES as readonly string[]).includes(item))];
  const traitOptions = [...CREATIVE_SIGNATURE_TRAITS, ...fields.creative_signature.filter((item) => !(CREATIVE_SIGNATURE_TRAITS as readonly string[]).includes(item))];

  return <ProfileShell role="creator" title="Creator profile" backHref="/app/creator/desk"
    appearance={appearance} appearanceHref={appearanceHref} recoveryReady={recoveryReady}
    recoverySiteOrigin={recoverySiteOrigin} supportEnabled={supportEnabled}>
    <p className="role-desk__eyebrow">Your public profile</p>
    <h1 id="profile-editor-title">Edit your profile</h1>
    <p className="profile-editor__intro">Changes save to the same profile Brands see on Cosign.</p>
    <form className="profile-editor__form" onSubmit={(event) => { void submit(event); }}>
      <section className="profile-editor__section" aria-labelledby="creator-identity-heading">
        <h2 id="creator-identity-heading">Your identity</h2>
        <AvatarField profileId={fields.profile_id} kind="creator" path={fields.avatar_path}
          previewUrl={avatarUrl} required={false} busy={locked}
          onChange={(path, preview) => { set("avatar_path", path || null); setAvatarUrl(preview || null); }}/>
        <Field label="Display name" htmlFor="creator-profile-name" issue={issues.displayName}>
          <input id="creator-profile-name" value={fields.display_name} disabled={locked} autoComplete="name"
            onChange={(event) => set("display_name", event.target.value)}/>
        </Field>
        <Field label="Handle" htmlFor="creator-profile-handle" hint="Your public Cosign address." issue={issues.handle}>
          <div className="profile-editor__handle"><span aria-hidden="true">@</span><input id="creator-profile-handle" value={fields.handle} disabled={locked}
            aria-invalid={issues.handle ? true : undefined}
            aria-describedby={issues.handle ? "creator-profile-handle-error" : "creator-profile-handle-hint"}
            autoCapitalize="none" autoComplete="username" onChange={(event) => set("handle", event.target.value)}/></div>
        </Field>
        <Field label="About you" htmlFor="creator-profile-bio" hint="Help Brands understand what you create.">
          <textarea id="creator-profile-bio" rows={4} value={fields.bio} disabled={locked}
            onChange={(event) => set("bio", event.target.value)}/>
        </Field>
        <Field label="Your experience" htmlFor="creator-profile-experience" issue={issues.experience}>
          <textarea id="creator-profile-experience" rows={4} value={fields.experience} disabled={locked}
            onChange={(event) => set("experience", event.target.value)}/>
        </Field>
      </section>

      <section className="profile-editor__section" aria-labelledby="creator-style-heading">
        <h2 id="creator-style-heading">Work and creative style</h2>
        <CampaignTypePicker selected={fields.campaign_types} disabled={locked}
          issue={issues.campaign_types} onChange={(next) => set("campaign_types", next)}/>
        <ChoicePicker title="Niches" options={nicheOptions} selected={fields.niches}
          countHint="Choose 1–5 niches." max={5} minimum={1} disabled={locked}
          errorId="creator-profile-niches-error" issue={issues.niches} onChange={(next) => set("niches", next)}/>
        <ChoicePicker title="Creative Signature" options={traitOptions} selected={fields.creative_signature}
          countHint="Choose 3–5 traits." max={5} minimum={3} disabled={locked}
          errorId="creator-profile-signature-error" issue={issues.creative_signature} onChange={(next) => set("creative_signature", next)}/>
        <ListEditor title="Work examples" rows={fields.work_example_urls} placeholder="https://"
          countHint="Add 3–6 links to work you want Brands to see." disabled={locked}
          issue={issues.work_example_urls || Object.entries(issues).find(([key]) => key.startsWith("work_example_urls."))?.[1]}
          onChange={(index, value) => updateList("work_example_urls", index, value)}
          onAdd={() => set("work_example_urls", [...fields.work_example_urls, ""])}
          onRemove={(index) => set("work_example_urls", fields.work_example_urls.filter((_, item) => item !== index))}/>
      </section>

      <section className="profile-editor__section" aria-labelledby="creator-accounts-heading">
        <h2 id="creator-accounts-heading">Connected accounts</h2>
        <p className="profile-editor__hint">
          Manage provider connections and choose which verified accounts appear on your public profile.
        </p>
        <Link className="profile-editor__secondary" href="/app/creator/profile/accounts">
          Manage connected accounts
        </Link>
      </section>

      <SaveControls phase={phase} feedback={feedback} dirty={dirty} onReload={() => window.location.reload()}/>
    </form>
  </ProfileShell>;
}

function ChoicePicker({ title, options, selected, countHint, minimum, max, disabled, issue, errorId, onChange }: {
  title: string; options: string[]; selected: string[]; countHint: string;
  minimum: number; max: number; disabled: boolean; issue?: string;
  errorId: string;
  onChange: (next: string[]) => void;
}) {
  return <fieldset className="profile-editor__fieldset" aria-invalid={issue ? true : undefined}
    aria-describedby={issue ? errorId : undefined}>
    <legend>{title}</legend><p className="profile-editor__hint">{selected.length} selected · {countHint}</p>
    <div className="profile-editor__chips">
      {options.map((item) => {
        const active = selected.includes(item);
        const blocked = !active && selected.length >= max;
        return <button key={item} type="button" aria-pressed={active} disabled={disabled || blocked}
          className={active ? "profile-editor__chip is-selected" : "profile-editor__chip"}
          onClick={() => {
            if (active) onChange(selected.filter((value) => value !== item));
            else if (!blocked) onChange([...selected, item]);
          }}>{item}<span aria-hidden="true">{active ? " ✓" : " +"}</span></button>;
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

export function BrandProfileEditor({ initial, initialAvatarUrl, workspaceId, appearance = "system",
  appearanceHref, recoveryReady = false, recoverySiteOrigin = null, supportEnabled = false, billingEnabled = false }: {
  initial: BrandEditableProfile;
  initialAvatarUrl: string | null;
  workspaceId: string;
  appearance?: "light" | "dark" | "system";
  appearanceHref?: string;
  recoveryReady?: boolean;
  recoverySiteOrigin?: string | null;
  supportEnabled?: boolean;
  billingEnabled?: boolean;
}) {
  const client = useMemo(() => createBrowserSupabaseClient(), []);
  const [fields, setFields] = useState(() => toBrandFields(initial));
  const [savedFields, setSavedFields] = useState(() => toBrandFields(initial));
  const [avatarUrl, setAvatarUrl] = useState(initialAvatarUrl);
  const [revision, setRevision] = useState(initial.profile_revision);
  const [phase, setPhase] = useState<"ready" | "saving" | "uncertain" | "conflict">("ready");
  const [feedback, setFeedback] = useState<Feedback>(null);
  const [issues, setIssues] = useState<Record<string, string>>({});
  const pendingRef = useRef<PendingSave<BrandProfileSave> | null>(null);
  const locked = phase !== "ready";
  const dirty = JSON.stringify(fields) !== JSON.stringify(savedFields);

  function set<K extends keyof BrandFields>(key: K, value: BrandFields[K]) {
    setFields((previous) => ({ ...previous, [key]: value }));
    setIssues((previous) => ({ ...previous, [key]: "" }));
    setFeedback(null);
  }

  async function performSave(attempt: PendingSave<BrandProfileSave>) {
    setPhase("saving");
    setFeedback(null);
    try {
      const nextRevision = await saveMyBrandProfile(client, attempt);
      pendingRef.current = null;
      setRevision(nextRevision);
      const saved = toBrandFields({ ...initial, ...attempt, profile_revision: nextRevision });
      setFields(saved);
      setSavedFields(saved);
      setPhase("ready");
      setFeedback({ kind: "status", text: "Profile saved." });
    } catch (cause) {
      const error = cause instanceof ProfileEditorError ? cause : new ProfileEditorError("retryable");
      if (error.operation === "retryable") {
        pendingRef.current = attempt;
        setPhase("uncertain");
        setFeedback({ kind: "error", text: error.message });
      } else if (error.operation === "conflict") {
        pendingRef.current = null;
        setPhase("conflict");
        setFeedback({ kind: "error", text: error.message });
      } else {
        pendingRef.current = null;
        setPhase("ready");
        setFeedback({ kind: "error", text: error.operation === "unavailable"
          ? "This Brand profile is no longer available to this account."
          : error.operation === "handle-unavailable"
            ? error.message
          : "The server could not save these details. Check the handle, industry, years and website." });
      }
    }
  }

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (phase === "uncertain" && pendingRef.current) {
      await performSave(pendingRef.current);
      return;
    }
    if (phase !== "ready") return;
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
    setFeedback(null);
    if (validation.length) return;
    const attempt: PendingSave<BrandProfileSave> = {
      profile_id: fields.profile_id, handle: fields.handle.trim(),
      display_name: fields.display_name.trim(), avatar_path: fields.avatar_path,
      website: fields.website.trim() || null, years_in_business: years,
      industry: fields.industry.trim(), about: fields.about.trim() || null,
      campaign_types: fields.campaign_types,
      partnership_goal: fields.partnership_goal.trim() || null,
      expectedRevision: revision, requestId: crypto.randomUUID(),
    };
    pendingRef.current = attempt;
    await performSave(attempt);
  }

  return <ProfileShell role="brand" title={fields.display_name || "Brand profile"}
    backHref={`/app/brand/desk?workspace=${encodeURIComponent(workspaceId)}`}
    appearance={appearance} appearanceHref={appearanceHref} recoveryReady={recoveryReady}
    recoverySiteOrigin={recoverySiteOrigin} supportEnabled={supportEnabled}
    billingEnabled={billingEnabled}>
    <p className="role-desk__eyebrow">Your public profile</p>
    <h1 id="profile-editor-title">Brand profile</h1>
    <p className="profile-editor__intro">Update the company details Creators see. Your verified work email remains protected.</p>
    <form className="profile-editor__form" onSubmit={(event) => { void submit(event); }}>
      <section className="profile-editor__section" aria-labelledby="brand-identity-heading">
        <h2 id="brand-identity-heading">Company identity</h2>
        <AvatarField profileId={fields.profile_id} kind="brand" path={fields.avatar_path}
          previewUrl={avatarUrl} required busy={locked}
          onChange={(path, preview) => { set("avatar_path", path); setAvatarUrl(preview); }}/>
        <Field label="Company name" htmlFor="brand-profile-name" issue={issues.displayName}>
          <input id="brand-profile-name" value={fields.display_name} disabled={locked} autoComplete="organization"
            onChange={(event) => set("display_name", event.target.value)}/>
        </Field>
        <Field label="Handle" htmlFor="brand-profile-handle" hint="Your public Cosign address." issue={issues.handle}>
          <div className="profile-editor__handle"><span aria-hidden="true">@</span><input id="brand-profile-handle" value={fields.handle} disabled={locked}
            autoCapitalize="none" autoComplete="username" onChange={(event) => set("handle", event.target.value)}/></div>
        </Field>
        <Field label="Work email" htmlFor="brand-profile-contact-email" hint="Work email changes need a new verification.">
          <div className="profile-editor__verified-field">
            <input id="brand-profile-contact-email" type="email" value={initial.contact_email ?? ""} readOnly/>
            <span>{initial.work_email_verified ? "Verified" : "Not verified"}</span>
          </div>
        </Field>
        <Field label="Website" htmlFor="brand-profile-website" hint="Optional." issue={issues.website}>
          <input id="brand-profile-website" type="url" inputMode="url" placeholder="https://" value={fields.website}
            disabled={locked} onChange={(event) => set("website", event.target.value)}/>
        </Field>
      </section>
      <section className="profile-editor__section" aria-labelledby="brand-details-heading">
        <h2 id="brand-details-heading">Business details</h2>
        <Field label="Years in business" htmlFor="brand-profile-years" issue={issues.years_in_business}>
          <input id="brand-profile-years" type="number" min="0" step="1" inputMode="numeric"
            value={fields.years_in_business} disabled={locked} onChange={(event) => set("years_in_business", event.target.value)}/>
        </Field>
        <Field label="Industry or focus" htmlFor="brand-profile-industry" issue={issues.industry}>
          <input id="brand-profile-industry" value={fields.industry} disabled={locked}
            onChange={(event) => set("industry", event.target.value)}/>
        </Field>
        <Field label="About the brand" htmlFor="brand-profile-about" hint="Optional." >
          <textarea id="brand-profile-about" rows={5} value={fields.about} disabled={locked}
            onChange={(event) => set("about", event.target.value)}/>
        </Field>
        <Field label="Partnership goal" htmlFor="brand-profile-goal" hint="Optional." >
          <textarea id="brand-profile-goal" rows={4} value={fields.partnership_goal} disabled={locked}
            onChange={(event) => set("partnership_goal", event.target.value)}/>
        </Field>
        <CampaignTypePicker selected={fields.campaign_types} disabled={locked}
          issue={issues.campaign_types} onChange={(next) => set("campaign_types", next)}/>
      </section>
      <SaveControls phase={phase} feedback={feedback} dirty={dirty} onReload={() => window.location.reload()}/>
    </form>
  </ProfileShell>;
}

function SaveControls({ phase, feedback, dirty, onReload }: {
  phase: "ready" | "saving" | "uncertain" | "conflict";
  feedback: Feedback;
  dirty: boolean;
  onReload: () => void;
}) {
  return <div className="profile-editor__save-area">
    {feedback && <p className={feedback.kind === "status" ? "profile-editor__saved" : "profile-editor__error"}
      role={feedback.kind === "status" ? "status" : "alert"}>{feedback.text}</p>}
    {phase === "conflict" && <button type="button" className="profile-editor__secondary" onClick={onReload}>
      Reload the latest profile
    </button>}
    <button className="profile-editor__save" type="submit" disabled={phase === "saving" || phase === "conflict" || (phase === "ready" && !dirty)}>
      {phase === "saving" ? "Saving…" : phase === "uncertain" ? "Retry save" : "Save profile"}
    </button>
  </div>;
}

export function ProfileEditorLoadFailure({ role, backHref, retryHref, appearance = "system" }: {
  role: "creator" | "brand"; backHref: string; retryHref: string;
  appearance?: "light" | "dark" | "system";
}) {
  return <ProfileShell role={role} title={`${role === "creator" ? "Creator" : "Brand"} profile`}
    backHref={backHref} appearance={appearance}>
    <div className="profile-editor__failure" role="alert">
      <h1 id="profile-editor-title">Your profile could not load</h1>
      <p>Your saved profile is unchanged. Check your connection and retry.</p>
      <a className="profile-editor__save" href={retryHref}>Try again</a>
    </div>
  </ProfileShell>;
}
