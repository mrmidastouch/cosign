import type { Metadata } from "next";
import Link from "next/link";
import { notFound } from "next/navigation";
import { CreatorCampaignCalendar } from "@/components/desks/creator-campaign-calendar";
import { loadMyCreatorCampaignDeadlinePage } from "@/lib/creator-campaign-calendar";
import { creatorDeskPreviewReady } from "@/lib/onboarding-preview-gate";
import { loadAppearance } from "@/lib/supabase/appearance";
import { loadCreatorOnboardingResume } from "@/lib/supabase/onboarding-resume";
import { createServerSupabaseClient } from "@/lib/supabase/server";
import { redirectToSignIn } from "@/lib/supabase/redirect-to-sign-in";
import { getPublicAuthState } from "@/lib/supabase/request-scope";
import { withBoardReadTimeout } from "@/lib/creator-board-read-timeout";
import styles from "@/components/desks/creator-campaign-calendar.module.css";

export const dynamic = "force-dynamic";
export const metadata: Metadata = {
  title: "Campaign calendar · Creator Office",
  robots: { index: false, follow: false },
};

function CalendarLoadFailure() {
  return <div className={`${styles.shell} ${styles.system} role-desk role-desk--creator role-desk--system`}>
    <main className={styles.main} aria-labelledby="calendar-error-title">
      <section className={styles.state} role="alert">
        <h1 id="calendar-error-title">Campaign calendar couldn’t load</h1>
        <p>Check your connection and try again.</p>
        <div className={styles.recoveryActions}>
          <a href="">Try again</a><Link href="/app/creator/office">Back to Office</Link>
        </div>
      </section>
    </main>
  </div>;
}

export default async function CreatorCampaignCalendarPage() {
  if (!creatorDeskPreviewReady()) notFound();
  const client = await createServerSupabaseClient();
  const [auth, resume, appearance] = await Promise.all([
    getPublicAuthState(client),
    withBoardReadTimeout(loadCreatorOnboardingResume(client)).catch(() => null),
    withBoardReadTimeout(loadAppearance(client)).catch(() => null),
  ]);
  if (auth.status === "anonymous") return redirectToSignIn();
  if (auth.status !== "authenticated" || !resume) return <CalendarLoadFailure />;
  if (resume.kind !== "creator_ready") notFound();
  const initialPage = await withBoardReadTimeout(loadMyCreatorCampaignDeadlinePage(client))
    .then((page) => ({ page, failed: false as const }))
    .catch(() => ({ page: { deadlines: [], nextCursor: null }, failed: true as const }));
  return <CreatorCampaignCalendar userId={auth.user.id} identityName={resume.displayName}
    appearance={appearance ?? "system"} initialPage={initialPage.page}
    initialLoadFailed={initialPage.failed}/>;
}
