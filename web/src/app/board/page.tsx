import type { Metadata } from "next";
import { notFound, redirect } from "next/navigation";
import { ConnectedCreatorBoard } from "@/components/board/creator-board";
import {
  boardPreviewReady, creatorCommunityPreviewReady, creatorDealsPreviewReady,
  creatorDeskPreviewReady,
} from "@/lib/onboarding-preview-gate";
import { createServerSupabaseClient } from "@/lib/supabase/server";
import { loadCreatorOnboardingResume } from "@/lib/supabase/onboarding-resume";

export const dynamic = "force-dynamic";
export const metadata: Metadata = { robots: { index: false, follow: false } };

export default async function BoardPage() {
  if (!boardPreviewReady()) notFound();
  const client = await createServerSupabaseClient();
  const { data, error } = await client.auth.getUser();
  if (error || !data.user) redirect("/");
  const resume = await loadCreatorOnboardingResume(client);
  if (resume.kind !== "creator_ready") notFound();
  return <ConnectedCreatorBoard deskReady={creatorDeskPreviewReady()}
    dealsReady={creatorDealsPreviewReady()}
    communityReady={creatorCommunityPreviewReady()}/>;
}
