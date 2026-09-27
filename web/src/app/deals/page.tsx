import type { Metadata } from "next";
import { notFound, redirect } from "next/navigation";
import { CreatorDeals } from "@/components/deals/creator-deals";
import {
  creatorDealsPreviewReady, creatorRoomPreviewReady, dealChatPreviewReady,
  creatorNotificationsPreviewReady, creatorDealWorkspacePreviewReady,
  boardPreviewReady, creatorCommunityPreviewReady, creatorDeskPreviewReady,
} from "@/lib/onboarding-preview-gate";
import { createServerSupabaseClient } from "@/lib/supabase/server";
import { loadCreatorOnboardingResume } from "@/lib/supabase/onboarding-resume";
import { loadAppearance } from "@/lib/supabase/appearance";

export const dynamic = "force-dynamic";
export const metadata: Metadata = { robots: { index: false, follow: false } };

export default async function CreatorDealsPage() {
  if (!creatorDealsPreviewReady()) notFound();
  const client = await createServerSupabaseClient();
  const { data, error } = await client.auth.getUser();
  if (error || !data.user) redirect("/");
  const appearance = await loadAppearance(client).catch(() => null) ?? "system";
  const resume = await loadCreatorOnboardingResume(client);
  if (resume.kind !== "creator_ready") notFound();
  return <CreatorDeals appearance={appearance} chatReady={dealChatPreviewReady()}
    roomReady={creatorRoomPreviewReady()}
    notificationsReady={creatorNotificationsPreviewReady()}
    workspaceReady={creatorDealWorkspacePreviewReady()}
    deskReady={creatorDeskPreviewReady()} boardReady={boardPreviewReady()}
    communityReady={creatorCommunityPreviewReady()} />;
}
