"use client";

import Image from "next/image";
import { useRef, useState } from "react";
import type { BrandDraft } from "@/lib/supabase/onboarding-drafts";
import {
  brandWorkEmailVerificationErrorCode,
  brandWorkEmailVerificationMessage,
} from "@/lib/supabase/brand-work-email-verification";
import type { OnboardingAppearance } from "./appearance-mode";
import styles from "./setup-steps.module.css";
import verificationStyles from "./brand-work-email-verification.module.css";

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
  onRequestWorkEmailVerification: () => Promise<void>;
  onRefreshWorkEmailVerification: () => Promise<boolean>;
  onComplete: () => Promise<void>;
};

export function BrandReviewStep({ appearance, brandName, draft, onEditBusiness, onEditIntent,
  onSaveProgress, workEmailVerified, onRequestWorkEmailVerification,
  onRefreshWorkEmailVerification, onComplete }: Props) {
  const [finishing, setFinishing] = useState(false);
  const finishInFlight = useRef(false);
  const [finishError, setFinishError] = useState<string | null>(null);
  const [requestingVerification, setRequestingVerification] = useState(false);
  const [verificationMessage, setVerificationMessage] = useState<string | null>(null);
  const [checkingVerification, setCheckingVerification] = useState(false);

  async function requestVerification() {
    if (requestingVerification || workEmailVerified || !draft.work_email) return;
    setRequestingVerification(true);
    setVerificationMessage(null);
    try {
      await onRequestWorkEmailVerification();
      setVerificationMessage(`Check ${draft.work_email} for a verification link. It expires in 30 minutes.`);
    } catch (error) {
      setVerificationMessage(brandWorkEmailVerificationMessage(
        brandWorkEmailVerificationErrorCode(error),
      ));
    } finally {
      setRequestingVerification(false);
    }
  }

  async function refreshVerification() {
    if (checkingVerification || workEmailVerified) return;
    setCheckingVerification(true);
    setVerificationMessage(null);
    try {
      const verified = await onRefreshWorkEmailVerification();
      setVerificationMessage(verified
        ? "Verification complete. Finish setup."
        : "Verification not confirmed. Open the email link, then check again.");
    } catch {
      setVerificationMessage("Couldn’t check verification. Try again.");
    } finally {
      setCheckingVerification(false);
    }
  }

  async function finishSetup() {
    if (!workEmailVerified || finishing || finishInFlight.current) return;
    finishInFlight.current = true;
    setFinishing(true);
    setFinishError(null);
    try {
      await onComplete();
    } catch {
      setFinishError("Setup could not be completed. Review your details and try again.");
      finishInFlight.current = false;
      setFinishing(false);
    }
  }

  return (
    <main className={`brand-business brand-business--${appearance} ${styles.shell}`} data-setup-step="brand-3" aria-labelledby="brand-review-title">
      <div className="brand-business__inner">
        <button className="brand-business__back" type="button" disabled={finishing} onClick={onEditIntent}>← Back</button>
        <Image className="brand-business__wordmark" src="/cosign-wordmark-aligned.png" alt="Cosign" width={2100} height={540} priority />
        <p className="brand-business__step">Brand setup · 3 of 3</p>
        <h1 id="brand-review-title">Review setup</h1>
        <section className={`${styles.reviewOverview} ${styles.brandReviewOverview}`} aria-label="Brand profile summary">
          <section className={`brand-review__section ${styles.reviewSection} ${styles.brandReviewBusiness}`} aria-labelledby="brand-review-business">
            <div className={`brand-review__heading ${styles.reviewHeading}`}>
              <h2 id="brand-review-business">Business profile</h2>
              <button type="button" aria-label="Edit business profile" disabled={finishing} onClick={onEditBusiness}>Edit</button>
            </div>
            <dl className={`brand-review__list ${styles.brandReviewFields}`}>
              <div><dt>Selected workspace</dt><dd>{brandName}</dd></div>
              <div><dt>Logo</dt><dd>{draft.logo_path ? "Added" : "Not added"}</dd></div>
              <div><dt>Work email</dt><dd>{draft.work_email || "Missing"}{draft.work_email && <span className={workEmailVerified ? "brand-review__verified" : "brand-review__unverified"}>{workEmailVerified ? "Verified" : "Not verified"}</span>}</dd></div>
              {draft.website && <div><dt>Website</dt><dd>{draft.website}</dd></div>}
              <div><dt>Years in business</dt><dd>{draft.years_in_business ?? "Missing"}</dd></div>
              <div><dt>Industry or focus</dt><dd>{draft.industry || "Missing"}</dd></div>
              {draft.about && <div className={styles.reviewFieldWide}><dt>About the brand</dt><dd>{draft.about}</dd></div>}
            </dl>
          </section>
          <section className={`brand-review__section ${styles.reviewSection} ${styles.brandReviewIntent}`} aria-labelledby="brand-review-intent">
            <div className={`brand-review__heading ${styles.reviewHeading}`}>
              <h2 id="brand-review-intent">Campaign preferences</h2>
              <button type="button" aria-label="Edit campaign preferences" disabled={finishing} onClick={onEditIntent}>Edit</button>
            </div>
            <dl className={`brand-review__list ${styles.brandReviewFields} ${styles.brandReviewIntentFields}`}>
              <div><dt>Campaign types</dt><dd>{draft.campaign_types.map((type) => LABELS[type] ?? type).join(", ") || "None selected"}</dd></div>
              {draft.partnership_goal && <div><dt>Partnership goal</dt><dd>{draft.partnership_goal}</dd></div>}
            </dl>
          </section>
        </section>
        <div className={`${styles.reviewGate} ${workEmailVerified ? styles.reviewGateReady : styles.reviewGateBlocked}`}
          id="brand-review-gate" role="status">
          <strong>{workEmailVerified
            ? "Work email verified"
            : draft.work_email ? "Verify your work email to finish setup" : "Add a work email to continue"}</strong>
          <p>{workEmailVerified
            ? "Finish setup to complete your profile."
            : draft.work_email ? "Send the link, then check again." : "Edit your Business profile to add one."}</p>
        </div>
        {!workEmailVerified && <div className={verificationStyles.actions}>
          <button className={`brand-business__continue ${verificationStyles.action}`} type="button" onClick={() => { void requestVerification(); }}
            disabled={!draft.work_email || requestingVerification || checkingVerification}>
            {requestingVerification ? "Sending link…" : "Send verification link"}
          </button>
          <button className={`brand-business__save-later ${verificationStyles.action}`} type="button" onClick={() => { void refreshVerification(); }}
            disabled={!draft.work_email || requestingVerification || checkingVerification}>
            {checkingVerification ? "Checking…" : "Check verification"}
          </button>
        </div>}
        {verificationMessage && <p className={verificationStyles.message} role="status">{verificationMessage}</p>}
        {finishError && <p className="brand-review__error" role="alert">{finishError}</p>}
        <button className="brand-business__continue" type="button" onClick={() => { void finishSetup(); }}
          aria-describedby="brand-review-gate" disabled={!workEmailVerified || finishing}>
          {finishing ? "Finishing…" : "Finish setup"}
        </button>
        <button className="brand-business__save-later" type="button" onClick={onSaveProgress} disabled={finishing}>
          Save and exit setup
        </button>
      </div>
    </main>
  );
}
