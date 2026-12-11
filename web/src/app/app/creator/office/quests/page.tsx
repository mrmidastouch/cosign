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
import { getPublicAuthState } from "@/lib/supabase/request-scope";
import { withBoardReadTimeout } from "@/lib/creator-board-read-timeout";
import styles from "@/components/desks/creator-quest-list.module.css";

export const dynamic = "force-dynamic";
export const metadata: Metadata = {
  title: "Quests · Creator Office",
  robots: { index: false, follow: false },
};

function QuestsLoadFailure() {
  return <div className={`${styles.shell} ${styles.system} role-desk role-desk--creator role-desk--system`}>
    <main className={styles.main}><section className={styles.state} role="alert">
      <div className={styles.stateCopy}>
        <h1>Quests couldn’t load</h1><p>Check your connection and try again.</p>
        <form action="" method="get"><button className={styles.retry} type="submit">Try again</button></form>
      </div>
    </section></main>
  </div>;
}

export default async function CreatorQuestListPage() {
  if (!creatorDeskPreviewReady()) notFound();
  const client = await createServerSupabaseClient();
  const auth = await getPublicAuthState(client);
  if (auth.status === "anonymous") return redirectToSignIn();
  if (auth.status !== "authenticated") return <QuestsLoadFailure />;

  const resume = await withBoardReadTimeout(loadCreatorOnboardingResume(client)).catch(() => null);
  if (!resume) return <QuestsLoadFailure />;
  if (resume.kind !== "creator_ready") notFound();
  const [appearance, quests, dailyResult] = await Promise.all([
    withBoardReadTimeout(loadAppearance(client)).catch(() => null),
    loadMyCreatorQuests(client),
    process.env.COSIGN_DAILY_QUESTS_ENABLED === "true" ? refreshMyDailyCreatorQuests(client) : Promise.resolve(null),
  ]);
  const performance = creatorPerformanceAvailability();
  return <CreatorQuestList userId={auth.user.id} quests={quests}
    dailyQuests={dailyResult?.kind === "ready" ? dailyResult.quests : null}
    dailySnapshotFailed={dailyResult?.kind === "failed"}
    dailyFeatureEnabled={process.env.COSIGN_DAILY_QUESTS_ENABLED === "true"}
    appearance={appearance ?? "system"} identityName={resume.displayName} actionsReady={{
    board: boardPreviewReady(),
    community: creatorCommunityPreviewReady(),
    deals: creatorDealsPreviewReady(),
    tiktokPerformance: performance.tiktok,
    youtubeDailyPosts: performance.youtube
      && process.env.COSIGN_DAILY_QUESTS_ENABLED === "true"
      && process.env.COSIGN_DAILY_QUEST_YOUTUBE_SYNC_ENABLED === "true",
    youtubePerformance: performance.youtube,
    instagramPerformance: performance.instagram,
  }}/>;
}
