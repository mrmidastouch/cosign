import type { Metadata } from "next";
import { notFound, redirect } from "next/navigation";
import { CampaignRoomView } from "@/components/campaign-room";
import { creatorRoomPreviewReady } from "@/lib/onboarding-preview-gate";
import {
  loadCampaignRoomContext, loadCreatorRoomDeal,
} from "@/lib/supabase/campaign-room";
import { validDealId } from "@/lib/supabase/deal-messages";
import { createServerSupabaseClient } from "@/lib/supabase/server";
import { loadAppearance } from "@/lib/supabase/appearance";

export const dynamic = "force-dynamic";
export const metadata: Metadata = { robots: { index: false, follow: false } };

export default async function CreatorCampaignRoomPage({
  params,
}: { params: Promise<{ id: string }> }) {
  if (!creatorRoomPreviewReady()) notFound();
  const { id } = await params;
  if (!validDealId(id)) notFound();
  const client = await createServerSupabaseClient();
  const { data, error } = await client.auth.getUser();
  if (error || !data.user) redirect("/");
  const appearance = await loadAppearance(client).catch(() => null) ?? "system";
  let context, deal;
  try {
    deal = await loadCreatorRoomDeal(client, id, data.user.id);
    context = await loadCampaignRoomContext(client, deal.campaignId);
  }
  catch { notFound(); }
  return <CampaignRoomView context={context} userId={data.user.id}
    appearance={appearance}
    backHref="/deals" canAnnounce={false}
    readOnlyOverride={deal.stage === "completed" || deal.stage === "read_only_archive"} />;
}
