import Link from "next/link";
import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { CreatorFriendConversation } from "@/components/community/creator-friend-conversation";
import styles from "@/components/community/community.module.css";
import { DeskNavigation } from "@/components/desks/desk-navigation";
import {
  boardPreviewReady, contentReportsPreviewReady, creatorCommunityPreviewReady, creatorDealsPreviewReady,
  creatorDeskPreviewReady,
} from "@/lib/onboarding-preview-gate";
import { getCreatorFriendThread } from "@/lib/supabase/creator-friend-messages";
import { signedCreatorFriendPortraitUrl } from "@/lib/supabase/creator-friends";
import { loadCreatorOnboardingResume } from "@/lib/supabase/onboarding-resume";
import { loadAppearance } from "@/lib/supabase/appearance";
import { getPublicAuthState } from "@/lib/supabase/request-scope";
import { withBoardReadTimeout } from "@/lib/creator-board-read-timeout";
import { friendMessageRetryHref } from "@/lib/friend-message-route";
import { createServerSupabaseClient } from "@/lib/supabase/server";
import { redirectToSignIn } from "@/lib/supabase/redirect-to-sign-in";

export const dynamic = "force-dynamic";
export const metadata: Metadata = { robots: { index: false, follow: false } };

export default async function CreatorFriendMessagesPage({
  params, searchParams,
}: {
  params: Promise<{ profileId: string }>;
  searchParams: Promise<{ messageNotice?: string | string[]; message?: string | string[] }>;
}) {
  if (!creatorCommunityPreviewReady()) notFound();
  const client = await createServerSupabaseClient();
  const { profileId } = await params;
  if (!/^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i.test(profileId)) notFound();
  const query = await searchParams;
  const noticeId = typeof query.messageNotice === "string" ? query.messageNotice : null;
  const messageId = typeof query.message === "string" ? query.message : null;
  const messageNotice = noticeId && messageId
      && /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i.test(noticeId)
      && /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i.test(messageId)
    ? { notificationId: noticeId, messageId } : null;
  const retryHref = friendMessageRetryHref(profileId, messageNotice);
  function loadFailure(appearance: "light" | "dark" | "system" = "system") {
    return <div className={`role-desk role-desk--creator role-desk--${appearance} community-page ${styles.theme}`}>
      <header className={`role-desk__header ${styles.header}`}>
        <Link href="/" aria-label="Cosign home"><img src="/cosign-wordmark-aligned.png" alt="Cosign"/></Link>
        <span className="role-desk__role">Creator Community</span>
      </header>
      <main className={`role-desk__main community-main ${styles.main}`}>
        <Link className="community-profile-back" href={`/app/creator/community/friends/${encodeURIComponent(profileId)}`}>
          ‹&nbsp; Back to profile
        </Link>
        <div className="community-alert" role="alert">
          <p>Your friend conversation could not load. No message was sent.</p>
          <Link href={retryHref}>Try again</Link>
        </div>
      </main>
      <DeskNavigation role="creator" current="Community" ready={{
        Desk: creatorDeskPreviewReady(), Board: boardPreviewReady(),
        Deals: creatorDealsPreviewReady(), Community: true,
      }}/>
    </div>;
  }
  const auth = await getPublicAuthState(client);
  if (auth.status === "anonymous") return redirectToSignIn();
  if (auth.status !== "authenticated") return loadFailure();
  const user = auth.user;
  const [resume, savedAppearance] = await Promise.all([
    withBoardReadTimeout(loadCreatorOnboardingResume(client)).catch(() => null),
    withBoardReadTimeout(loadAppearance(client)).catch(() => null),
  ]);
  const appearance = savedAppearance ?? "system";
  if (!resume) return loadFailure(appearance);
  if (resume.kind !== "creator_ready") notFound();
  let thread;
  try {
    thread = await withBoardReadTimeout(getCreatorFriendThread(client, profileId));
  } catch {
    return loadFailure(appearance);
  }
  if (!thread) notFound();
  const portraitUrl = await withBoardReadTimeout(signedCreatorFriendPortraitUrl(client, thread)).catch(() => null);

  return <div className={`role-desk role-desk--creator role-desk--${appearance} community-page ${styles.theme}`}>
    <header className={`role-desk__header ${styles.header}`}>
      <Link href="/" aria-label="Cosign home"><img src="/cosign-wordmark-aligned.png" alt="Cosign"/></Link>
      <span className="role-desk__role">Creator Community</span>
    </header>
    <main className={`role-desk__main community-main friend-chat-shell ${styles.main}`}>
      <CreatorFriendConversation key={`${user.id.toLowerCase()}:${thread.thread_id.toLowerCase()}:${thread.profile_id.toLowerCase()}`}
        threadId={thread.thread_id} userId={user.id}
        messageNotice={messageNotice}
        reportsReady={contentReportsPreviewReady()}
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
