import type { Metadata } from "next";
import Link from "next/link";
import { notFound } from "next/navigation";
import { CreatorPerformance } from "@/components/desks/creator-performance";
import { CreatorYouTubePerformanceSection } from "@/components/desks/creator-platform-performance";
import { creatorDeskPreviewReady, creatorPerformanceAvailability, onboardingPreviewReady } from "@/lib/onboarding-preview-gate";
import {
  loadMyCreatorInstagramPerformance,
  loadMyCreatorPerformance,
  loadMyCreatorYouTubePerformance,
} from "@/lib/supabase/creator-performance";
import { loadAppearance } from "@/lib/supabase/appearance";
import { loadCreatorOnboardingResume } from "@/lib/supabase/onboarding-resume";
import { createServerSupabaseClient } from "@/lib/supabase/server";
import { redirectToSignIn } from "@/lib/supabase/redirect-to-sign-in";
import { getPublicAuthState } from "@/lib/supabase/request-scope";
import { withBoardReadTimeout } from "@/lib/creator-board-read-timeout";
import styles from "./draft-connection.module.css";

export const dynamic = "force-dynamic";
export const metadata: Metadata = {
  title: "Creator performance · Cosign",
  robots: { index: false, follow: false },
};

type CreatorPerformancePageProps = {
  searchParams: Promise<Record<string, string | string[] | undefined>>;
};

function PerformanceLoadFailure() {
  return <main className={styles.page} aria-labelledby="performance-error-title">
    <h1 id="performance-error-title">Performance is temporarily unavailable</h1>
    <p>We couldn’t load your account right now. Please try again.</p>
    <a href="">Try again</a>
  </main>;
}

export default async function CreatorPerformancePage({ searchParams }: CreatorPerformancePageProps) {
  if (!creatorDeskPreviewReady()) notFound();
  const client = await createServerSupabaseClient();
  const auth = await getPublicAuthState(client);
  if (auth.status === "anonymous") return redirectToSignIn();
  if (auth.status !== "authenticated") return <PerformanceLoadFailure />;

  const resume = await withBoardReadTimeout(loadCreatorOnboardingResume(client)).catch(() => null);
  if (!resume) return <PerformanceLoadFailure />;
  if (resume.kind !== "creator_ready" && resume.kind !== "creator_draft") notFound();
  if (resume.kind === "creator_draft" && !onboardingPreviewReady()) notFound();
  const query = await searchParams;
  const result = typeof query.performance_result === "string" ? query.performance_result : null;
  const completion = result === "connected" || result === "cancelled" || result === "failed"
    ? result : null;
  const youtubeResult = typeof query.youtube_result === "string" ? query.youtube_result : null;
  const youtubeState = typeof query.youtube_state === "string" ? query.youtube_state : null;
  const youtubeCompletion = youtubeState && /^[A-Za-z0-9_-]{43}$/.test(youtubeState)
    ? youtubeResult === "connected" ? { state: youtubeState, result: "connected" as const }
      : youtubeResult === "multiple_channels" ? { state: youtubeState, result: "multiple_channels" as const }
      : youtubeResult === "cancelled" ? { state: youtubeState, result: "cancelled" as const }
        : youtubeResult === "failed" ? { state: youtubeState, result: "failed" as const } : null
    : null;
  const available = creatorPerformanceAvailability();
  if (resume.kind === "creator_draft") {
    const youtube = await withBoardReadTimeout(loadMyCreatorYouTubePerformance(client))
      .then((accounts) => ({ accounts, failed: false }))
      .catch(() => ({ accounts: [], failed: true }));
    return <main className={styles.page} aria-labelledby="draft-connection-title">
      <Link href="/onboarding?role=creator">← Return to Creator setup</Link>
      <h1 id="draft-connection-title">Connect your YouTube channel</h1>
      <p>Google will ask you to choose an account and approve read-only access. Return to setup after the channel is connected.</p>
      <CreatorYouTubePerformanceSection userId={auth.user.id} available={available.youtube}
        initialAccounts={youtube.accounts} initialLoadFailed={youtube.failed} completion={youtubeCompletion} />
      <Link href="/onboarding?role=creator">Continue Creator setup</Link>
    </main>;
  }
  const [appearanceValue, performance, youtubePerformance, instagramPerformance] = await Promise.all([
    withBoardReadTimeout(loadAppearance(client)).catch(() => null),
    withBoardReadTimeout(loadMyCreatorPerformance(client)).then((accounts) => ({ accounts, failed: false }))
      .catch(() => ({ accounts: [], failed: true })),
    withBoardReadTimeout(loadMyCreatorYouTubePerformance(client)).then((accounts) => ({ accounts, failed: false }))
      .catch(() => ({ accounts: [], failed: true })),
    withBoardReadTimeout(loadMyCreatorInstagramPerformance(client)).then((accounts) => ({ accounts, failed: false }))
      .catch(() => ({ accounts: [], failed: true })),
  ]);
  return <CreatorPerformance userId={auth.user.id} identityName={resume.displayName} initialAccounts={performance.accounts}
    initialLoadFailed={performance.failed} completion={completion}
    initialYouTubeAccounts={youtubePerformance.accounts}
    initialYouTubeLoadFailed={youtubePerformance.failed}
    initialInstagramAccounts={instagramPerformance.accounts}
    initialInstagramLoadFailed={instagramPerformance.failed}
    youtubeCompletion={youtubeCompletion} available={available}
    youtubeDailyPostsAvailable={process.env.COSIGN_DAILY_QUESTS_ENABLED === "true"
      && process.env.COSIGN_DAILY_QUEST_YOUTUBE_SYNC_ENABLED === "true"}
    appearance={appearanceValue ?? "system"}/>;
}
