import Link from "next/link";
import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { CreatorFriendProfileActions, CreatorFriendProfileOwnerGate } from "@/components/community/creator-community";
import styles from "@/components/community/community.module.css";
import { DeskNavigation } from "@/components/desks/desk-navigation";
import { WorkspacePageHeading } from "@/components/desks/workspace-page-heading";
import {
  boardPreviewReady, creatorCommunityPreviewReady, creatorDealsPreviewReady,
  creatorDeskPreviewReady,
} from "@/lib/onboarding-preview-gate";
import { loadCreatorOnboardingResume } from "@/lib/supabase/onboarding-resume";
import { getRequestAuthResponse } from "@/lib/supabase/request-scope";
import {
  getCreatorFriendAnalyticsSharing, getCreatorFriendProfile,
  signedCreatorFriendPortraitUrl,
  type CreatorFriendProfileDetail,
} from "@/lib/supabase/creator-friends";
import { loadAppearance } from "@/lib/supabase/appearance";
import { createServerSupabaseClient } from "@/lib/supabase/server";
import { redirectToSignIn } from "@/lib/supabase/redirect-to-sign-in";

export const dynamic = "force-dynamic";
export const metadata: Metadata = { robots: { index: false, follow: false } };

export default async function CreatorFriendProfilePage({
  params,
}: {
  params: Promise<{ profileId: string }>;
}) {
  if (!creatorCommunityPreviewReady()) notFound();
  const client = await createServerSupabaseClient();
  const { data: auth, error: authError } = await getRequestAuthResponse(client);
  if (authError || !auth.user) return redirectToSignIn();
  const user = auth.user;
  const resume = await loadCreatorOnboardingResume(client).catch(() => null);
  if (!resume || resume.kind !== "creator_ready") notFound();
  const appearance = await loadAppearance(client).catch(() => null) ?? "system";
  const { profileId } = await params;
  let profile: CreatorFriendProfileDetail | null;
  try {
    profile = await getCreatorFriendProfile(client, profileId);
  } catch {
    return <div className={`role-desk role-desk--creator role-desk--${appearance} community-page ${styles.theme}`}>
      <header className={`role-desk__header ${styles.header}`}>
        <Link href="/" aria-label="Cosign home"><img src="/cosign-wordmark-aligned.png" alt="Cosign"/></Link>
        <span className="role-desk__role">Creator Community</span>
      </header>
      <main className={`role-desk__main community-main ${styles.main}`}>
        <Link className="community-profile-back" href="/app/creator/community">‹&nbsp; Back to Community</Link>
        <div className="community-alert" role="alert">
          <p>This Creator profile could not load. Your account and friend connection were not changed.</p>
          <Link href={"/app/creator/community/friends/" + encodeURIComponent(profileId)}>Try again</Link>
        </div>
      </main>
      <DeskNavigation role="creator" current="Community" ready={{
        Desk: creatorDeskPreviewReady(), Board: boardPreviewReady(),
        Deals: creatorDealsPreviewReady(), Community: true,
      }}/>
    </div>;
  }
  if (!profile) notFound();
  const portrait = await signedCreatorFriendPortraitUrl(client, profile).catch(() => null);
  const analyticsSharing = profile.friendship_state === "friends"
    ? await getCreatorFriendAnalyticsSharing(client, profileId).catch(() => null)
    : null;

  return <div className={`role-desk role-desk--creator role-desk--${appearance} community-page ${styles.theme}`}>
    <header className={`role-desk__header ${styles.header}`}>
      <Link href="/" aria-label="Cosign home"><img src="/cosign-wordmark-aligned.png" alt="Cosign"/></Link>
      <span className="role-desk__role">Creator Community</span>
    </header>
    <main className={`role-desk__main community-main ${styles.main}`}>
      <Link className="community-profile-back" href="/app/creator/community">‹&nbsp; Back to Community</Link>
      <CreatorFriendProfileOwnerGate userId={user.id}>
      <article className="community-profile-card">
        <div className="community-profile-identity">
          <span className="community-avatar community-avatar--large" aria-hidden="true">
            {portrait ? <img src={portrait} alt=""/> : profile.display_name.trim()
              .split(/\s+/).slice(0, 2).map((part) => part[0] ?? "").join("").toUpperCase() || "?"}
          </span>
          <WorkspacePageHeading eyebrow="Creator profile" title={profile.display_name}
            description={`@${profile.handle}`}/>
        </div>
        <section className="community-profile-about" aria-labelledby="community-about-title">
          <h2 id="community-about-title">About</h2>
          <p className="community-bio">{profile.bio || "This Creator hasn’t added an introduction yet."}</p>
        </section>
        <div className="community-profile-note">
          <strong>{profile.friendship_state === "friends" ? "Your friend connection"
            : profile.friendship_state === "incoming_pending" ? "Friend request for you"
            : profile.friendship_state === "outgoing_pending" ? "Your request is waiting"
            : "Private by default"}</strong>
          <p>Private deals and payment details stay private. Analytics are shared only with explicit permission. Private messages are available while this friendship is active.</p>
        </div>
        <CreatorFriendProfileActions profile={profile} sharing={analyticsSharing} userId={user.id}/>
      </article>
      </CreatorFriendProfileOwnerGate>
    </main>
    <DeskNavigation role="creator" current="Community" ready={{
      Desk: creatorDeskPreviewReady(), Board: boardPreviewReady(),
      Deals: creatorDealsPreviewReady(), Community: true,
    }}/>
  </div>;
}
