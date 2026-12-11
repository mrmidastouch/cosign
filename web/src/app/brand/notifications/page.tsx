import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { redirectToSignIn } from "@/lib/supabase/redirect-to-sign-in";
import { NotificationFeed } from "@/components/notification-feed";
import { DeskNavigation } from "@/components/desks/desk-navigation";
import { RoleWorkspaceHeader } from "@/components/desks/role-workspace-header";
import {
  brandNotificationPreferencesPreviewReady,
  brandCampaignPreviewReady,
  brandContractsPreviewReady,
  brandCreatorDiscoveryPreviewReady,
  brandDeskPreviewReady,
  brandNotificationsPreviewReady,
} from "@/lib/onboarding-preview-gate";
import { listActiveBrandInboxWorkspaces } from "@/lib/supabase/brand-private-inbox";
import { notificationPreferencesHref } from "@/lib/notification-preferences-route";
import { createServerSupabaseClient } from "@/lib/supabase/server";
import { loadAppearance } from "@/lib/supabase/appearance";

export const dynamic = "force-dynamic";
export const metadata: Metadata = { robots: { index: false, follow: false } };
const uuid = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;

export default async function BrandNotificationsPage({
  searchParams,
}: { searchParams: Promise<{ workspace?: string }> }) {
  if (!brandNotificationsPreviewReady()) notFound();
  const { workspace } = await searchParams;
  if (workspace && !uuid.test(workspace)) notFound();
  const client = await createServerSupabaseClient();
  const { data, error } = await client.auth.getUser();
  if (error || !data.user) return redirectToSignIn();
  const appearance = await loadAppearance(client).catch(() => null) ?? "system";
  const options = await listActiveBrandInboxWorkspaces(client, data.user.id);
  if (options.length === 0) notFound();
  const selected = workspace
    ? options.find((option) => option.id === workspace.toLowerCase())
    : options[0];
  if (!selected) notFound();
  const workspaceQuery = `workspace=${encodeURIComponent(selected.id)}`;
  return <NotificationFeed role="brand" userId={data.user.id}
    backHref={`/brand/inbox?${workspaceQuery}`} appearance={appearance}
    preferencesHref={brandNotificationPreferencesPreviewReady()
      ? notificationPreferencesHref("brand", selected.id) : undefined}
    workspaceHeader={<RoleWorkspaceHeader role="brand" name={selected.name}
      profileHref={`/app/brand/profile/edit?${workspaceQuery}`}
      avatarUrl={null} notifications={null}/>}
    navigation={<DeskNavigation role="brand" current="Inbox" workspaceId={selected.id} identityName={selected.name}
      ready={{ Desk: brandDeskPreviewReady(), Campaigns: brandCampaignPreviewReady(),
        Creators: brandCreatorDiscoveryPreviewReady(), Contracts: brandContractsPreviewReady(),
        Inbox: true }}/>} />;
}
