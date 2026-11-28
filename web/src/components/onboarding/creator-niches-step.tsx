"use client";

import Image from "next/image";
import { useRef, useState, type FormEvent } from "react";
import { CREATOR_NICHES, CREATIVE_SIGNATURE_TRAITS, creatorChoiceOptions, sameCreatorChoice } from "@/lib/creator-profile-options";
import { toggleCreativeSignatureTrait, validateCreatorStep } from "@/lib/onboarding-validation";
import { useDraftAutosave } from "@/lib/use-draft-autosave";
import type { CreatorDraft, CreatorDraftFields } from "@/lib/supabase/onboarding-drafts";
import type { OnboardingAppearance } from "./appearance-mode";
import styles from "./setup-steps.module.css";

type Props = {
  appearance: OnboardingAppearance;
  draft: CreatorDraft;
  onSave: (draft: CreatorDraft, fields: CreatorDraftFields) => Promise<CreatorDraft>;
  onReload: (draft: CreatorDraft) => Promise<CreatorDraft | null>;
  onSaved: (draft: CreatorDraft) => void;
  onBack: (draft: CreatorDraft) => void;
};

export function CreatorNichesStep({ appearance, draft, onSave, onReload, onSaved, onBack }: Props) {
  const [fields, setFields] = useState<CreatorDraftFields>({
    current_screen: "CON-ONB-003", avatar_path: draft.avatar_path,
    experience: draft.experience, campaign_types: draft.campaign_types,
    bio: draft.bio, niches: draft.niches,
    creative_signature: draft.creative_signature,
    work_example_urls: draft.work_example_urls,
  });
  const fieldsRef = useRef(fields);
  const autosave = useDraftAutosave(draft, fields, onSave, onReload);
  const [issues, setIssues] = useState<Record<string, string>>({});
  const [limitMessage, setLimitMessage] = useState<string | null>(null);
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

  function toggleNiche(value: string) {
    const current = fieldsRef.current.niches;
    if (!current.some((item) => sameCreatorChoice(item, value)) && current.length >= 5) {
      setLimitMessage("Select up to 5 niches.");
      return;
    }
    setLimitMessage(null);
    const niches = current.some((item) => sameCreatorChoice(item, value)) ? current.filter((item) => !sameCreatorChoice(item, value)) : [...current, value];
    update({ ...fieldsRef.current, niches }, "niches");
  }

  function toggleTrait(value: string) {
    const current = fieldsRef.current.creative_signature;
    const matching = current.some((item) => sameCreatorChoice(item, value));
    const result = matching ? { values: current.filter((item) => !sameCreatorChoice(item, value)), limitReached: false }
      : toggleCreativeSignatureTrait(current, value);
    if (result.limitReached) {
      setLimitMessage("Remove a trait before selecting another.");
      return;
    }
    setLimitMessage(null);
    update({ ...fieldsRef.current, creative_signature: result.values }, "creative_signature");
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
    const validation = validateCreatorStep(fieldsRef.current, "CON-ONB-003");
    setIssues(Object.fromEntries(validation.map(({ field, message }) => [field, message])));
    setError(null);
    if (validation.length) return;
    actionInFlight.current = true;
    setBusy(true);
    try {
      const next: CreatorDraftFields = { ...fieldsRef.current, current_screen: "CON-ONB-004" };
      fieldsRef.current = next;
      autosave.update(next);
      const saved = await autosave.flush();
      if (saved.current_screen !== "CON-ONB-004") throw new Error("Draft confirmation failed.");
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
    try { onBack(await autosave.flush()); }
    catch { setError("Couldn’t save. Retry before going back."); }
    finally { actionInFlight.current = false; setBusy(false); }
  }

  // A saved selection remains editable if the provisional preview list changes.
  const nicheOptions = creatorChoiceOptions(CREATOR_NICHES, fields.niches);
  const traitOptions = creatorChoiceOptions(CREATIVE_SIGNATURE_TRAITS, fields.creative_signature);

  return <main className={`brand-business brand-business--${appearance} ${styles.shell}`} data-setup-step="creator-3" aria-labelledby="creator-niches-title">
    <div className="brand-business__inner">
      <button className="brand-business__back" type="button" disabled={busy} onClick={() => { void goBack(); }}>← Back</button>
      <Image className="brand-business__wordmark" src="/cosign-wordmark-aligned.png" alt="Cosign" width={2100} height={540} priority />
      <p className="brand-business__step">Creator setup · 3 of 5</p>
      <h1 id="creator-niches-title">Niches and creative style</h1>
      <form onSubmit={submit} onBlur={() => { void autosave.flush().catch(() => {}); }} noValidate>
        <fieldset className="brand-business__fieldset" aria-describedby={issues.niches ? "creator-niches-error" : undefined}>
          <legend>Your niches</legend>
          <p className="creator-choices__count">{fields.niches.length} selected · 1–5</p>
          <div className="creator-choices__grid">
            {nicheOptions.map((value) => <button key={value} className={fields.niches.some((item) => sameCreatorChoice(item, value))
              ? "creator-choices__card creator-choices__card--selected" : "creator-choices__card"}
              type="button" aria-pressed={fields.niches.some((item) => sameCreatorChoice(item, value))} disabled={busy}
              onClick={() => toggleNiche(value)}>
              <span>{value}</span><span aria-hidden="true">{fields.niches.some((item) => sameCreatorChoice(item, value)) ? "✓" : "+"}</span>
            </button>)}
          </div>
          {issues.niches && <p id="creator-niches-error" className="brand-business__field-error">{issues.niches}</p>}
        </fieldset>
        <fieldset className="brand-business__fieldset" aria-describedby={issues.creative_signature ? "creator-signature-error" : undefined}>
          <legend>Creative style</legend>
          <p className="creator-choices__count">{fields.creative_signature.length} selected · 3–5</p>
          <div className="creator-choices__grid">
            {traitOptions.map((value) => <button key={value} className={fields.creative_signature.some((item) => sameCreatorChoice(item, value))
              ? "creator-choices__card creator-choices__card--selected" : "creator-choices__card"}
              type="button" aria-pressed={fields.creative_signature.some((item) => sameCreatorChoice(item, value))} disabled={busy}
              onClick={() => toggleTrait(value)}>
              <span>{value}</span><span aria-hidden="true">{fields.creative_signature.some((item) => sameCreatorChoice(item, value)) ? "✓" : "+"}</span>
            </button>)}
          </div>
          {issues.creative_signature && <p id="creator-signature-error" className="brand-business__field-error">{issues.creative_signature}</p>}
        </fieldset>
        {limitMessage && <p className="brand-business__field-error" role="status">{limitMessage}</p>}
        {error && <p className="brand-business__error" role="alert">{error}</p>}
        <p className="brand-business__save-status" role="status">{autosave.status === "saved" ? "Saved" : autosave.status === "saving" ? "Saving…" : autosave.status === "conflict" ? "Draft changed elsewhere" : autosave.status === "error" ? "Couldn’t save" : "Unsaved changes"}</p>
        {(autosave.status === "error" || autosave.status === "conflict") && <button className="brand-business__retry" type="button" disabled={busy}
          onClick={() => { void retryDraftSave(); }}>{autosave.status === "conflict" ? "Apply my changes" : "Retry draft save"}</button>}
        <button className="brand-business__continue" type="submit" disabled={busy}>{busy ? "Saving…" : "Continue"}</button>
      </form>
    </div>
  </main>;
}
