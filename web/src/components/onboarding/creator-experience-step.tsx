"use client";

import Image from "next/image";
import { useRef, useState, type FormEvent } from "react";
import { validateCreatorStep } from "@/lib/onboarding-validation";
import { useDraftAutosave } from "@/lib/use-draft-autosave";
import type { CreatorDraft, CreatorDraftFields } from "@/lib/supabase/onboarding-drafts";
import type { OnboardingAppearance } from "./appearance-mode";
import styles from "./setup-steps.module.css";

const EXPERIENCE = ["Just starting", "1–2 years", "3–5 years", "5+ years"];
const CAMPAIGN_TYPES = [
  { value: "tiktok_shop", label: "TikTok Shop" },
  { value: "ugc", label: "UGC" },
  { value: "meta_ads", label: "Meta Ads" },
] as const;

type Props = {
  appearance: OnboardingAppearance;
  draft: CreatorDraft;
  onSave: (draft: CreatorDraft, fields: CreatorDraftFields) => Promise<CreatorDraft>;
  onReload: (draft: CreatorDraft) => Promise<CreatorDraft | null>;
  onSaved: (draft: CreatorDraft) => void;
  onBack: (draft: CreatorDraft) => void;
};

export function CreatorExperienceStep({ appearance, draft, onSave, onReload, onSaved, onBack }: Props) {
  const [fields, setFields] = useState<CreatorDraftFields>({
    current_screen: "CON-ONB-002",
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
  const [issues, setIssues] = useState<Record<string, string>>({});
  const [error, setError] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const actionInFlight = useRef(false);

  function update(next: CreatorDraftFields, field: string) {
    fieldsRef.current = next;
    setFields(next);
    autosave.update(next);
    setIssues((old) => ({ ...old, [field]: "" }));
    setError(null);
  }

  function toggle(type: CreatorDraftFields["campaign_types"][number]) {
    const current = fieldsRef.current;
    const campaignTypes = current.campaign_types.includes(type)
      ? current.campaign_types.filter((item) => item !== type)
      : [...current.campaign_types, type];
    update({ ...current, campaign_types: campaignTypes }, "campaign_types");
  }

  async function retryDraftSave() {
    if (actionInFlight.current) return;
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

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (actionInFlight.current) return;
    const current = fieldsRef.current;
    const validation = validateCreatorStep(current, "CON-ONB-002");
    setIssues(Object.fromEntries(validation.map(({ field, message }) => [field, message])));
    setError(null);
    if (validation.length) return;
    actionInFlight.current = true;
    setBusy(true);
    try {
      const next: CreatorDraftFields = {
        ...current, current_screen: "CON-ONB-003", bio: current.bio?.trim() || null,
      };
      fieldsRef.current = next;
      autosave.update(next);
      const saved = await autosave.flush();
      if (saved.current_screen !== "CON-ONB-003") throw new Error("Draft confirmation failed.");
      onSaved(saved);
    } catch {
      setError("Couldn’t save. Retry to continue.");
    } finally {
      actionInFlight.current = false;
      setBusy(false);
    }
  }

  async function goBack() {
    if (actionInFlight.current) return;
    actionInFlight.current = true;
    setBusy(true);
    setError(null);
    try {
      onBack(await autosave.flush());
    } catch {
      setError("Couldn’t save. Retry before going back.");
    } finally {
      actionInFlight.current = false;
      setBusy(false);
    }
  }

  return (
    <main className={`brand-business brand-business--${appearance} ${styles.shell}`} data-setup-step="creator-2" aria-labelledby="creator-experience-title">
      <div className="brand-business__inner">
        <button className="brand-business__back" type="button" disabled={busy} onClick={() => { void goBack(); }}>← Back</button>
        <Image className="brand-business__wordmark" src="/cosign-wordmark-aligned.png" alt="Cosign" width={2100} height={540} priority />
        <p className="brand-business__step">Creator setup · 2 of 5</p>
        <h1 id="creator-experience-title">Your experience</h1>
        <form onSubmit={submit} onBlur={() => { void autosave.flush().catch(() => {}); }} noValidate>
          <fieldset className="brand-business__fieldset" aria-describedby={issues.experience ? "creator-experience-error" : undefined}>
            <legend>How long have you been creating?</legend>
            <div className="brand-business__years">
              {EXPERIENCE.map((value) => <label key={value} className={fields.experience === value
                ? "brand-business__choice brand-business__choice--selected" : "brand-business__choice"}>
                <input type="radio" name="experience" value={value} checked={fields.experience === value} disabled={busy}
                  onChange={() => update({ ...fieldsRef.current, experience: value }, "experience")} />
                <span>{value}</span>
              </label>)}
            </div>
            {issues.experience && <p id="creator-experience-error" className="brand-business__field-error">{issues.experience}</p>}
          </fieldset>
          <fieldset className="brand-business__fieldset" aria-describedby={issues.campaign_types ? "creator-campaign-types-error" : undefined}>
            <legend>Campaign types</legend>
            <div className="brand-business__industry-list">
              {CAMPAIGN_TYPES.map(({ value, label }) => <label key={value} className={fields.campaign_types.includes(value)
                ? "brand-business__choice brand-business__choice--selected" : "brand-business__choice"}>
                <input type="checkbox" name="campaignTypes" value={value} checked={fields.campaign_types.includes(value)}
                  disabled={busy} onChange={() => toggle(value)} />
                <span>{label}</span>
              </label>)}
            </div>
            {issues.campaign_types && <p id="creator-campaign-types-error" className="brand-business__field-error">{issues.campaign_types}</p>}
          </fieldset>
          <div className="brand-business__field">
            <label htmlFor="creator-experience-bio">About you <span>Optional</span></label>
            <textarea id="creator-experience-bio" rows={4} value={fields.bio ?? ""} disabled={busy}
              onChange={(event) => update({ ...fieldsRef.current, bio: event.target.value }, "bio")} />
          </div>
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
