"use client";

import Image from "next/image";
import { useRef, useState, type FormEvent } from "react";
import { validateBrandStep } from "@/lib/onboarding-validation";
import { useDraftAutosave } from "@/lib/use-draft-autosave";
import type { BrandDraft, BrandDraftFields } from "@/lib/supabase/onboarding-drafts";
import { createProfileMediaUploadPlan, type ProfileMediaUploadPlan } from "@/lib/supabase/profile-media";
import type { OnboardingAppearance } from "./appearance-mode";
import styles from "./setup-steps.module.css";

const INDUSTRIES = [
  "Beauty & personal care",
  "Fashion & accessories",
  "Food & beverage",
  "Home & lifestyle",
  "Health & wellness",
  "Technology",
] as const;

type Props = {
  appearance: OnboardingAppearance;
  brandName: string;
  draft: BrandDraft;
  onUploadLogo: (plan: ProfileMediaUploadPlan, file: File) => Promise<string>;
  onSave: (draft: BrandDraft, fields: BrandDraftFields) => Promise<BrandDraft>;
  onReload: (draft: BrandDraft) => Promise<BrandDraft | null>;
  onSaved: (draft: BrandDraft) => void;
  onBack: () => void;
};

export function BrandBusinessStep({ appearance, brandName, draft, onUploadLogo, onSave, onReload, onSaved, onBack }: Props) {
  const [fields, setFields] = useState<BrandDraftFields>({
    current_screen: "BR-ONB-001",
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
  const [logoName, setLogoName] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const actionInFlight = useRef(false);
  const pendingLogo = useRef<{ plan: ProfileMediaUploadPlan; file: File } | null>(null);
  const [customYearsSelected, setCustomYearsSelected] = useState(
    draft.years_in_business !== null && draft.years_in_business >= 5,
  );
  const [exactYears, setExactYears] = useState(
    draft.years_in_business !== null && draft.years_in_business >= 5 ? String(draft.years_in_business) : "5",
  );
  const [customIndustrySelected, setCustomIndustrySelected] = useState(
    Boolean(draft.industry && !INDUSTRIES.includes(draft.industry as typeof INDUSTRIES[number])),
  );

  function update<K extends keyof BrandDraftFields>(key: K, value: BrandDraftFields[K]) {
    const next = { ...fieldsRef.current, [key]: value };
    fieldsRef.current = next;
    setFields(next);
    autosave.update(next);
    setIssues((old) => ({ ...old, [key]: "" }));
    setError(null);
  }

  async function selectLogo(file: File | undefined) {
    if (!file || actionInFlight.current) return;
    try {
      pendingLogo.current = { plan: createProfileMediaUploadPlan(draft.profile_id, "brand", file), file };
    } catch (cause) {
      pendingLogo.current = null;
      setError(cause instanceof Error ? cause.message : "Choose a JPEG, PNG, or WebP image under 5 MB.");
      return;
    }
    await uploadPendingLogo();
  }

  async function uploadPendingLogo() {
    const pending = pendingLogo.current;
    if (!pending || actionInFlight.current) return;
    actionInFlight.current = true;
    setBusy(true);
    setError(null);
    setIssues((old) => ({ ...old, logo_path: "" }));
    try {
      const path = await onUploadLogo(pending.plan, pending.file);
      update("logo_path", path);
      setLogoName(pending.file.name);
      pendingLogo.current = null;
    } catch (cause) {
      setError(cause instanceof Error ? cause.message : "Couldn’t upload the logo. Retry with the same file.");
    } finally {
      actionInFlight.current = false;
      setBusy(false);
    }
  }

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (actionInFlight.current) return;
    const current = fieldsRef.current;
    const validation = validateBrandStep(current, "BR-ONB-001");
    if (customYearsSelected && (current.years_in_business === null || current.years_in_business < 5)) {
      validation.push({ field: "years_in_business", message: "Enter an exact number of at least 5 years." });
    }
    setIssues(Object.fromEntries(validation.map(({ field, message }) => [field, message])));
    setError(null);
    if (validation.length) return;

    actionInFlight.current = true;
    setBusy(true);
    try {
      const next: BrandDraftFields = {
        ...current,
        current_screen: "BR-ONB-002",
        work_email: current.work_email?.trim() ?? null,
        website: current.website?.trim() || null,
        industry: current.industry?.trim() ?? null,
        about: current.about?.trim() || null,
      };
      fieldsRef.current = next;
      autosave.update(next);
      const saved = await autosave.flush();
      if (saved.current_screen !== "BR-ONB-002") throw new Error("The saved step could not be confirmed.");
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
      await autosave.flush();
      onBack();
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
        const customYears = next.years_in_business !== null && next.years_in_business >= 5;
        setCustomYearsSelected(customYears);
        setExactYears(customYears ? String(next.years_in_business) : "5");
        setCustomIndustrySelected(Boolean(next.industry && !INDUSTRIES.includes(next.industry as typeof INDUSTRIES[number])));
      } else await autosave.flush();
      setError(null);
    }
    catch { setError("Draft save failed. Retry the save."); }
    finally { actionInFlight.current = false; setBusy(false); }
  }

  const selectedYear = fields.years_in_business;

  return (
    <main className={`brand-business brand-business--${appearance} ${styles.shell}`} data-setup-step="brand-1" aria-labelledby="brand-business-title">
      <div className="brand-business__inner">
        <button className="brand-business__back" type="button" disabled={busy} onClick={() => { void goBack(); }}>← Back</button>
        <Image className="brand-business__wordmark" src="/cosign-wordmark-aligned.png" alt="Cosign" width={2100} height={540} priority />
        <p className="brand-business__step">Brand setup · 1 of 3</p>
        <h1 id="brand-business-title">Business details</h1>
        <form onSubmit={submit} onBlur={() => { void autosave.flush().catch(() => {}); }} noValidate>
          <div className="brand-business__field">
            <label htmlFor="brand-business-name">Brand or company name</label>
            <input id="brand-business-name" value={brandName} readOnly />
          </div>
          <div className="brand-business__field">
            <span className="brand-business__field-label">Brand logo</span>
            <label className="brand-business__upload">
              <input id="brand-business-logo" type="file" accept="image/jpeg,image/png,image/webp" disabled={busy}
                aria-invalid={Boolean(issues.logo_path)} aria-describedby="brand-business-logo-hint"
                onChange={(event) => {
                  const file = event.target.files?.[0];
                  event.target.value = "";
                  void selectLogo(file);
                }} />
              <span className="brand-business__upload-mark" aria-hidden="true">+</span>
              <span>{fields.logo_path ? "Change saved logo" : "Choose a logo"}</span>
            </label>
            <p id="brand-business-logo-hint" className={issues.logo_path ? "brand-business__field-error" : "brand-business__hint"}>
              {issues.logo_path || (busy ? "Uploading and registering your logo…" : logoName ? `${logoName} saved` : fields.logo_path ? "Logo saved to this draft" : "JPEG, PNG, or WebP · under 5 MB")}
            </p>
            {pendingLogo.current && error && <button className="brand-business__retry" type="button" disabled={busy}
              onClick={() => { void uploadPendingLogo(); }}>Retry logo upload</button>}
          </div>
          <div className="brand-business__field">
            <label htmlFor="brand-business-email">Work email</label>
            <input id="brand-business-email" type="email" autoComplete="email" value={fields.work_email ?? ""} disabled={busy}
              aria-invalid={Boolean(issues.work_email)} aria-describedby={issues.work_email
                ? "brand-business-email-error brand-business-email-hint" : "brand-business-email-hint"}
              onChange={(event) => update("work_email", event.target.value)} />
            {issues.work_email && <p id="brand-business-email-error" className="brand-business__field-error">{issues.work_email}</p>}
            <p id="brand-business-email-hint" className="brand-business__hint">Required to finish setup.</p>
          </div>
          <div className="brand-business__field">
            <label htmlFor="brand-business-website">Website <span>Optional</span></label>
            <input id="brand-business-website" type="url" inputMode="url" placeholder="https://" value={fields.website ?? ""} disabled={busy}
              aria-invalid={Boolean(issues.website)} aria-describedby={issues.website ? "brand-business-website-error" : undefined}
              onChange={(event) => update("website", event.target.value)} />
            {issues.website && <p id="brand-business-website-error" className="brand-business__field-error">{issues.website}</p>}
          </div>
          <fieldset className="brand-business__fieldset" aria-describedby={issues.years_in_business ? "brand-business-years-error" : undefined}>
            <legend>Years in business</legend>
            <div className="brand-business__years">
              {[0, 1, 2, 3, 4].map((year) => (
                <label key={year} className={!customYearsSelected && selectedYear === year ? "brand-business__choice brand-business__choice--selected" : "brand-business__choice"}>
                  <input type="radio" name="years" checked={!customYearsSelected && selectedYear === year} disabled={busy}
                    onChange={() => { setCustomYearsSelected(false); update("years_in_business", year); }} />
                  <span>{year === 0 ? "New" : `${year} ${year === 1 ? "year" : "years"}`}</span>
                </label>
              ))}
              <label className={customYearsSelected ? "brand-business__choice brand-business__choice--selected" : "brand-business__choice"}>
                <input type="radio" name="years" checked={customYearsSelected} disabled={busy}
                  onChange={() => { setCustomYearsSelected(true); update("years_in_business", Number(exactYears) || 5); }} />
                <span>5+ years</span>
              </label>
            </div>
            {customYearsSelected && <label className="brand-business__exact-years" htmlFor="brand-business-exact-years">Exact years
              <input id="brand-business-exact-years" type="number" min={5} step={1} value={exactYears} disabled={busy}
                onChange={(event) => { setExactYears(event.target.value); update("years_in_business", event.target.value === "" ? null : Number(event.target.value)); }} />
            </label>}
            {issues.years_in_business && <p id="brand-business-years-error" className="brand-business__field-error">{issues.years_in_business}</p>}
          </fieldset>
          <fieldset className="brand-business__fieldset" aria-describedby={issues.industry ? "brand-business-industry-error" : undefined}>
            <legend>Industry or focus</legend>
            <div className="brand-business__industry-list">
              {INDUSTRIES.map((industry) => (
                <label key={industry} className={!customIndustrySelected && fields.industry === industry ? "brand-business__choice brand-business__choice--selected" : "brand-business__choice"}>
                  <input type="radio" name="industry" checked={!customIndustrySelected && fields.industry === industry} disabled={busy}
                    onChange={() => { setCustomIndustrySelected(false); update("industry", industry); }} />
                  <span>{industry}</span>
                </label>
              ))}
              <label className={customIndustrySelected ? "brand-business__choice brand-business__choice--selected" : "brand-business__choice"}>
                <input type="radio" name="industry" checked={customIndustrySelected} disabled={busy}
                  onChange={() => { setCustomIndustrySelected(true); update("industry", ""); }} />
                <span>Other</span>
              </label>
            </div>
            {customIndustrySelected && <label className="brand-business__exact-years" htmlFor="brand-business-other">Describe your focus
              <input id="brand-business-other" type="text" value={fields.industry ?? ""} disabled={busy}
                onChange={(event) => update("industry", event.target.value)} />
            </label>}
            {issues.industry && <p id="brand-business-industry-error" className="brand-business__field-error">{issues.industry}</p>}
          </fieldset>
          <div className="brand-business__field">
            <label htmlFor="brand-business-about">About the brand <span>Optional</span></label>
            <textarea id="brand-business-about" rows={4} value={fields.about ?? ""} disabled={busy}
              onChange={(event) => update("about", event.target.value)} />
          </div>
          {error && <p className="brand-business__error" role="alert">{error}</p>}
          <p className="brand-business__save-status" role="status">{autosave.status === "saved" ? "Draft saved" : autosave.status === "saving" ? "Saving…" : autosave.status === "conflict" ? "Draft changed elsewhere" : autosave.status === "error" ? "Draft save failed." : "Unsaved changes"}</p>
          {(autosave.status === "error" || autosave.status === "conflict") && <button className="brand-business__retry" type="button" disabled={busy} onClick={() => { void retryDraftSave(); }}>{autosave.status === "conflict" ? "Apply my changes" : "Retry draft save"}</button>}
          <button className="brand-business__continue" type="submit" disabled={busy}>{busy ? "Saving…" : "Continue"}</button>
        </form>
      </div>
    </main>
  );
}
