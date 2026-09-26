import Link from "next/link";
import type { CreatorRankPathSnapshot } from "@/lib/creator-rank-path";

const number = new Intl.NumberFormat("en-US");

export function CreatorRankPath({
  snapshot,
  appearance,
}: {
  snapshot: CreatorRankPathSnapshot | null;
  appearance: "light" | "dark" | "system";
}) {
  return <div className={`role-desk role-desk--creator role-desk--${appearance} creator-rank-path creator-rank-path--${appearance}`}>
    <header className="role-desk__header">
      <Link href="/" aria-label="Cosign home"><img src="/cosign-wordmark.png" alt="Cosign"/></Link>
      <span className="role-desk__role">Creator Office</span>
      <Link className="creator-rank-path__back" href="/app/creator/office">Back to Office</Link>
    </header>
    <main className="role-desk__main" aria-labelledby="creator-rank-path-title">
      <p className="role-desk__eyebrow">Creator progression</p>
      <h1 id="creator-rank-path-title">Cosign ranks</h1>
      <p className="creator-rank-path__intro">
        Your rank progress is based on Credits recorded by Cosign’s verified server ledger.
      </p>

      {snapshot ? <>
        <section className="creator-rank-path__balance" aria-label="Verified Credits balance">
          <span>Cosign Credits</span>
          <strong>{number.format(snapshot.credits_balance)}</strong>
          <small>earned from verified activity</small>
        </section>

        {snapshot.rank_path.length > 0 ? <ol className="creator-rank-path__list" aria-label="Configured rank path">
          {snapshot.rank_path.map((rank, index) => <li
            className={`creator-rank-path__row${rank.status === "current" ? " is-current" : ""}`}
            key={rank.rank_key}
            aria-current={rank.status === "current" ? "step" : undefined}
          >
            <span className="creator-rank-path__badge" aria-hidden="true">{index + 1}</span>
            <span className="creator-rank-path__rank-copy">
              <strong>{rank.display_name}</strong>
              <small>{number.format(rank.credits_required)} verified Credits</small>
              <small>{rank.private_campaign_access
                ? "Private campaign access unlocks at this rank."
                : "Rank milestone based on verified activity."}</small>
            </span>
            <span className={`creator-rank-path__status is-${rank.status}`}>
              {rank.status === "upcoming" ? "Locked" : rank.status === "current" ? "Current" : "Earned"}
            </span>
          </li>)}
        </ol> : <section className="creator-rank-path__empty" role="status">
          <strong>Rank milestones aren’t active yet.</strong>
          <p>Your verified balance is shown above. Rank names and thresholds will appear after Cosign configures them.</p>
        </section>}

        {snapshot.private_campaign_access && <p className="creator-rank-path__access" role="status">
          Private campaign access is active on your account.
        </p>}
        <p className="creator-rank-path__footer">More ranks may be added as Cosign grows.</p>
      </> : <section className="creator-rank-path__error" role="alert">
        <strong>Rank progress couldn’t load.</strong>
        <p>Check your connection and try again. Your server-recorded progress hasn’t been changed.</p>
        <form action="" method="get"><button className="onboarding-start__primary" type="submit">Try again</button></form>
      </section>}
    </main>
  </div>;
}
