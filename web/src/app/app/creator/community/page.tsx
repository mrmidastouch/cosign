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

export default async function CreatorCommunityPage() {
  if (!creatorCommunityPreviewReady()) notFound();
  const client = await createServerSupabaseClient();
  const { data, error } = await client.auth.getUser();
  if (error || !data.user) redirect("/auth");
  const resume = await loadCreatorOnboardingResume(client).catch(() => null);
  if (!resume || resume.kind !== "creator_ready") notFound();
  return <CreatorCommunity circlesReady={creatorCirclesPreviewReady()}
    deskReady={creatorDeskPreviewReady()}
    boardReady={boardPreviewReady()} dealsReady={creatorDealsPreviewReady()}/>;
}
