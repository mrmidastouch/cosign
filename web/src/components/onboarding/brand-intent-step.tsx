"use client";

import Image from "next/image";
import { useState, type FormEvent } from "react";
import { validateBrandStep } from "@/lib/onboarding-validation";
import type { BrandDraft, BrandDraftFields } from "@/lib/supabase/onboarding-drafts";
import type { OnboardingAppearance } from "./appearance-choice";

const CAMPAIGN_TYPES = [
  { value: "tiktok_shop", label: "TikTok Shop" },
  { value: "ugc", label: "UGC" },
  { value: "meta_ads", label: "Meta Ads" },
] as const;

type CampaignType = BrandDraftFields["campaign_types"][number];

type Props = {
  appearance: OnboardingAppearance;
  draft: BrandDraft;
  onSave: (fields: BrandDraftFields) => Promise<BrandDraft>;
  onSaved: (draft: BrandDraft) => void;
  onBack: () => void;
};

export function BrandIntentStep({ appearance, draft, onSave, onSaved, onBack }: Props) {
  const [campaignTypes, setCampaignTypes] = useState<CampaignType[]>(draft.campaign_types);
  const [goal, setGoal] = useState(draft.partnership_goal ?? "");
  const [issues, setIssues] = useState<Record<string, string>>({});
  const [error, setError] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);

  function toggle(type: CampaignType) {
    setCampaignTypes((current) => current.includes(type)
      ? current.filter((item) => item !== type)
      : [...current, type]);
    setIssues((old) => ({ ...old, campaign_types: "" }));
    setError(null);
  }

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (busy) return;
    const fields: BrandDraftFields = {
      current_screen: "BR-ONB-003",
      logo_path: draft.logo_path,
      work_email: draft.work_email,
      website: draft.website,
      phone: draft.phone,
      years_in_business: draft.years_in_business,
      industry: draft.industry,
      about: draft.about,
      campaign_types: campaignTypes,
      partnership_goal: goal.trim() || null,
    };
    const validation = validateBrandStep(fields, "BR-ONB-002");
    setIssues(Object.fromEntries(validation.map(({ field, message }) => [field, message])));
    setError(null);
    if (validation.length) return;

    setBusy(true);
    try {
      const saved = await onSave(fields);
      if (saved.current_screen !== "BR-ONB-003") throw new Error("The saved step could not be confirmed.");
      onSaved(saved);
    } catch {
      setError("Couldn’t save this step. Your selections are still here. Reload if this draft changed on another device.");
    } finally {
      setBusy(false);
    }
  }

  return (
    <main className={`brand-business brand-business--${appearance}`} aria-labelledby="brand-intent-title">
      <div className="brand-business__inner">
        <button className="brand-business__back" type="button" disabled={busy} onClick={onBack}>← Back</button>
        <Image className="brand-business__wordmark" src="/cosign-wordmark.png" alt="Cosign" width={500} height={140} priority />
        <p className="brand-business__step">Brand setup · 2 of 3</p>
        <h1 id="brand-intent-title">What kind of creator work do you need?</h1>
        <p className="brand-business__intro">Choose the work your Brand wants to explore. You can change this later.</p>
        <form onSubmit={submit} noValidate>
          <fieldset className="brand-business__fieldset" aria-describedby={issues.campaign_types ? "brand-intent-types-error" : undefined}>
            <legend>Campaign types</legend>
            <div className="brand-business__industry-list">
              {CAMPAIGN_TYPES.map(({ value, label }) => (
                <label key={value} className={campaignTypes.includes(value)
                  ? "brand-business__choice brand-business__choice--selected" : "brand-business__choice"}>
                  <input type="checkbox" name="campaignTypes" value={value} checked={campaignTypes.includes(value)}
                    disabled={busy} onChange={() => toggle(value)} />
                  <span>{label}</span>
                </label>
              ))}
            </div>
            {issues.campaign_types && <p id="brand-intent-types-error" className="brand-business__field-error">{issues.campaign_types}</p>}
          </fieldset>
          <div className="brand-business__field">
            <label htmlFor="brand-intent-goal">What would success look like? <span>Optional</span></label>
            <textarea id="brand-intent-goal" rows={4} value={goal} disabled={busy}
              onChange={(event) => { setGoal(event.target.value); setError(null); }} />
            <p className="brand-business__hint">A short note helps creators understand what you hope to make together.</p>
          </div>
          {error && <p className="brand-business__error" role="alert">{error}</p>}
          <button className="brand-business__continue" type="submit" disabled={busy}>
            {busy ? "Saving…" : "Continue to review"}
          </button>
        </form>
      </div>
    </main>
  );
}
