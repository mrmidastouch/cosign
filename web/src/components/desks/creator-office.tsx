import Link from "next/link";
import { SignOutControl } from "@/components/auth/sign-out-control";
import { DeskNavigation } from "@/components/desks/desk-navigation";
import type { CreatorProgressionSnapshot } from "@/lib/creator-progression";

type CreatorOfficeProfile = {
  displayName: string;
  handle: string;
  avatarUrl: string | null;
};

export function CreatorOffice({ profile, progression, appearance, ready }: {
  profile: CreatorOfficeProfile;
  progression: CreatorProgressionSnapshot | null;
  appearance: "light" | "dark" | "system";
  ready: { desk: boolean; board: boolean; community: boolean; deals: boolean; support: boolean; appearance: boolean; rankPath: boolean };
}) {
  return <div className={`role-desk role-desk--creator role-desk--${appearance} creator-office creator-office--${appearance}`}>
    <header className="role-desk__header">
      <Link href="/" aria-label="Cosign home"><img src="/cosign-wordmark.png" alt="Cosign"/></Link>
      <span className="role-desk__role">Creator Office</span>
      <Link className="role-desk__profile-action" href="/app/creator/profile/edit">
        <span className="role-desk__profile-avatar" aria-hidden="true">
          {profile.avatarUrl
            ? <img src={profile.avatarUrl} alt=""/>
            : (profile.displayName.trim()[0]?.toUpperCase() || "C")}
        </span>
        <span>Profile</span>
      </Link>
    </header>

    <main className="role-desk__main" aria-labelledby="creator-office-title">
      <p className="role-desk__eyebrow">Your account</p>
      <h1 id="creator-office-title">Your Office</h1>

      <section className="creator-office__identity" aria-label="Creator profile">
        <span className="creator-office__avatar" aria-hidden="true">
          {profile.avatarUrl ? <img src={profile.avatarUrl} alt=""/>
            : (profile.displayName.trim()[0]?.toUpperCase() || "C")}
        </span>
        <div className="creator-office__identity-copy">
          <h2>{profile.displayName || "Creator"}</h2>
          <p>@{profile.handle}</p>
        </div>
        <Link className="creator-office__text-link" href="/app/creator/profile/edit">Edit profile</Link>
      </section>

      <section className="role-desk__section" aria-labelledby="creator-office-progress-title">
        <div className="role-desk__section-title">
          <div><p className="role-desk__eyebrow">Creator progression</p>
            <h2 id="creator-office-progress-title">Rank, credits, and quests</h2></div>
        </div>
        {progression
          ? <>
            <CreatorProgressionCard progression={progression}/>
            {ready.rankPath && <Link className="creator-office__rank-path-link" href="/app/creator/office/rank-path">
              <span><strong>Review progress</strong><small>See every configured Cosign rank and threshold.</small></span>
              <span aria-hidden="true">›</span>
            </Link>}
          </>
          : <div className="desk-unavailable creator-office__notice">
            <strong>Progress tracking is not active yet.</strong>
            <p>Credits and rank progress will appear when the verified server ledger is available. Daily quests are not live yet. No progress or rewards are estimated here.</p>
          </div>}
        <Link className="creator-office__quest-link" href="/app/creator/office/quests">
          <span><strong>Quest status</strong><small>See whether daily quests and awards are available.</small></span>
          <span aria-hidden="true">›</span>
        </Link>
      </section>

      <section className="role-desk__section" aria-labelledby="creator-office-wallet-title">
        <div className="role-desk__section-title">
          <div><p className="role-desk__eyebrow">Payments</p><h2 id="creator-office-wallet-title">Wallet</h2></div>
          <Link href="/app/creator/office/wallet">Open wallet</Link>
        </div>
        <div className="desk-unavailable creator-office__notice">
          <strong>Payment services are not connected.</strong>
          <p>There is no available balance or payout destination to show. Wallet activity will appear after the payment processor and operating model are approved and verified.</p>
        </div>
      </section>

      <section className="role-desk__section" aria-labelledby="creator-office-settings-title">
        <div className="role-desk__section-title">
          <div><p className="role-desk__eyebrow">Your account</p><h2 id="creator-office-settings-title">Profile and settings</h2></div>
        </div>
        <div className="creator-office__links">
          <Link href="/app/creator/profile/edit"><span><strong>Edit profile</strong><small>Update the details and work examples saved to your Creator profile.</small></span><span aria-hidden="true">›</span></Link>
          <Link href="/app/creator/profile/accounts"><span><strong>Featured accounts</strong><small>Choose which provider-verified accounts appear on your public profile.</small></span><span aria-hidden="true">›</span></Link>
          {ready.appearance && <Link href="/settings/appearance?role=creator"><span><strong>Appearance</strong><small>Choose light, dark, or system appearance.</small></span><span aria-hidden="true">›</span></Link>}
          <Link href="/app/creator/training"><span><strong>Training</strong><small>Training stays locked until lessons and curriculum are ready.</small></span><span aria-hidden="true">›</span></Link>
          {ready.deals && <Link href="/deals"><span><strong>Work history</strong><small>Open your server-recorded campaigns, deals, and deliverables.</small></span><span aria-hidden="true">›</span></Link>}
          <Link href="/account-deletion"><span><strong>Account and data</strong><small>Review current account deletion and data export availability.</small></span><span aria-hidden="true">›</span></Link>
          <Link href="/support"><span><strong>Discord support</strong><small>Join Cosign’s public support community.</small></span><span aria-hidden="true">›</span></Link>
          {ready.support && <Link href="/app/support"><span><strong>Contact support</strong><small>Send a private support ticket and check for replies.</small></span><span aria-hidden="true">›</span></Link>}
        </div>
      </section>

      <section className="role-desk__section creator-office__signout" aria-labelledby="creator-office-signout-title">
        <div><p className="role-desk__eyebrow">Session</p><h2 id="creator-office-signout-title">Sign out</h2></div>
        <p>Signing out ends this session; it does not delete your account or data.</p>
        <SignOutControl destination="/" placement="inline"/>
      </section>
    </main>

    <DeskNavigation role="creator" current="Office" ready={{
      Desk: ready.desk, Board: ready.board, Community: ready.community,
      Deals: ready.deals, Office: true,
    }}/>
  </div>;
}

function CreatorProgressionCard({ progression }: { progression: CreatorProgressionSnapshot }) {
  const balance = new Intl.NumberFormat("en-US").format(progression.credits_balance);
  const rankBase = progression.current_rank_credits ?? 0;
  const rankSpan = progression.next_rank_credits === null
    ? 0
    : Math.max(1, progression.next_rank_credits - rankBase);
  const rankProgress = rankSpan === 0 ? 100 : Math.min(100, Math.max(0,
    Math.round((progression.credits_balance - rankBase) / rankSpan * 100)));

  return <div className="creator-office__progression-wrap">
    <section className="creator-office__progression" aria-label="Verified Creator progress">
      <div className="creator-office__progression-heading">
        <span>Cosign Credits</span>
        {progression.rank_configured && progression.current_rank_name
          ? <span className="creator-office__rank-pill">{progression.current_rank_name}</span>
          : null}
      </div>
      <strong className="creator-office__credit-balance">{balance}</strong>
      <span className="creator-office__credit-caption">earned from verified activity</span>
      {progression.rank_configured ? <div className="creator-office__rank-progress">
        <div className="creator-office__rank-progress-copy">
          <strong>{progression.current_rank_name ?? "Rank path"}</strong>
          {progression.next_rank_name && progression.credits_to_next_rank !== null
            ? <span>{new Intl.NumberFormat("en-US").format(progression.credits_to_next_rank)} to {progression.next_rank_name}</span>
            : <span>Highest configured rank reached</span>}
        </div>
        <div className="creator-office__progress-track" role="progressbar"
          aria-label="Progress to next Creator rank" aria-valuemin={0} aria-valuemax={100}
          aria-valuenow={rankProgress}>
          <span style={{ width: `${rankProgress}%` }}/>
        </div>
        <p>{progression.milestones_completed} of {progression.milestones_total} rank milestones completed</p>
        {progression.private_campaign_access
          ? <span className="creator-office__unlock">Private campaign access unlocked</span>
          : null}
      </div> : <p className="creator-office__rank-unconfigured">The rank path and award rules are not configured yet.</p>}
    </section>
    <div className="desk-unavailable creator-office__notice">
      <strong>Daily quests are not live yet.</strong>
      <p>This balance includes only credits recorded by Cosign’s verified server ledger. Quest progress and rewards will appear after the quest system launches.</p>
    </div>
  </div>;
}

export function CreatorOfficeLoadFailure({ appearance }: {
  appearance: "light" | "dark" | "system";
}) {
  return <div className={`role-desk role-desk--${appearance}`}>
    <main className="desk-workspace-chooser creator-office__failure" role="alert">
      <p className="role-desk__eyebrow">Creator Office</p>
      <h1>Your Office could not load.</h1>
      <p>Your account was not changed. Reload to check your current server profile.</p>
      <form action="" method="get"><button className="onboarding-start__primary" type="submit">Try again</button></form>
    </main>
  </div>;
}
