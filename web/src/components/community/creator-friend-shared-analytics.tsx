import Link from "next/link";
import { DeskNavigation } from "@/components/desks/desk-navigation";
import { WorkspacePageHeading } from "@/components/desks/workspace-page-heading";
import styles from "./community.module.css";

export type FriendSharedAnalyticsState =
  | "not_friends"
  | "not_shared"
  | "consented_unavailable"
  | "sharing_error";

const stateCopy: Record<FriendSharedAnalyticsState, { title: string; detail: string }> = {
  not_friends: {
    title: "Analytics unavailable",
    detail: "Only accepted friends can view this page. No metrics are shown.",
  },
  not_shared: {
    title: "Sharing is off",
    detail: "This Creator hasn’t shared analytics with you.",
  },
  consented_unavailable: {
    title: "No verified metrics yet",
    detail: "Sharing is on, but no verified provider data is connected.",
  },
  sharing_error: {
    title: "Sharing status unavailable",
    detail: "No metrics are shown until sharing permission is confirmed.",
  },
};

export function CreatorFriendSharedAnalytics({
  profileId,
  creatorName,
  state,
  appearance,
  ready,
}: {
  profileId: string;
  creatorName: string | null;
  state: FriendSharedAnalyticsState;
  appearance: "light" | "dark" | "system";
  ready: { desk: boolean; board: boolean; deals: boolean };
}) {
  const copy = stateCopy[state];
  const profileHref = `/app/creator/community/friends/${encodeURIComponent(profileId)}`;
  const analyticsHref = `${profileHref}/analytics`;

  return <div className={`role-desk role-desk--creator role-desk--${appearance} community-page ${styles.theme}`}>
    <header className={`role-desk__header ${styles.header}`}>
      <Link href="/" aria-label="Cosign home"><img src="/cosign-wordmark-aligned.png" alt="Cosign"/></Link>
      <span className="role-desk__role">Creator Community</span>
    </header>
    <main className={`role-desk__main community-main ${styles.main} ${styles.sharedAnalyticsMain}`} aria-labelledby="friend-shared-analytics-title">
      <Link className="community-profile-back" href={profileHref}>
        ‹&nbsp; Back to {creatorName ? `${creatorName}’s profile` : "Creator profile"}
      </Link>
      <article className="community-profile-card community-shared-analytics">
        <WorkspacePageHeading id="friend-shared-analytics-title" eyebrow="Creator to creator"
          title="Shared analytics"
          description={<>{creatorName && <span>For {creatorName}. </span>}Only metrics this Creator shares can appear here.</>}/>
        <section className="community-shared-analytics__state" role="status" aria-live="polite">
          <h2>{copy.title}</h2>
          <p>{copy.detail}</p>
          {state === "sharing_error" && <Link className="community-secondary community-message-link"
            href={analyticsHref}>Reload sharing permission</Link>}
        </section>
        <p className="community-shared-analytics__privacy">
          Campaigns, deals, payments, and connected accounts stay private.
        </p>
      </article>
    </main>
    <DeskNavigation role="creator" current="Community" ready={{
      Desk: ready.desk, Board: ready.board, Deals: ready.deals, Community: true,
    }}/>
  </div>;
}
