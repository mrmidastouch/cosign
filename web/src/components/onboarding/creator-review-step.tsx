"use client";

import Image from "next/image";
import type { CreatorSocialConnection } from "@/lib/supabase/applications";
import type { CreatorDraft } from "@/lib/supabase/onboarding-drafts";
import type { OnboardingAppearance } from "./appearance-choice";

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
};

export function CreatorReviewStep({ appearance, displayName, handle, connections, draft,
  onEditAccounts, onEditExperience, onEditNiches, onEditWork, onSaveProgress }: Props) {
  const hasVerifiedAccount = connections.some((connection) =>
    connection.ownership_verified_at !== null &&
    ["connected", "sync_pending", "healthy", "permission_limited"].includes(connection.state));

  return <main className={`brand-business brand-business--${appearance}`} aria-labelledby="creator-review-title">
    <div className="brand-business__inner">
      <button className="brand-business__back" type="button" onClick={onEditWork}>← Back</button>
      <Image className="brand-business__wordmark" src="/cosign-wordmark.png" alt="Cosign" width={500} height={140} priority />
      <p className="brand-business__step">Creator setup · 5 of 5</p>
      <h1 id="creator-review-title">Review your profile</h1>
      <p className="brand-business__intro">These details are saved to your account. Check them before finishing setup.</p>
      <section className="brand-review__section" aria-labelledby="creator-review-identity">
        <div className="brand-review__heading"><h2 id="creator-review-identity">Your identity</h2><button onClick={onEditAccounts}>Edit</button></div>
        <dl className="brand-review__list">
          <div><dt>Name</dt><dd>{displayName}</dd></div>
          <div><dt>Cosign handle</dt><dd>@{handle}</dd></div>
          <div><dt>Profile photo</dt><dd>{draft.avatar_path ? "Saved" : "Not added"}</dd></div>
          <div><dt>Social accounts</dt><dd>{connections.length
            ? `${connections.length} account${connections.length === 1 ? "" : "s"} on record` : "None linked"}
            {!hasVerifiedAccount && <span className="brand-review__unverified">Provider verification required before finishing</span>}</dd></div>
        </dl>
      </section>
      <section className="brand-review__section" aria-labelledby="creator-review-experience">
        <div className="brand-review__heading"><h2 id="creator-review-experience">Experience and interests</h2><button onClick={onEditExperience}>Edit</button></div>
        <dl className="brand-review__list">
          <div><dt>Experience</dt><dd>{draft.experience || "Missing"}</dd></div>
          <div><dt>Campaign types</dt><dd>{draft.campaign_types.map((type) => CAMPAIGN_LABELS[type] ?? type).join(", ") || "Missing"}</dd></div>
          <div><dt>About you</dt><dd>{draft.bio || "Not added"}</dd></div>
        </dl>
      </section>
      <section className="brand-review__section" aria-labelledby="creator-review-signature">
        <div className="brand-review__heading"><h2 id="creator-review-signature">Niches and signature</h2><button onClick={onEditNiches}>Edit</button></div>
        <dl className="brand-review__list">
          <div><dt>Niches</dt><dd>{draft.niches.join(", ") || "Missing"}</dd></div>
          <div><dt>Creative Signature</dt><dd>{draft.creative_signature.join(", ") || "Missing"}</dd></div>
        </dl>
      </section>
      <section className="brand-review__section" aria-labelledby="creator-review-work">
        <div className="brand-review__heading"><h2 id="creator-review-work">Your reel</h2><button onClick={onEditWork}>Edit</button></div>
        <ol className="creator-review__work">
          {draft.work_example_urls.map((url, index) => <li key={`${index}-${url}`}>{url}</li>)}
        </ol>
      </section>
      <p className="brand-review__notice" role="status">{hasVerifiedAccount
        ? "Your details are saved. Creator Desk entry is being prepared."
        : "Your profile is saved. Come back after you connect a verified social account to finish setup."}</p>
      <button className="brand-business__continue" type="button" disabled>Finish setup</button>
      <button className="brand-business__save-later" type="button" onClick={onSaveProgress}>
        Save progress and leave setup
      </button>
    </div>
  </main>;
}
