import type { Metadata } from "next";
import { notFound, redirect } from "next/navigation";
import { CreatorCommunity } from "@/components/community/creator-community";
import {
  boardPreviewReady, creatorCirclesPreviewReady, creatorCommunityPreviewReady, creatorDealsPreviewReady,
  creatorDeskPreviewReady,
} from "@/lib/onboarding-preview-gate";
import { loadCreatorOnboardingResume } from "@/lib/supabase/onboarding-resume";
import { createServerSupabaseClient } from "@/lib/supabase/server";

export const dynamic = "force-dynamic";
export const metadata: Metadata = { robots: { index: false, follow: false } };

export default async function CreatorCommunityPage({
  searchParams,
}: {
  searchParams: Promise<{ circleInvite?: string | string[] }>;
}) {
  if (!creatorCommunityPreviewReady()) notFound();
  const client = await createServerSupabaseClient();
  const { data, error } = await client.auth.getUser();
  if (error || !data.user) redirect("/auth");
  const resume = await loadCreatorOnboardingResume(client).catch(() => null);
  if (!resume || resume.kind !== "creator_ready") notFound();
  const params = await searchParams;
  const circleInvitationId = typeof params.circleInvite === "string"
    && /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i.test(params.circleInvite)
    ? params.circleInvite.toLowerCase() : null;
  return <CreatorCommunity circlesReady={creatorCirclesPreviewReady()}
    deskReady={creatorDeskPreviewReady()}
    boardReady={boardPreviewReady()} dealsReady={creatorDealsPreviewReady()}
    initialCircleInvitationId={circleInvitationId}/>;
}
