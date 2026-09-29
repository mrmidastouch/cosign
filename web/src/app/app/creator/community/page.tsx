import type { Metadata } from "next";
import Link from "next/link";
import { notFound } from "next/navigation";
import { CreatorCommunity } from "@/components/community/creator-community";
import { circleInvitationTargetStatus } from "@/lib/circle-invitation-target";
import {
  boardPreviewReady, creatorCirclesPreviewReady, creatorCommunityPreviewReady, creatorDealsPreviewReady,
  creatorDeskPreviewReady,
} from "@/lib/onboarding-preview-gate";
import { loadCreatorOnboardingResume } from "@/lib/supabase/onboarding-resume";
import { loadAppearance } from "@/lib/supabase/appearance";
import { createServerSupabaseClient } from "@/lib/supabase/server";
import { redirectToSignIn } from "@/lib/supabase/redirect-to-sign-in";

export const dynamic = "force-dynamic";
export const metadata: Metadata = { robots: { index: false, follow: false } };

function CircleInvitationUnavailable({ appearance }: { appearance: "light" | "dark" | "system" }) {
  return <div className={`role-desk role-desk--creator role-desk--${appearance} community-page`}>
    <header className="role-desk__header">
      <Link href="/" aria-label="Cosign home"><img src="/cosign-wordmark.png" alt="Cosign"/></Link>
      <span className="role-desk__role">Creator Community</span>
    </header>
    <main className="role-desk__main community-main">
      <p className="role-desk__eyebrow">Creator to Creator</p>
      <h1 className="community-title">Circle invitation unavailable</h1>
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
  searchParams: Promise<{ circleInvite?: string | string[] }>;
}) {
  const params = await searchParams;
  const circleInvitationId = typeof params.circleInvite === "string"
    && /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i.test(params.circleInvite)
    ? params.circleInvite.toLowerCase() : null;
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
  const { data, error } = await client.auth.getUser();
  if (error || !data.user) await redirectToSignIn();
  const appearance = await loadAppearance(client).catch(() => null) ?? "system";
  const resume = await loadCreatorOnboardingResume(client).catch(() => null);
  if (!resume || resume.kind !== "creator_ready") notFound();
  if (!communityReady) return <CircleInvitationUnavailable appearance={appearance}/>;
  return <CreatorCommunity circlesReady={circlesReady}
    deskReady={creatorDeskPreviewReady()}
    boardReady={boardPreviewReady()} dealsReady={creatorDealsPreviewReady()}
    initialCircleInvitationId={circleInvitationId} appearance={appearance}/>;
}
