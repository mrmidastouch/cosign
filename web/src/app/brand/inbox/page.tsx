import type { Metadata } from "next";
import { notFound, redirect } from "next/navigation";
import { BrandPrivateInbox } from "@/components/brand/brand-private-inbox";
import {
  brandCampaignPreviewReady, brandContractsPreviewReady, brandCreatorDiscoveryPreviewReady, brandDeskPreviewReady,
  brandInboxPreviewReady, campaignRoomPreviewReady,
  brandNotificationsPreviewReady,
} from "@/lib/onboarding-preview-gate";
import { listActiveBrandInboxWorkspaces } from "@/lib/supabase/brand-private-inbox";
import { createServerSupabaseClient } from "@/lib/supabase/server";
import { loadAppearance } from "@/lib/supabase/appearance";

export const dynamic = "force-dynamic";
export const metadata: Metadata = { robots: { index: false, follow: false } };
const uuid = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;

export default async function BrandInboxPage({
  searchParams,
}: { searchParams: Promise<{ workspace?: string }> }) {
  if (!brandInboxPreviewReady()) notFound();
  const { workspace } = await searchParams;
  if (workspace && !uuid.test(workspace)) notFound();
  const client = await createServerSupabaseClient();
  const { data, error } = await client.auth.getUser();
  if (error || !data.user) redirect("/");
  const appearance = await loadAppearance(client).catch(() => null) ?? "system";
  const options = await listActiveBrandInboxWorkspaces(client, data.user.id);
  if (options.length === 0) notFound();
  if (!workspace && options.length > 1) {
    return <main className={`role-desk role-desk--brand role-desk--${appearance} brand-campaigns__chooser`}>
      <h1>Choose a Brand workspace</h1>
      <p>Select the workspace whose conversations you want to see.</p>
      <ul>{options.map((option) => <li key={option.id}>
        <a href={`/brand/inbox?workspace=${encodeURIComponent(option.id)}`}>
          {option.name}
        </a>
      </li>)}</ul>
    </main>;
  }
  const selected = workspace
    ? options.find((option) => option.id === workspace.toLowerCase())
    : options[0];
  if (!selected) notFound();
  return <BrandPrivateInbox appearance={appearance} workspaceId={selected.id} brandName={selected.name}
    campaignReady={brandCampaignPreviewReady()}
    creatorsReady={brandCreatorDiscoveryPreviewReady()}
    contractsReady={brandContractsPreviewReady()}
    deskReady={brandDeskPreviewReady()}
    roomReady={campaignRoomPreviewReady()}
    notificationsReady={brandNotificationsPreviewReady()} />;
}
