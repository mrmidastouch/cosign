import type { Metadata } from "next";
import { notFound, redirect } from "next/navigation";
import { NotificationFeed } from "@/components/notification-feed";
import {
  creatorNotificationPreferencesPreviewReady,
  creatorNotificationsPreviewReady,
} from "@/lib/onboarding-preview-gate";
import { loadCreatorOnboardingResume } from "@/lib/supabase/onboarding-resume";
import { createServerSupabaseClient } from "@/lib/supabase/server";
import { loadAppearance } from "@/lib/supabase/appearance";

export const dynamic = "force-dynamic";
export const metadata: Metadata = { robots: { index: false, follow: false } };

export default async function CreatorNotificationsPage() {
  if (!creatorNotificationsPreviewReady()) notFound();
  const client = await createServerSupabaseClient();
  const { data, error } = await client.auth.getUser();
  if (error || !data.user) redirect("/");
  const appearance = await loadAppearance(client).catch(() => null) ?? "system";
  const resume = await loadCreatorOnboardingResume(client);
  if (resume.kind !== "creator_ready") notFound();
  return <NotificationFeed role="creator" backHref="/deals" appearance={appearance}
    preferencesHref={creatorNotificationPreferencesPreviewReady()
      ? "/settings/notifications?role=creator" : undefined} />;
}
