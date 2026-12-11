import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { redirectToSignIn } from "@/lib/supabase/redirect-to-sign-in";
import { NotificationFeed } from "@/components/notification-feed";
import { ProductAnalyticsProvider } from "@/components/analytics/product-analytics-provider";
import { DeskNavigation } from "@/components/desks/desk-navigation";
import { RoleWorkspaceHeader } from "@/components/desks/role-workspace-header";
import {
  boardPreviewReady,
  creatorCommunityPreviewReady,
  creatorDealsPreviewReady,
  creatorDeskPreviewReady,
  creatorNotificationPreferencesPreviewReady,
  creatorNotificationsPreviewReady,
} from "@/lib/onboarding-preview-gate";
import { loadCreatorOnboardingResume } from "@/lib/supabase/onboarding-resume";
import { getRequestAuthResponse } from "@/lib/supabase/request-scope";
import { createServerSupabaseClient } from "@/lib/supabase/server";
import { loadAppearance } from "@/lib/supabase/appearance";

export const dynamic = "force-dynamic";
export const metadata: Metadata = { robots: { index: false, follow: false } };

export default async function CreatorNotificationsPage() {
  if (!creatorNotificationsPreviewReady()) notFound();
  const client = await createServerSupabaseClient();
  const { data, error } = await getRequestAuthResponse(client);
  if (error || !data.user) return redirectToSignIn();
  const [resume, savedAppearance] = await Promise.all([
    loadCreatorOnboardingResume(client),
    loadAppearance(client).catch(() => null),
  ]);
  if (resume.kind !== "creator_ready") notFound();
  const appearance = savedAppearance ?? "system";
  return <ProductAnalyticsProvider userId={data.user.id} role="creator">
    <NotificationFeed role="creator" userId={data.user.id} backHref="/deals" appearance={appearance}
      workspaceHeader={<RoleWorkspaceHeader role="creator" name={resume.displayName}
        profileHref="/app/creator/profile/edit" avatarUrl={null} notifications={null}/>}
      navigation={<DeskNavigation role="creator" current="" identityName={resume.displayName}
        ready={{ Desk: creatorDeskPreviewReady(), Board: boardPreviewReady(),
          Community: creatorCommunityPreviewReady(), Deals: creatorDealsPreviewReady() }}/>}
      preferencesHref={creatorNotificationPreferencesPreviewReady()
        ? "/settings/notifications?role=creator" : undefined} />
  </ProductAnalyticsProvider>;
}
