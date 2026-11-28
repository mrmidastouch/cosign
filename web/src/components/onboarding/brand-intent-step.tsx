"use client";

import Image from "next/image";
import { useRef, useState, type FormEvent } from "react";
import { validateBrandStep } from "@/lib/onboarding-validation";
import { useDraftAutosave } from "@/lib/use-draft-autosave";
import type { BrandDraft, BrandDraftFields } from "@/lib/supabase/onboarding-drafts";
import type { OnboardingAppearance } from "./appearance-mode";
import styles from "./setup-steps.module.css";

const CAMPAIGN_TYPES = [
  { value: "tiktok_shop", label: "TikTok Shop" },
  { value: "ugc", label: "UGC" },
  { value: "meta_ads", label: "Meta Ads" },
] as const;

type CampaignType = BrandDraftFields["campaign_types"][number];

type Props = {
  appearance: OnboardingAppearance;
  draft: BrandDraft;
  onSave: (draft: BrandDraft, fields: BrandDraftFields) => Promise<BrandDraft>;
  onReload: (draft: BrandDraft) => Promise<BrandDraft | null>;
  onSaved: (draft: BrandDraft) => void;
  onBack: (draft: BrandDraft) => void;
};

export function BrandIntentStep({ appearance, draft, onSave, onReload, onSaved, onBack }: Props) {
  const [fields, setFields] = useState<BrandDraftFields>({
    current_screen: "BR-ONB-002",
    logo_path: draft.logo_path,
    work_email: draft.work_email,
    website: draft.website,
    phone: draft.phone,
    years_in_business: draft.years_in_business,
    industry: draft.industry,
    about: draft.about,
    campaign_types: draft.campaign_types,
    partnership_goal: draft.partnership_goal,
  });
  const fieldsRef = useRef(fields);
  const autosave = useDraftAutosave(draft, fields, onSave, onReload);
  const [issues, setIssues] = useState<Record<string, string>>({});
  const [error, setError] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const actionInFlight = useRef(false);

  function update(next: BrandDraftFields) {
    fieldsRef.current = next;
    setFields(next);
    autosave.update(next);
    setError(null);
  }

  function toggle(type: CampaignType) {
    const current = fieldsRef.current;
    const campaignTypes = current.campaign_types.includes(type)
      ? current.campaign_types.filter((item) => item !== type)
      : [...current.campaign_types, type];
    update({ ...current, campaign_types: campaignTypes });
    setIssues((old) => ({ ...old, campaign_types: "" }));
  }

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (actionInFlight.current) return;
    const current = fieldsRef.current;
    const validation = validateBrandStep(current, "BR-ONB-002");
    setIssues(Object.fromEntries(validation.map(({ field, message }) => [field, message])));
    setError(null);
    if (validation.length) return;

    actionInFlight.current = true;
    setBusy(true);
    try {
      const next: BrandDraftFields = {
        ...current,
        current_screen: "BR-ONB-003",
        partnership_goal: current.partnership_goal?.trim() || null,
      };
      fieldsRef.current = next;
      autosave.update(next);
      const saved = await autosave.flush();
      if (saved.current_screen !== "BR-ONB-003") throw new Error("The saved step could not be confirmed.");
      onSaved(saved);
    } catch {
      setError("Couldn’t save this step. Check for changes on another device, then retry.");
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
      setError("Couldn’t save changes. Retry before leaving this step.");
    } finally {
      actionInFlight.current = false;
      setBusy(false);
    }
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
    }
    catch { setError("Draft save failed. Retry the save."); }
    finally { actionInFlight.current = false; setBusy(false); }
  }

  return (
    <main className={`brand-business brand-business--${appearance} ${styles.shell}`} data-setup-step="brand-2" aria-labelledby="brand-intent-title">
      <div className="brand-business__inner">
        <button className="brand-business__back" type="button" disabled={busy} onClick={() => { void goBack(); }}>← Back</button>
        <Image className="brand-business__wordmark" src="/cosign-wordmark-aligned.png" alt="Cosign" width={2100} height={540} priority />
        <p className="brand-business__step">Brand setup · 2 of 3</p>
        <h1 id="brand-intent-title">Campaign preferences</h1>
        <form onSubmit={submit} onBlur={() => { void autosave.flush().catch(() => {}); }} noValidate>
          <fieldset className="brand-business__fieldset" aria-describedby={issues.campaign_types ? "brand-intent-types-error" : undefined}>
            <legend>Campaign types</legend>
            <div className="brand-business__industry-list">
              {CAMPAIGN_TYPES.map(({ value, label }) => (
                <label key={value} className={fields.campaign_types.includes(value)
                  ? "brand-business__choice brand-business__choice--selected" : "brand-business__choice"}>
                  <input type="checkbox" name="campaignTypes" value={value} checked={fields.campaign_types.includes(value)}
                    disabled={busy} onChange={() => toggle(value)} />
                  <span>{label}</span>
                </label>
              ))}
            </div>
            {issues.campaign_types && <p id="brand-intent-types-error" className="brand-business__field-error">{issues.campaign_types}</p>}
          </fieldset>
          <div className="brand-business__field">
            <label htmlFor="brand-intent-goal">Partnership goal <span>Optional</span></label>
            <textarea id="brand-intent-goal" rows={4} value={fields.partnership_goal ?? ""} disabled={busy}
              onChange={(event) => update({ ...fieldsRef.current, partnership_goal: event.target.value })} />
          </div>
          {error && <p className="brand-business__error" role="alert">{error}</p>}
          <p className="brand-business__save-status" role="status">{autosave.status === "saved" ? "Draft saved" : autosave.status === "saving" ? "Saving…" : autosave.status === "conflict" ? "Draft changed elsewhere" : autosave.status === "error" ? "Draft save failed." : "Unsaved changes"}</p>
          {(autosave.status === "error" || autosave.status === "conflict") && <button className="brand-business__retry" type="button" disabled={busy} onClick={() => { void retryDraftSave(); }}>{autosave.status === "conflict" ? "Apply my changes" : "Retry draft save"}</button>}
          <button className="brand-business__continue" type="submit" disabled={busy}>
            {busy ? "Saving…" : "Continue to review"}
          </button>
        </form>
      </div>
    </main>
  );
}
