import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { CreatorQuestList } from "@/components/desks/creator-quest-list";
import { refreshMyDailyCreatorQuests } from "@/lib/daily-creator-quests";
import { loadMyCreatorQuests } from "@/lib/creator-quests";
import { boardPreviewReady, creatorCommunityPreviewReady, creatorDealsPreviewReady, creatorDeskPreviewReady, creatorPerformanceAvailability } from "@/lib/onboarding-preview-gate";
import { loadAppearance } from "@/lib/supabase/appearance";
import { loadCreatorOnboardingResume } from "@/lib/supabase/onboarding-resume";
import { createServerSupabaseClient } from "@/lib/supabase/server";
import { redirectToSignIn } from "@/lib/supabase/redirect-to-sign-in";
import { getRequestAuthResponse } from "@/lib/supabase/request-scope";

export const dynamic = "force-dynamic";
export const metadata: Metadata = {
  title: "Quests · Creator Office",
  robots: { index: false, follow: false },
};

export default async function CreatorQuestListPage() {
  if (!creatorDeskPreviewReady()) notFound();
  const client = await createServerSupabaseClient();
  const { data: auth, error: authError } = await getRequestAuthResponse(client);
  if (authError || !auth.user) return redirectToSignIn();

  const resume = await loadCreatorOnboardingResume(client).catch(() => null);
  if (!resume || resume.kind !== "creator_ready") notFound();
  const [appearance, quests, dailyResult] = await Promise.all([
    loadAppearance(client).catch(() => null),
    loadMyCreatorQuests(client),
    process.env.COSIGN_DAILY_QUESTS_ENABLED === "true" ? refreshMyDailyCreatorQuests(client) : Promise.resolve(null),
  ]);
  return <CreatorQuestList userId={auth.user.id} quests={quests}
    dailyQuests={dailyResult?.kind === "ready" ? dailyResult.quests : null}
    dailySnapshotFailed={dailyResult?.kind === "failed"}
    dailyFeatureEnabled={process.env.COSIGN_DAILY_QUESTS_ENABLED === "true"}
    appearance={appearance ?? "system"} identityName={resume.displayName} actionsReady={{
    board: boardPreviewReady(),
    community: creatorCommunityPreviewReady(),
    deals: creatorDealsPreviewReady(),
    tiktokPerformance: creatorPerformanceAvailability().tiktok,
    youtubeDailyPosts: creatorPerformanceAvailability().youtube
      && process.env.COSIGN_DAILY_QUESTS_ENABLED === "true"
      && process.env.COSIGN_DAILY_QUEST_YOUTUBE_SYNC_ENABLED === "true",
  }}/>;
}
