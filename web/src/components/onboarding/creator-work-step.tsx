"use client";

import Image from "next/image";
import { useRef, useState, type FormEvent } from "react";
import {
  isPlaceholderCreatorWorkExampleURL,
  isUsableCreatorWorkExampleURL,
  validateCreatorStep,
} from "@/lib/onboarding-validation";
import { useDraftAutosave } from "@/lib/use-draft-autosave";
import type { CreatorDraft, CreatorDraftFields } from "@/lib/supabase/onboarding-drafts";
import type { OnboardingAppearance } from "./appearance-mode";
import setupStyles from "./setup-steps.module.css";
import styles from "./creator-work-step.module.css";

type Props = {
  appearance: OnboardingAppearance;
  draft: CreatorDraft;
  onSave: (draft: CreatorDraft, fields: CreatorDraftFields) => Promise<CreatorDraft>;
  onReload: (draft: CreatorDraft) => Promise<CreatorDraft | null>;
  onSaved: (draft: CreatorDraft) => void;
  onBack: (draft: CreatorDraft) => void;
};

export function CreatorWorkStep({ appearance, draft, onSave, onReload, onSaved, onBack }: Props) {
  const [fields, setFields] = useState<CreatorDraftFields>({
    current_screen: "CON-ONB-004", avatar_path: draft.avatar_path,
    experience: draft.experience, campaign_types: draft.campaign_types,
    bio: draft.bio, niches: draft.niches,
    creative_signature: draft.creative_signature,
    work_example_urls: draft.work_example_urls,
  });
  const fieldsRef = useRef(fields);
  const autosave = useDraftAutosave(draft, fields, onSave, onReload);
  const [issues, setIssues] = useState<Record<string, string>>({});
  const [error, setError] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const actionInFlight = useRef(false);

  function updateExample(index: number, value: string) {
    const clearedPlaceholderIndexes: number[] = [];
    const examples = Array.from({ length: 6 }, (_, position) => {
      const savedValue = fieldsRef.current.work_example_urls[position] ?? "";
      if (isPlaceholderCreatorWorkExampleURL(savedValue)) {
        clearedPlaceholderIndexes.push(position);
        return "";
      }
      return savedValue;
    });
    examples[index] = value;
    const next = { ...fieldsRef.current, work_example_urls: examples };
    fieldsRef.current = next;
    setFields(next);
    autosave.update(next);
    setIssues((old) => {
      const nextIssues = { ...old, work_example_urls: "", [`work_example_urls.${index}`]: "" };
      for (const clearedIndex of clearedPlaceholderIndexes) {
        nextIssues[`work_example_urls.${clearedIndex}`] = "";
      }
      return nextIssues;
    });
    setError(null);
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
    const validation = validateCreatorStep(fieldsRef.current, "CON-ONB-004");
    setIssues(Object.fromEntries(validation.map(({ field, message }) => [field, message])));
    setError(null);
    if (validation.length) return;
    actionInFlight.current = true;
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

  const filledCount = fields.work_example_urls.filter(isUsableCreatorWorkExampleURL).length;

  return <main className={`brand-business brand-business--${appearance} ${setupStyles.shell}`} data-setup-step="creator-4" aria-labelledby="creator-work-title">
    <div className="brand-business__inner">
      <button className="brand-business__back" type="button" disabled={busy} onClick={() => { void goBack(); }}>← Back</button>
      <Image className="brand-business__wordmark" src="/cosign-wordmark-aligned.png" alt="Cosign" width={2100} height={540} priority />
      <p className="brand-business__step">Creator setup · 4 of 5</p>
      <h1 id="creator-work-title">Work examples</h1>
      <p className="brand-business__intro">Add 3–6 shareable links to published work.</p>
      <form onSubmit={submit} onBlur={() => { void autosave.flush().catch(() => {}); }} noValidate>
        <div className={styles.fieldsHeader}>
          <div><h2>Links</h2><p id="creator-work-guidance">3 required · up to 3 optional. Replace example.com links.</p></div>
          <span aria-label={`${filledCount} of 6 links added`}>{filledCount} of 6</span>
        </div>
        <ol className={styles.list} aria-label="Work example links">
          {Array.from({ length: 6 }, (_, index) => <li className={styles.row} key={index}>
            <span className={styles.number} aria-hidden="true">{String(index + 1).padStart(2, "0")}</span>
            <div className={styles.field}>
              <label htmlFor={`creator-work-${index}`}>
                <span>Work example {index + 1}</span>
                {index >= 3 && <small>Optional</small>}
              </label>
              <input id={`creator-work-${index}`} type="url" inputMode="url"
                placeholder={isPlaceholderCreatorWorkExampleURL(fields.work_example_urls[index] ?? "") ? "Add a real work link" : "https://"}
                value={isPlaceholderCreatorWorkExampleURL(fields.work_example_urls[index] ?? "") ? "" : fields.work_example_urls[index] ?? ""} disabled={busy}
                aria-invalid={Boolean(issues[`work_example_urls.${index}`])}
                aria-describedby={issues[`work_example_urls.${index}`] ? `creator-work-guidance creator-work-error-${index}` : "creator-work-guidance"}
                onChange={(event) => updateExample(index, event.target.value)} />
              {issues[`work_example_urls.${index}`] && <p id={`creator-work-error-${index}`} className="brand-business__field-error">{issues[`work_example_urls.${index}`]}</p>}
            </div>
          </li>)}
        </ol>
        {issues.work_example_urls && <p className="brand-business__field-error">{issues.work_example_urls}</p>}
        {error && <p className="brand-business__error" role="alert">{error}</p>}
        <p className="brand-business__save-status" role="status">{autosave.status === "saved" ? "Saved" : autosave.status === "saving" ? "Saving…" : autosave.status === "conflict" ? "Draft changed elsewhere" : autosave.status === "error" ? "Couldn’t save" : "Unsaved changes"}</p>
        {(autosave.status === "error" || autosave.status === "conflict") && <button className="brand-business__retry" type="button" disabled={busy}
          onClick={() => { void retryDraftSave(); }}>{autosave.status === "conflict" ? "Apply my changes" : "Retry draft save"}</button>}
        <button className="brand-business__continue" type="submit" disabled={busy}>{busy ? "Saving…" : "Continue to review"}</button>
      </form>
    </div>
  </main>;
}
