import Link from "next/link";
import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { CreatorFriendConversation } from "@/components/community/creator-friend-conversation";
import { DeskNavigation } from "@/components/desks/desk-navigation";
import {
  boardPreviewReady, creatorCommunityPreviewReady, creatorDealsPreviewReady,
  creatorDeskPreviewReady,
} from "@/lib/onboarding-preview-gate";
import { getCreatorFriendThread } from "@/lib/supabase/creator-friend-messages";
import { signedCreatorFriendPortraitUrl } from "@/lib/supabase/creator-friends";
import { loadCreatorOnboardingResume } from "@/lib/supabase/onboarding-resume";
import { loadAppearance } from "@/lib/supabase/appearance";
import { createServerSupabaseClient } from "@/lib/supabase/server";
import { redirectToSignIn } from "@/lib/supabase/redirect-to-sign-in";

export const dynamic = "force-dynamic";
export const metadata: Metadata = { robots: { index: false, follow: false } };

export default async function CreatorFriendMessagesPage({
  params,
}: {
  params: Promise<{ profileId: string }>;
}) {
  if (!creatorCommunityPreviewReady()) notFound();
  const client = await createServerSupabaseClient();
  const { data: auth, error: authError } = await client.auth.getUser();
  const user = auth.user;
  if (authError || !user) return redirectToSignIn();
  const resume = await loadCreatorOnboardingResume(client).catch(() => null);
  if (!resume || resume.kind !== "creator_ready") notFound();
  const appearance = await loadAppearance(client).catch(() => null) ?? "system";
  const { profileId } = await params;
  if (!/^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i.test(profileId)) notFound();
  let thread;
  try {
    thread = await getCreatorFriendThread(client, profileId);
  } catch {
    return <div className={`role-desk role-desk--creator role-desk--${appearance} community-page`}>
      <header className="role-desk__header">
        <Link href="/" aria-label="Cosign home"><img src="/cosign-wordmark.png" alt="Cosign"/></Link>
        <span className="role-desk__role">Creator Community</span>
      </header>
      <main className="role-desk__main community-main">
        <Link className="community-profile-back" href={`/app/creator/community/friends/${encodeURIComponent(profileId)}`}>
          ‹&nbsp; Back to profile
        </Link>
        <div className="community-alert" role="alert">
          <p>Your friend conversation could not load. No message was sent.</p>
          <Link href={`/app/creator/community/friends/${encodeURIComponent(profileId)}/messages`}>Try again</Link>
        </div>
      </main>
      <DeskNavigation role="creator" current="Community" ready={{
        Desk: creatorDeskPreviewReady(), Board: boardPreviewReady(),
        Deals: creatorDealsPreviewReady(), Community: true,
      }}/>
    </div>;
  }
  if (!thread) notFound();
  const portraitUrl = await signedCreatorFriendPortraitUrl(client, thread).catch(() => null);

  return <div className={`role-desk role-desk--creator role-desk--${appearance} community-page`}>
    <header className="role-desk__header">
      <Link href="/" aria-label="Cosign home"><img src="/cosign-wordmark.png" alt="Cosign"/></Link>
      <span className="role-desk__role">Creator Community</span>
    </header>
    <main className="role-desk__main community-main friend-chat-shell">
      <CreatorFriendConversation threadId={thread.thread_id} userId={user.id}
        friend={{
          profileId: thread.profile_id, handle: thread.handle,
          displayName: thread.display_name, portraitUrl,
        }}/>
    </main>
    <DeskNavigation role="creator" current="Community" ready={{
      Desk: creatorDeskPreviewReady(), Board: boardPreviewReady(),
      Deals: creatorDealsPreviewReady(), Community: true,
    }}/>
  </div>;
}
