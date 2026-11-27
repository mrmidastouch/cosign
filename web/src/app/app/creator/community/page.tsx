import type { Metadata } from "next";
import Link from "next/link";
import { notFound } from "next/navigation";
import { CreatorCommunity } from "@/components/community/creator-community";
import { WorkspacePageHeading } from "@/components/desks/workspace-page-heading";
import styles from "@/components/community/community.module.css";
import { circleInvitationTargetStatus } from "@/lib/circle-invitation-target";
import { readCreatorCircleDestination } from "@/lib/creator-circle-destination";
import {
  boardPreviewReady, creatorCirclesPreviewReady, creatorCommunityPreviewReady, creatorDealsPreviewReady,
  creatorDeskPreviewReady,
} from "@/lib/onboarding-preview-gate";
import { loadCreatorOnboardingResume } from "@/lib/supabase/onboarding-resume";
import { loadAppearance } from "@/lib/supabase/appearance";
import { getRequestAuthResponse } from "@/lib/supabase/request-scope";
import { createServerSupabaseClient } from "@/lib/supabase/server";
import { redirectToSignIn } from "@/lib/supabase/redirect-to-sign-in";

export const dynamic = "force-dynamic";
export const metadata: Metadata = { robots: { index: false, follow: false } };

function CircleInvitationUnavailable({ appearance }: { appearance: "light" | "dark" | "system" }) {
  return <div className={`role-desk role-desk--creator role-desk--${appearance} community-page ${styles.theme}`}>
    <header className={`role-desk__header ${styles.header}`}>
      <Link href="/" aria-label="Cosign home"><img src="/cosign-wordmark-aligned.png" alt="Cosign"/></Link>
      <span className="role-desk__role">Creator Community</span>
    </header>
    <main className={`role-desk__main community-main ${styles.main}`}>
      <WorkspacePageHeading eyebrow="Creator to Creator" title="Circle invitation unavailable"/>
      <p className="community-empty" role="status">
        This Circle invitation can’t be opened in this environment right now.
        Return to Notifications to check for updates.
      </p>
      <Link className="community-small-link" href="/notifications">Back to notifications</Link>
    </main>
  </div>;
}

export default async function CreatorCommunityPage({
  searchParams,
}: {
  searchParams: Promise<{
    circleInvite?: string | string[];
    friendBucket?: string | string[];
    connection?: string | string[];
    event?: string | string[];
    section?: string | string[];
    circle?: string | string[];
    channel?: string | string[];
    message?: string | string[];
    notice?: string | string[];
  }>;
}) {
  const params = await searchParams;
  const circleDestination = readCreatorCircleDestination(params);
  const openCircleTab = Boolean(circleDestination || params.section === "circles");
  const circleInvitationId = typeof params.circleInvite === "string"
    && /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i.test(params.circleInvite)
    ? params.circleInvite.toLowerCase() : null;
  const initialFriendBucket = (params.friendBucket === "incoming"
      || params.friendBucket === "friends")
    && typeof params.connection === "string"
    && /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i.test(params.connection)
    && typeof params.event === "string"
    && /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i.test(params.event)
    ? params.friendBucket : null;
  const initialFriendConnectionId = initialFriendBucket
    ? (params.connection as string).toLowerCase() : null;
  const initialFriendEventId = initialFriendBucket ? (params.event as string).toLowerCase() : null;
  const communityReady = creatorCommunityPreviewReady();
  const circlesReady = creatorCirclesPreviewReady();
  const invitationTarget = circleInvitationTargetStatus({
    invitationId: circleInvitationId,
    communityReady,
    circlesReady,
    loadState: "loading",
  });
  if (!communityReady && invitationTarget !== "unavailable") notFound();
  const client = await createServerSupabaseClient();
  const { data, error } = await getRequestAuthResponse(client);
  if (error || !data.user) await redirectToSignIn();
  const appearance = await loadAppearance(client).catch(() => null) ?? "system";
  const resume = await loadCreatorOnboardingResume(client).catch(() => null);
  if (!resume || resume.kind !== "creator_ready") notFound();
  if (!communityReady) return <CircleInvitationUnavailable appearance={appearance}/>;
  return <CreatorCommunity key={initialFriendEventId ?? undefined} circlesReady={circlesReady}
    deskReady={creatorDeskPreviewReady()}
    boardReady={boardPreviewReady()} dealsReady={creatorDealsPreviewReady()}
    identityName={resume.displayName}
    initialCircleInvitationId={circleInvitationId}
    initialCircleDestination={circleDestination}
    openCircleTab={openCircleTab}
    initialFriendBucket={initialFriendBucket}
    initialFriendConnectionId={initialFriendConnectionId}
    initialFriendEventId={initialFriendEventId}
    appearance={appearance}/>;
}
