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

export const dynamic = "force-dynamic";
export const metadata: Metadata = { robots: { index: false, follow: false } };

export default async function NotificationPreferencesPage({
  searchParams,
}: { searchParams: Promise<{ role?: string }> }) {
  const { role } = await searchParams;
  if (role !== "creator" && role !== "brand") notFound();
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
  } else if ((await listActiveBrandInboxWorkspaces(client, data.user.id)).length === 0) {
    notFound();
  }

  const appearance: Appearance = await loadAppearance(client).catch(() => null) ?? "system";
  const backHref = role === "creator" ? "/notifications" : "/brand/notifications";
  return <main className={`notification-preferences-page notification-preferences-page--${appearance}`}>
    <div className="notification-preferences-page__inner">
      <Link className="notification-preferences-page__back" href={backHref}>
        ‹&nbsp; Back to notifications
      </Link>
      <NotificationPreferencesSettings role={role}/>
    </div>
  </main>;
}
