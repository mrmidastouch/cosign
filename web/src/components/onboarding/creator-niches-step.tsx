"use client";

import Image from "next/image";
import { useRef, useState, type FormEvent } from "react";
import { CREATOR_NICHES, CREATIVE_SIGNATURE_TRAITS } from "@/lib/creator-profile-options";
import { toggleCreativeSignatureTrait, validateCreatorStep } from "@/lib/onboarding-validation";
import { useDraftAutosave } from "@/lib/use-draft-autosave";
import type { CreatorDraft, CreatorDraftFields } from "@/lib/supabase/onboarding-drafts";
import type { OnboardingAppearance } from "./appearance-choice";

type Props = {
  appearance: OnboardingAppearance;
  draft: CreatorDraft;
  onSave: (draft: CreatorDraft, fields: CreatorDraftFields) => Promise<CreatorDraft>;
  onSaved: (draft: CreatorDraft) => void;
  onBack: (draft: CreatorDraft) => void;
};

export function CreatorNichesStep({ appearance, draft, onSave, onSaved, onBack }: Props) {
  const [fields, setFields] = useState<CreatorDraftFields>({
    current_screen: "CON-ONB-003", avatar_path: draft.avatar_path,
    experience: draft.experience, campaign_types: draft.campaign_types,
    bio: draft.bio, niches: draft.niches,
    creative_signature: draft.creative_signature,
    work_example_urls: draft.work_example_urls,
  });
  const fieldsRef = useRef(fields);
  const autosave = useDraftAutosave(draft, fields, onSave);
  const [issues, setIssues] = useState<Record<string, string>>({});
  const [limitMessage, setLimitMessage] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);

  function update(next: CreatorDraftFields, field: string) {
    fieldsRef.current = next;
    setFields(next);
    autosave.update(next);
    setIssues((old) => ({ ...old, [field]: "" }));
    setError(null);
  }

  function toggleNiche(value: string) {
    const current = fieldsRef.current.niches;
    if (!current.includes(value) && current.length >= 5) {
      setLimitMessage("Choose up to 5 niches.");
      return;
    }
    setLimitMessage(null);
    const niches = current.includes(value) ? current.filter((item) => item !== value) : [...current, value];
    update({ ...fieldsRef.current, niches }, "niches");
  }

  function toggleTrait(value: string) {
    const result = toggleCreativeSignatureTrait(fieldsRef.current.creative_signature, value);
    if (result.limitReached) {
      setLimitMessage("Choose 3–5 Creative Signature traits. Remove one before adding another.");
      return;
    }
    setLimitMessage(null);
    update({ ...fieldsRef.current, creative_signature: result.values }, "creative_signature");
  }

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (busy) return;
    const validation = validateCreatorStep(fieldsRef.current, "CON-ONB-003");
    setIssues(Object.fromEntries(validation.map(({ field, message }) => [field, message])));
    setError(null);
    if (validation.length) return;
    setBusy(true);
    try {
      const next: CreatorDraftFields = { ...fieldsRef.current, current_screen: "CON-ONB-004" };
      fieldsRef.current = next;
      autosave.update(next);
      const saved = await autosave.flush();
      if (saved.current_screen !== "CON-ONB-004") throw new Error("Draft confirmation failed.");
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
    try { onBack(await autosave.flush()); }
    catch { setError("Couldn’t save your latest changes. Retry the draft save before leaving this step."); }
    finally { setBusy(false); }
  }

  // A saved selection remains editable if the provisional preview list changes.
  const nicheOptions = [...CREATOR_NICHES, ...fields.niches.filter((value) =>
    !(CREATOR_NICHES as readonly string[]).includes(value))];
  const traitOptions = [...CREATIVE_SIGNATURE_TRAITS, ...fields.creative_signature.filter((value) =>
    !(CREATIVE_SIGNATURE_TRAITS as readonly string[]).includes(value))];

  return <main className={`brand-business brand-business--${appearance}`} aria-labelledby="creator-niches-title">
    <div className="brand-business__inner">
      <button className="brand-business__back" type="button" disabled={busy} onClick={() => { void goBack(); }}>← Back</button>
      <Image className="brand-business__wordmark" src="/cosign-wordmark.png" alt="Cosign" width={500} height={140} priority />
      <p className="brand-business__step">Creator setup · 3 of 5</p>
      <h1 id="creator-niches-title">Your niches and signature</h1>
      <p className="brand-business__intro">Show brands the kinds of work and creative style you bring.</p>
      <form onSubmit={submit} onBlur={() => { void autosave.flush().catch(() => {}); }} noValidate>
        <fieldset className="brand-business__fieldset" aria-describedby={issues.niches ? "creator-niches-error" : undefined}>
          <legend>Your niches</legend>
          <p className="creator-choices__count">{fields.niches.length} of 5 selected · choose at least 1</p>
          <div className="creator-choices__grid">
            {nicheOptions.map((value) => <button key={value} className={fields.niches.includes(value)
              ? "creator-choices__card creator-choices__card--selected" : "creator-choices__card"}
              type="button" aria-pressed={fields.niches.includes(value)} disabled={busy}
              onClick={() => toggleNiche(value)}>
              <span>{value}</span><span aria-hidden="true">{fields.niches.includes(value) ? "✓" : "+"}</span>
            </button>)}
          </div>
          {issues.niches && <p id="creator-niches-error" className="brand-business__field-error">{issues.niches}</p>}
        </fieldset>
        <div className="creator-choices__progress" aria-hidden="true"><span style={{ width: `${fields.niches.length * 20}%` }} /></div>
        <fieldset className="brand-business__fieldset" aria-describedby={issues.creative_signature ? "creator-signature-error" : undefined}>
          <legend>Creative Signature</legend>
          <p className="creator-choices__count">{fields.creative_signature.length} of 5 selected · choose 3–5 traits</p>
          <div className="creator-choices__grid">
            {traitOptions.map((value) => <button key={value} className={fields.creative_signature.includes(value)
              ? "creator-choices__card creator-choices__card--selected" : "creator-choices__card"}
              type="button" aria-pressed={fields.creative_signature.includes(value)} disabled={busy}
              onClick={() => toggleTrait(value)}>
              <span>{value}</span><span aria-hidden="true">{fields.creative_signature.includes(value) ? "✓" : "+"}</span>
            </button>)}
          </div>
          {issues.creative_signature && <p id="creator-signature-error" className="brand-business__field-error">{issues.creative_signature}</p>}
        </fieldset>
        {limitMessage && <p className="brand-business__field-error" role="status">{limitMessage}</p>}
        {error && <p className="brand-business__error" role="alert">{error}</p>}
        <p className="brand-business__save-status" role="status">{autosave.status === "saved" ? "Draft saved" : autosave.status === "saving" ? "Saving draft…" : autosave.status === "error" ? "Draft couldn’t save. Your selections are still here." : "Unsaved changes"}</p>
        {autosave.status === "error" && <button className="brand-business__retry" type="button" disabled={busy}
          onClick={() => { void autosave.flush().then(() => setError(null)).catch(() => setError("Draft still couldn’t save. Retry again.")); }}>Retry draft save</button>}
        <button className="brand-business__continue" type="submit" disabled={busy}>{busy ? "Saving…" : "Continue"}</button>
      </form>
    </div>
  </main>;
}
