import type { Metadata } from "next";
import { notFound, redirect } from "next/navigation";
import { CreatorDealWorkspaceView } from "@/components/deals/creator-deal-workspace";
import { dealChatPreviewReady, creatorDealWorkspacePreviewReady,
  creatorRoomPreviewReady } from "@/lib/onboarding-preview-gate";
import { createServerSupabaseClient } from "@/lib/supabase/server";
import { loadCreatorOnboardingResume } from "@/lib/supabase/onboarding-resume";
import { loadAppearance } from "@/lib/supabase/appearance";
import { validDealId } from "@/lib/supabase/deal-messages";

export const dynamic = "force-dynamic";
export const metadata: Metadata = { robots: { index: false, follow: false } };

export default async function CreatorDealWorkspacePage({
  params,
}: { params: Promise<{ id: string }> }) {
  if (!creatorDealWorkspacePreviewReady()) notFound();
  const { id } = await params;
  if (!validDealId(id)) notFound();
  const client = await createServerSupabaseClient();
  const { data, error } = await client.auth.getUser();
  if (error || !data.user) redirect("/");
  const appearance = await loadAppearance(client).catch(() => null) ?? "system";
  const resume = await loadCreatorOnboardingResume(client);
  if (resume.kind !== "creator_ready") notFound();
  return <CreatorDealWorkspaceView dealId={id.toLowerCase()} userId={data.user.id}
    chatReady={dealChatPreviewReady()} roomReady={creatorRoomPreviewReady()} appearance={appearance} />;
}
