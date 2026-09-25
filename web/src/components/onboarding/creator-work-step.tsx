"use client";

import Image from "next/image";
import { useRef, useState, type FormEvent } from "react";
import { validateCreatorStep } from "@/lib/onboarding-validation";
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

export function CreatorWorkStep({ appearance, draft, onSave, onSaved, onBack }: Props) {
  const [fields, setFields] = useState<CreatorDraftFields>({
    current_screen: "CON-ONB-004", avatar_path: draft.avatar_path,
    experience: draft.experience, campaign_types: draft.campaign_types,
    bio: draft.bio, niches: draft.niches,
    creative_signature: draft.creative_signature,
    work_example_urls: draft.work_example_urls,
  });
  const fieldsRef = useRef(fields);
  const autosave = useDraftAutosave(draft, fields, onSave);
  const [issues, setIssues] = useState<Record<string, string>>({});
  const [error, setError] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);

  function updateExample(index: number, value: string) {
    const examples = Array.from({ length: 6 }, (_, position) => fieldsRef.current.work_example_urls[position] ?? "");
    examples[index] = value;
    const next = { ...fieldsRef.current, work_example_urls: examples };
    fieldsRef.current = next;
    setFields(next);
    autosave.update(next);
    setIssues((old) => ({ ...old, work_example_urls: "", [`work_example_urls.${index}`]: "" }));
    setError(null);
  }

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (busy) return;
    const validation = validateCreatorStep(fieldsRef.current, "CON-ONB-004");
    setIssues(Object.fromEntries(validation.map(({ field, message }) => [field, message])));
    setError(null);
    if (validation.length) return;
    setBusy(true);
    try {
      const next: CreatorDraftFields = {
        ...fieldsRef.current,
        current_screen: "CON-ONB-005",
        work_example_urls: fieldsRef.current.work_example_urls.map((value) => value.trim()).filter(Boolean),
      };
      fieldsRef.current = next;
      autosave.update(next);
      const saved = await autosave.flush();
      if (saved.current_screen !== "CON-ONB-005") throw new Error("Draft confirmation failed.");
      onSaved(saved);
    } catch {
      setError("Couldn’t save this step. Your links are still here. Retry before continuing.");
    } finally {
      setBusy(false);
    }
  }

  async function goBack() {
    if (busy) return;
    setBusy(true);
    setError(null);
    try { onBack(await autosave.flush()); }
    catch { setError("Couldn’t save your latest links. Retry the draft save before leaving this step."); }
    finally { setBusy(false); }
  }

  const filledCount = fields.work_example_urls.filter((value) => value.trim()).length;

  return <main className={`brand-business brand-business--${appearance}`} aria-labelledby="creator-work-title">
    <div className="brand-business__inner">
      <button className="brand-business__back" type="button" disabled={busy} onClick={() => { void goBack(); }}>← Back</button>
      <Image className="brand-business__wordmark" src="/cosign-wordmark.png" alt="Cosign" width={500} height={140} priority />
      <p className="brand-business__step">Creator setup · 4 of 5</p>
      <h1 id="creator-work-title">Add your work</h1>
      <p className="brand-business__intro">Link to 3–6 examples that show what you make. Your work stays at its original source.</p>
      <form onSubmit={submit} onBlur={() => { void autosave.flush().catch(() => {}); }} noValidate>
        <div className="creator-work__heading"><h2>Your reel</h2><span>{filledCount} of 6 links</span></div>
        <div className="creator-work__grid">
          {Array.from({ length: 6 }, (_, index) => <div className="creator-work__card" key={index}>
            <span className="creator-work__icon" aria-hidden="true">↗</span>
            <label htmlFor={`creator-work-${index}`}>Work example {index + 1}{index >= 3 && <small> Optional</small>}</label>
            <input id={`creator-work-${index}`} type="url" inputMode="url" placeholder="https://"
              value={fields.work_example_urls[index] ?? ""} disabled={busy}
              aria-invalid={Boolean(issues[`work_example_urls.${index}`])}
              aria-describedby={issues[`work_example_urls.${index}`] ? `creator-work-error-${index}` : undefined}
              onChange={(event) => updateExample(index, event.target.value)} />
            {issues[`work_example_urls.${index}`] && <p id={`creator-work-error-${index}`} className="brand-business__field-error">{issues[`work_example_urls.${index}`]}</p>}
          </div>)}
        </div>
        {issues.work_example_urls && <p className="brand-business__field-error">{issues.work_example_urls}</p>}
        {error && <p className="brand-business__error" role="alert">{error}</p>}
        <p className="brand-business__save-status" role="status">{autosave.status === "saved" ? "Draft saved" : autosave.status === "saving" ? "Saving draft…" : autosave.status === "error" ? "Draft couldn’t save. Your links are still here." : "Unsaved changes"}</p>
        {autosave.status === "error" && <button className="brand-business__retry" type="button" disabled={busy}
          onClick={() => { void autosave.flush().then(() => setError(null)).catch(() => setError("Draft still couldn’t save. Retry again.")); }}>Retry draft save</button>}
        <button className="brand-business__continue" type="submit" disabled={busy}>{busy ? "Saving…" : "Continue to review"}</button>
      </form>
    </div>
  </main>;
}
