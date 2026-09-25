"use client";

import Image from "next/image";
import { useRef, useState, type FormEvent } from "react";
import { validateCreatorStep } from "@/lib/onboarding-validation";
import { useDraftAutosave } from "@/lib/use-draft-autosave";
import type { CreatorDraft, CreatorDraftFields } from "@/lib/supabase/onboarding-drafts";
import type { OnboardingAppearance } from "./appearance-choice";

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
  onSaved: (draft: CreatorDraft) => void;
  onBack: (draft: CreatorDraft) => void;
};

export function CreatorExperienceStep({ appearance, draft, onSave, onSaved, onBack }: Props) {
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
  const autosave = useDraftAutosave(draft, fields, onSave);
  const [issues, setIssues] = useState<Record<string, string>>({});
  const [error, setError] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);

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

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (busy) return;
    const current = fieldsRef.current;
    const validation = validateCreatorStep(current, "CON-ONB-002");
    setIssues(Object.fromEntries(validation.map(({ field, message }) => [field, message])));
    setError(null);
    if (validation.length) return;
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
      setError("Couldn’t save this step. Your selections are still here. Retry before continuing.");
    } finally {
      setBusy(false);
    }
  }

  async function goBack() {
    if (busy) return;
    setBusy(true);
    setError(null);
    try {
      onBack(await autosave.flush());
    } catch {
      setError("Couldn’t save your latest changes. Retry the draft save before leaving this step.");
    } finally {
      setBusy(false);
    }
  }

  return (
    <main className={`brand-business brand-business--${appearance}`} aria-labelledby="creator-experience-title">
      <div className="brand-business__inner">
        <button className="brand-business__back" type="button" disabled={busy} onClick={() => { void goBack(); }}>← Back</button>
        <Image className="brand-business__wordmark" src="/cosign-wordmark.png" alt="Cosign" width={500} height={140} priority />
        <p className="brand-business__step">Creator setup · 2 of 5</p>
        <h1 id="creator-experience-title">Your creator experience</h1>
        <p className="brand-business__intro">Choose the work you want to see on Cosign.</p>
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
            <legend>Campaign types you want to see</legend>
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
          <p className="brand-business__save-status" role="status">{autosave.status === "saved" ? "Draft saved" : autosave.status === "saving" ? "Saving draft…" : autosave.status === "error" ? "Draft couldn’t save. Your selections are still here." : "Unsaved changes"}</p>
          {autosave.status === "error" && <button className="brand-business__retry" type="button" disabled={busy}
            onClick={() => { void autosave.flush().then(() => setError(null)).catch(() => setError("Draft still couldn’t save. Retry again.")); }}>Retry draft save</button>}
          <button className="brand-business__continue" type="submit" disabled={busy}>{busy ? "Saving…" : "Continue"}</button>
        </form>
      </div>
    </main>
  );
}
