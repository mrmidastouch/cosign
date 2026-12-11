"use client";

import Image from "next/image";
import { useRef, useState } from "react";
import type { CreatorSocialConnection } from "@/lib/supabase/applications";
import type { CreatorDraft } from "@/lib/supabase/onboarding-drafts";
import type { OnboardingAppearance } from "./appearance-mode";
import styles from "./setup-steps.module.css";

const CAMPAIGN_LABELS: Record<string, string> = {
  tiktok_shop: "TikTok Shop", ugc: "UGC", meta_ads: "Meta Ads",
};

type Props = {
  appearance: OnboardingAppearance;
  displayName: string;
  handle: string;
  connections: CreatorSocialConnection[];
  draft: CreatorDraft;
  onEditAccounts: () => void;
  onEditExperience: () => void;
  onEditNiches: () => void;
  onEditWork: () => void;
  onSaveProgress: () => void;
  onComplete: () => Promise<void>;
  canConnectYouTube: boolean;
  onConnectYouTube: () => void;
};

export function CreatorReviewStep({ appearance, displayName, handle, connections, draft,
  onEditAccounts, onEditExperience, onEditNiches, onEditWork, onSaveProgress, onComplete, canConnectYouTube, onConnectYouTube }: Props) {
  const [finishing, setFinishing] = useState(false);
  const finishInFlight = useRef(false);
  const [finishError, setFinishError] = useState<string | null>(null);
  const hasVerifiedAccount = connections.some((connection) =>
    connection.ownership_verified_at !== null &&
    ["connected", "sync_pending", "healthy", "permission_limited"].includes(connection.state));

  async function finishSetup() {
    if (!hasVerifiedAccount || finishing || finishInFlight.current) return;
    finishInFlight.current = true;
    setFinishing(true);
    setFinishError(null);
    try {
      await onComplete();
    } catch {
      setFinishError("Couldn’t finish setup. Try again.");
      finishInFlight.current = false;
      setFinishing(false);
    }
  }

  return <main className={`brand-business brand-business--${appearance} ${styles.shell}`} data-setup-step="creator-5" aria-labelledby="creator-review-title">
    <div className="brand-business__inner">
      <button className="brand-business__back" type="button" disabled={finishing} onClick={onEditWork}>← Back</button>
      <Image className="brand-business__wordmark" src="/cosign-wordmark-aligned.png" alt="Cosign" width={2100} height={540} priority />
      <p className="brand-business__step">Creator setup · 5 of 5</p>
      <h1 id="creator-review-title">Review profile</h1>
      <section className={styles.reviewOverview} aria-label="Creator profile summary">
        <section className={`brand-review__section ${styles.reviewSection} ${styles.reviewIdentity}`} aria-labelledby="creator-review-identity">
          <div className={`brand-review__heading ${styles.reviewHeading}`}>
            <h2 id="creator-review-identity">Profile</h2>
            <button type="button" aria-label="Edit identity" disabled={finishing} onClick={onEditAccounts}>Edit</button>
          </div>
          <dl className={`brand-review__list ${styles.reviewList}`}>
            <div><dt>Name</dt><dd>{displayName}</dd></div>
            <div><dt>Cosign handle</dt><dd>@{handle}</dd></div>
            {draft.avatar_path && <div><dt>Profile photo</dt><dd>Added</dd></div>}
            <div><dt>Social accounts</dt><dd>{connections.length
              ? `${connections.length} account${connections.length === 1 ? "" : "s"} on record` : "None linked"}</dd></div>
          </dl>
        </section>
        <section className={`brand-review__section ${styles.reviewSection} ${styles.reviewExperience}`} aria-labelledby="creator-review-experience">
          <div className={`brand-review__heading ${styles.reviewHeading}`}>
            <h2 id="creator-review-experience">Experience</h2>
            <button type="button" aria-label="Edit experience and interests" disabled={finishing} onClick={onEditExperience}>Edit</button>
          </div>
          <dl className={`brand-review__list ${styles.reviewList}`}>
            <div><dt>Experience</dt><dd>{draft.experience || "Missing"}</dd></div>
            <div><dt>Campaign types</dt><dd>{draft.campaign_types.map((type) => CAMPAIGN_LABELS[type] ?? type).join(", ") || "Missing"}</dd></div>
            {draft.bio && <div><dt>About you</dt><dd>{draft.bio}</dd></div>}
          </dl>
        </section>
        <section className={`brand-review__section ${styles.reviewSection} ${styles.reviewSignature}`} aria-labelledby="creator-review-signature">
          <div className={`brand-review__heading ${styles.reviewHeading}`}>
            <h2 id="creator-review-signature">Niches and creative style</h2>
            <button type="button" aria-label="Edit niches and creative style" disabled={finishing} onClick={onEditNiches}>Edit</button>
          </div>
          <dl className={`brand-review__list ${styles.reviewList}`}>
            <div><dt>Niches</dt><dd>{draft.niches.join(", ") || "Missing"}</dd></div>
            <div><dt>Creative style</dt><dd>{draft.creative_signature.join(", ") || "Missing"}</dd></div>
          </dl>
        </section>
        <section className={`brand-review__section ${styles.reviewSection} ${styles.reviewWork}`} aria-labelledby="creator-review-work">
          <div className={`brand-review__heading ${styles.reviewHeading}`}>
            <h2 id="creator-review-work">Work examples</h2>
            <button type="button" aria-label="Edit work examples" disabled={finishing} onClick={onEditWork}>Edit</button>
          </div>
          <ol className={`creator-review__work ${styles.reviewWorkList}`}>
            {draft.work_example_urls.length
              ? draft.work_example_urls.map((url, index) => <li key={`${index}-${url}`}>{url}</li>)
              : <li>No examples added</li>}
          </ol>
        </section>
      </section>
      <div className={`${styles.reviewGate} ${hasVerifiedAccount ? styles.reviewGateReady : styles.reviewGateBlocked}`}
        id="creator-review-gate" role="status">
        <strong>{hasVerifiedAccount ? "Account verified" : "Account verification required"}</strong>
        <p>{hasVerifiedAccount
          ? "Finish setup to complete your profile."
          : canConnectYouTube ? "Connect a YouTube channel to verify your account and finish setup."
            : "Account linking is unavailable right now. Save and return later."}</p>
      </div>
      {!hasVerifiedAccount && canConnectYouTube && <button className="brand-business__retry" type="button"
        onClick={onConnectYouTube}>Connect YouTube</button>}
      {finishError && <p className="brand-review__error" role="alert">{finishError}</p>}
      <button className="brand-business__continue" type="button" onClick={() => { void finishSetup(); }}
        aria-describedby="creator-review-gate" disabled={!hasVerifiedAccount || finishing}>
        {finishing ? "Finishing…" : "Finish setup"}
      </button>
      <button className="brand-business__save-later" type="button" onClick={onSaveProgress} disabled={finishing}>
        Save and finish later
      </button>
    </div>
  </main>;
}
