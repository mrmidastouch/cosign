import Link from "next/link";
import type { Metadata } from "next";
import { notFound, redirect } from "next/navigation";
import { CreatorFriendProfileActions } from "@/components/community/creator-community";
import { DeskNavigation } from "@/components/desks/desk-navigation";
import {
  boardPreviewReady, creatorCommunityPreviewReady, creatorDealsPreviewReady,
  creatorDeskPreviewReady,
} from "@/lib/onboarding-preview-gate";
import { loadCreatorOnboardingResume } from "@/lib/supabase/onboarding-resume";
import {
  getCreatorFriendProfile, signedCreatorFriendPortraitUrl,
  type CreatorFriendProfileDetail,
} from "@/lib/supabase/creator-friends";
import { createServerSupabaseClient } from "@/lib/supabase/server";

export const dynamic = "force-dynamic";
export const metadata: Metadata = { robots: { index: false, follow: false } };

export default async function CreatorFriendProfilePage({
  params,
}: {
  params: Promise<{ profileId: string }>;
}) {
  if (!creatorCommunityPreviewReady()) notFound();
  const client = await createServerSupabaseClient();
  const { data: auth, error: authError } = await client.auth.getUser();
  if (authError || !auth.user) redirect("/auth");
  const resume = await loadCreatorOnboardingResume(client).catch(() => null);
  if (!resume || resume.kind !== "creator_ready") notFound();
  const { profileId } = await params;
  let profile: CreatorFriendProfileDetail | null;
  try {
    profile = await getCreatorFriendProfile(client, profileId);
  } catch {
    return <div className="role-desk role-desk--creator community-page">
      <header className="role-desk__header">
        <Link href="/" aria-label="Cosign home"><img src="/cosign-wordmark.png" alt="Cosign"/></Link>
        <span className="role-desk__role">Creator Community</span>
      </header>
      <main className="role-desk__main community-main">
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

  return <div className="role-desk role-desk--creator community-page">
    <header className="role-desk__header">
      <Link href="/" aria-label="Cosign home"><img src="/cosign-wordmark.png" alt="Cosign"/></Link>
      <span className="role-desk__role">Creator Community</span>
    </header>
    <main className="role-desk__main community-main">
      <Link className="community-profile-back" href="/app/creator/community">‹&nbsp; Back to Community</Link>
      <article className="community-profile-card">
        <p className="role-desk__eyebrow">Creator profile</p>
        <div className="community-profile-identity">
          <span className="community-avatar community-avatar--large" aria-hidden="true">
            {portrait ? <img src={portrait} alt=""/> : profile.display_name.trim()
              .split(/\s+/).slice(0, 2).map((part) => part[0] ?? "").join("").toUpperCase() || "?"}
          </span>
          <div><h1>{profile.display_name}</h1><p className="community-handle">@{profile.handle}</p></div>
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
          <p>Cosign does not share private deal details or analytics here. Private messages are available while this friendship is active.</p>
        </div>
        <CreatorFriendProfileActions profile={profile}/>
      </article>
    </main>
    <DeskNavigation role="creator" current="Community" ready={{
      Desk: creatorDeskPreviewReady(), Board: boardPreviewReady(),
      Deals: creatorDealsPreviewReady(), Community: true,
    }}/>
  </div>;
}
