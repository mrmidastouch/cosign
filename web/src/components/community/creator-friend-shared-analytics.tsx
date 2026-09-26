import Link from "next/link";
import { DeskNavigation } from "@/components/desks/desk-navigation";

export type FriendSharedAnalyticsState =
  | "not_friends"
  | "not_shared"
  | "consented_unavailable"
  | "sharing_error";

const stateCopy: Record<FriendSharedAnalyticsState, { title: string; detail: string }> = {
  not_friends: {
    title: "Shared analytics aren’t available.",
    detail: "This view is available only while you and the Creator are accepted friends. No analytics are shown.",
  },
  not_shared: {
    title: "Analytics haven’t been shared with you.",
    detail: "This Creator’s sharing permission is off. No analytics are shown.",
  },
  consented_unavailable: {
    title: "Verified metrics aren’t connected yet.",
    detail: "This Creator chose to share analytics with you, but Cosign doesn’t have a verified provider source to display metrics yet.",
  },
  sharing_error: {
    title: "Sharing permission couldn’t be confirmed.",
    detail: "No analytics are shown. Reload this page to check the current permission.",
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

  return <div className={`role-desk role-desk--creator role-desk--${appearance} community-page`}>
    <header className="role-desk__header">
      <Link href="/" aria-label="Cosign home"><img src="/cosign-wordmark.png" alt="Cosign"/></Link>
      <span className="role-desk__role">Creator Community</span>
    </header>
    <main className="role-desk__main community-main" aria-labelledby="friend-shared-analytics-title">
      <Link className="community-profile-back" href={profileHref}>
        ‹&nbsp; Back to {creatorName ? `${creatorName}’s profile` : "Creator profile"}
      </Link>
      <article className="community-profile-card community-shared-analytics">
        <p className="role-desk__eyebrow">Creator to creator</p>
        <h1 id="friend-shared-analytics-title">Shared analytics</h1>
        {creatorName && <p className="community-shared-analytics__creator">For {creatorName}</p>}
        <p className="community-shared-analytics__intro">
          Only analytics this Creator explicitly shares with you can appear here.
        </p>
        <section className="community-shared-analytics__state" role="status" aria-live="polite">
          <h2>{copy.title}</h2>
          <p>{copy.detail}</p>
          {state === "sharing_error" && <a className="community-secondary community-message-link"
            href={analyticsHref}>Reload sharing permission</a>}
        </section>
        <p className="community-shared-analytics__privacy">
          Campaign, deal, payment, and connected-account details stay private.
        </p>
      </article>
    </main>
    <DeskNavigation role="creator" current="Community" ready={{
      Desk: ready.desk, Board: ready.board, Deals: ready.deals, Community: true,
    }}/>
  </div>;
}
