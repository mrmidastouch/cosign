import type { Metadata } from "next";
import { notFound, redirect } from "next/navigation";
import { NotificationFeed } from "@/components/notification-feed";
import {
  brandNotificationPreferencesPreviewReady,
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
  if (error || !data.user) redirect("/");
  const appearance = await loadAppearance(client).catch(() => null) ?? "system";
  const options = await listActiveBrandInboxWorkspaces(client, data.user.id);
  if (options.length === 0) notFound();
  if (workspace && !options.some((option) =>
    option.id === workspace.toLowerCase())) notFound();
  const backHref = workspace
    ? `/brand/inbox?workspace=${encodeURIComponent(workspace.toLowerCase())}`
    : "/brand/inbox";
  return <NotificationFeed role="brand" backHref={backHref} appearance={appearance}
    preferencesHref={brandNotificationPreferencesPreviewReady()
      ? notificationPreferencesHref("brand", workspace) : undefined} />;
}
