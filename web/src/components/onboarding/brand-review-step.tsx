"use client";

import Image from "next/image";
import { useState } from "react";
import type { BrandDraft } from "@/lib/supabase/onboarding-drafts";
import type { OnboardingAppearance } from "./appearance-choice";

const LABELS: Record<string, string> = {
  tiktok_shop: "TikTok Shop",
  ugc: "UGC",
  meta_ads: "Meta Ads",
};

type Props = {
  appearance: OnboardingAppearance;
  brandName: string;
  draft: BrandDraft;
  onEditBusiness: () => void;
  onEditIntent: () => void;
  onSaveProgress: () => void;
  workEmailVerified: boolean;
  onComplete: () => Promise<void>;
};

export function BrandReviewStep({ appearance, brandName, draft, onEditBusiness, onEditIntent,
  onSaveProgress, workEmailVerified, onComplete }: Props) {
  const [finishing, setFinishing] = useState(false);
  const [finishError, setFinishError] = useState<string | null>(null);

  async function finishSetup() {
    if (!workEmailVerified || finishing) return;
    setFinishing(true);
    setFinishError(null);
    try {
      await onComplete();
    } catch {
      setFinishError("We couldn’t finish setup. Your saved details are safe; try again or review them.");
      setFinishing(false);
    }
  }

  return (
    <main className={`brand-business brand-business--${appearance}`} aria-labelledby="brand-review-title">
      <div className="brand-business__inner">
        <button className="brand-business__back" type="button" onClick={onEditIntent}>← Back</button>
        <Image className="brand-business__wordmark" src="/cosign-wordmark.png" alt="Cosign" width={500} height={140} priority />
        <p className="brand-business__step">Brand setup · 3 of 3</p>
        <h1 id="brand-review-title">Review your Brand setup</h1>
        <p className="brand-business__intro">These details are saved to your private draft. Check them before finishing setup.</p>
        <section className="brand-review__section" aria-labelledby="brand-review-business">
          <div className="brand-review__heading">
            <h2 id="brand-review-business">Business profile</h2>
            <button type="button" onClick={onEditBusiness}>Edit</button>
          </div>
          <dl className="brand-review__list">
            <div><dt>Brand name</dt><dd>{brandName}</dd></div>
            <div><dt>Logo</dt><dd>{draft.logo_path ? "Saved" : "Missing"}</dd></div>
            <div><dt>Work email</dt><dd>{draft.work_email || "Missing"} <span className={workEmailVerified ? "brand-review__verified" : "brand-review__unverified"}>{workEmailVerified ? "Verified" : "Not verified"}</span></dd></div>
            <div><dt>Website</dt><dd>{draft.website || "Not added"}</dd></div>
            <div><dt>Years in business</dt><dd>{draft.years_in_business ?? "Missing"}</dd></div>
            <div><dt>Industry or focus</dt><dd>{draft.industry || "Missing"}</dd></div>
            <div><dt>About the brand</dt><dd>{draft.about || "Not added"}</dd></div>
          </dl>
        </section>
        <section className="brand-review__section" aria-labelledby="brand-review-intent">
          <div className="brand-review__heading">
            <h2 id="brand-review-intent">Creator work</h2>
            <button type="button" onClick={onEditIntent}>Edit</button>
          </div>
          <dl className="brand-review__list">
            <div><dt>Campaign types</dt><dd>{draft.campaign_types.map((type) => LABELS[type] ?? type).join(", ") || "None selected"}</dd></div>
            <div><dt>Success goal</dt><dd>{draft.partnership_goal || "Not added"}</dd></div>
          </dl>
        </section>
        <p className="brand-review__notice" role="status">
          {workEmailVerified
            ? "Your work email is verified. Finish setup to open your Brand Desk."
            : "Your Brand draft is saved. Work-email verification isn’t available in this build, so setup can’t finish yet."}
        </p>
        {finishError && <p className="brand-review__error" role="alert">{finishError}</p>}
        <button className="brand-business__continue" type="button" onClick={() => { void finishSetup(); }}
          disabled={!workEmailVerified || finishing}>
          {finishing ? "Finishing…" : "Finish setup"}
        </button>
        <button className="brand-business__save-later" type="button" onClick={onSaveProgress} disabled={finishing}>
          Save progress and leave setup
        </button>
      </div>
    </main>
  );
}
