import type { Metadata } from "next";
import { notFound, redirect } from "next/navigation";
import { CampaignRoomView } from "@/components/campaign-room";
import { campaignRoomPreviewReady } from "@/lib/onboarding-preview-gate";
import { listActiveBrandInboxWorkspaces } from "@/lib/supabase/brand-private-inbox";
import { loadBrandCampaignRoomContext } from "@/lib/supabase/campaign-room";
import { validDealId } from "@/lib/supabase/deal-messages";
import { createServerSupabaseClient } from "@/lib/supabase/server";
import { loadAppearance } from "@/lib/supabase/appearance";

export const dynamic = "force-dynamic";
export const metadata: Metadata = { robots: { index: false, follow: false } };

export default async function BrandCampaignRoomPage({
  params, searchParams,
}: {
  params: Promise<{ id: string }>;
  searchParams: Promise<{ workspace?: string }>;
}) {
  if (!campaignRoomPreviewReady()) notFound();
  const [{ id }, { workspace }] = await Promise.all([params, searchParams]);
  if (!validDealId(id) || !workspace || !validDealId(workspace)) notFound();
  const client = await createServerSupabaseClient();
  const { data, error } = await client.auth.getUser();
  if (error || !data.user) redirect("/");
  const appearance = await loadAppearance(client).catch(() => null) ?? "system";
  const options = await listActiveBrandInboxWorkspaces(client, data.user.id);
  const selected = options.find((option) => option.id === workspace.toLowerCase());
  if (!selected) notFound();
  let context;
  try { context = await loadBrandCampaignRoomContext(client, selected.id, id); }
  catch { notFound(); }
  return <CampaignRoomView context={context} userId={data.user.id}
    appearance={appearance}
    backHref={`/brand/inbox?workspace=${encodeURIComponent(selected.id)}`} />;
}
