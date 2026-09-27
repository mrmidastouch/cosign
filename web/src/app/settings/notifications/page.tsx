import type { Metadata } from "next";
import Link from "next/link";
import { notFound, redirect } from "next/navigation";
import { NotificationPreferencesSettings } from "@/components/settings/notification-preferences";
import {
  brandNotificationPreferencesPreviewReady,
  creatorNotificationPreferencesPreviewReady,
} from "@/lib/onboarding-preview-gate";
import { loadCreatorOnboardingResume } from "@/lib/supabase/onboarding-resume";
import { listActiveBrandInboxWorkspaces } from "@/lib/supabase/brand-private-inbox";
import { loadAppearance, type Appearance } from "@/lib/supabase/appearance";
import { createServerSupabaseClient } from "@/lib/supabase/server";
import { notificationPreferencesBackHref } from "@/lib/notification-preferences-route";

export const dynamic = "force-dynamic";
export const metadata: Metadata = { robots: { index: false, follow: false } };
const uuid = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;

export default async function NotificationPreferencesPage({
  searchParams,
}: { searchParams: Promise<{ role?: string; workspace?: string | string[] }> }) {
  const { role, workspace } = await searchParams;
  if (role !== "creator" && role !== "brand") notFound();
  if (role === "brand" && workspace !== undefined
      && (typeof workspace !== "string" || !uuid.test(workspace))) notFound();
  const ready = role === "creator"
    ? creatorNotificationPreferencesPreviewReady()
    : brandNotificationPreferencesPreviewReady();
  if (!ready) notFound();

  const client = await createServerSupabaseClient();
  const { data, error } = await client.auth.getUser();
  if (error || !data.user) redirect("/");
  if (role === "creator") {
    const resume = await loadCreatorOnboardingResume(client);
    if (resume.kind !== "creator_ready") notFound();
  } else {
    const workspaces = await listActiveBrandInboxWorkspaces(client, data.user.id);
    if (workspaces.length === 0 || (typeof workspace === "string" && !workspaces.some((option) =>
      option.id === workspace.toLowerCase()))) notFound();
  }

  const appearance: Appearance = await loadAppearance(client).catch(() => null) ?? "system";
  const backHref = notificationPreferencesBackHref(role,
    typeof workspace === "string" ? workspace : undefined);
  return <main className={`notification-preferences-page notification-preferences-page--${appearance}`}>
    <div className="notification-preferences-page__inner">
      <Link className="notification-preferences-page__back" href={backHref}>
        ‹&nbsp; Back to notifications
      </Link>
      <NotificationPreferencesSettings role={role}/>
    </div>
  </main>;
}
