import type { Metadata } from "next";
import { notFound, redirect } from "next/navigation";
import { DealConversation } from "@/components/deals/deal-conversation";
import { DealDeliverablesPanel } from "@/components/deals/deal-deliverables-panel";
import { brandInboxPreviewReady } from "@/lib/onboarding-preview-gate";
import {
  listActiveBrandInboxWorkspaces, loadBrandDealConversationContext,
} from "@/lib/supabase/brand-private-inbox";
import { validDealId } from "@/lib/supabase/deal-messages";
import { createServerSupabaseClient } from "@/lib/supabase/server";
import { loadAppearance } from "@/lib/supabase/appearance";

export const dynamic = "force-dynamic";
export const metadata: Metadata = { robots: { index: false, follow: false } };

export default async function BrandConversationPage({
  params, searchParams,
}: {
  params: Promise<{ id: string }>;
  searchParams: Promise<{ workspace?: string }>;
}) {
  if (!brandInboxPreviewReady()) notFound();
  const [{ id }, { workspace }] = await Promise.all([params, searchParams]);
  if (!validDealId(id) || !workspace || !validDealId(workspace)) notFound();
  const client = await createServerSupabaseClient();
  const { data, error } = await client.auth.getUser();
  if (error || !data.user) redirect("/");
  const appearance = await loadAppearance(client).catch(() => null) ?? "system";
  const options = await listActiveBrandInboxWorkspaces(client, data.user.id);
  const selected = options.find((option) => option.id === workspace.toLowerCase());
  if (!selected) notFound();
  let context: { creatorName: string; campaignTitle: string };
  try { context = await loadBrandDealConversationContext(client, selected.id, id); }
  catch { notFound(); }
  return <>
    <DealDeliverablesPanel dealId={id.toLowerCase()} userId={data.user.id} role="brand"
      appearance={appearance} />
    <DealConversation dealId={id.toLowerCase()} userId={data.user.id}
      appearance={appearance}
      expectedWorkspaceId={selected.id}
      heading={context.creatorName} subheading={context.campaignTitle}
      backHref={`/brand/inbox?workspace=${encodeURIComponent(selected.id)}`} />
  </>;
}
