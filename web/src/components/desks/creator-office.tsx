import Link from "next/link";
import { SignOutControl } from "@/components/auth/sign-out-control";
import { DeskNavigation } from "@/components/desks/desk-navigation";

type CreatorOfficeProfile = {
  displayName: string;
  handle: string;
  avatarUrl: string | null;
};

export function CreatorOffice({ profile, appearance, ready }: {
  profile: CreatorOfficeProfile;
  appearance: "light" | "dark" | "system";
  ready: { desk: boolean; board: boolean; community: boolean; deals: boolean; support: boolean };
}) {
  return <div className={`role-desk role-desk--creator creator-office creator-office--${appearance}`}>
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
        <div className="desk-unavailable creator-office__notice">
          <strong>Progress tracking is not active yet.</strong>
          <p>Credits, rank progress, and daily quests will appear when Cosign can award them from verified server activity. No progress or rewards are being estimated here.</p>
        </div>
      </section>

      <section className="role-desk__section" aria-labelledby="creator-office-wallet-title">
        <div className="role-desk__section-title">
          <div><p className="role-desk__eyebrow">Payments</p><h2 id="creator-office-wallet-title">Wallet</h2></div>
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
          <Link href="/settings/appearance"><span><strong>Appearance</strong><small>Choose light, dark, or system appearance.</small></span><span aria-hidden="true">›</span></Link>
          <Link href="/app/creator/training"><span><strong>Training</strong><small>Training stays locked until lessons and curriculum are ready.</small></span><span aria-hidden="true">›</span></Link>
          {ready.deals && <Link href="/deals"><span><strong>Work history</strong><small>Open your server-recorded campaigns, deals, and deliverables.</small></span><span aria-hidden="true">›</span></Link>}
          <Link href="/account-deletion"><span><strong>Account and data</strong><small>Review current account deletion and data export availability.</small></span><span aria-hidden="true">›</span></Link>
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

export function CreatorOfficeLoadFailure() {
  return <main className="desk-workspace-chooser creator-office__failure" role="alert">
    <p className="role-desk__eyebrow">Creator Office</p>
    <h1>Your Office could not load.</h1>
    <p>Your account was not changed. Reload to check your current server profile.</p>
    <form action="" method="get"><button className="onboarding-start__primary" type="submit">Try again</button></form>
  </main>;
}
