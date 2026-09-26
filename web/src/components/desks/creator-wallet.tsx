import Link from "next/link";
import { DeskNavigation } from "@/components/desks/desk-navigation";

const walletMeasures = [
  { label: "Available to withdraw", value: "Not available" },
  { label: "Pending", value: "Not available" },
  { label: "Lifetime earnings", value: "Not available" },
];

const earningCategories = ["TikTok Shop", "UGC", "Meta Ads"];

export function CreatorWallet({
  appearance,
  ready,
}: {
  appearance: "light" | "dark" | "system";
  ready: { desk: boolean; board: boolean; community: boolean; deals: boolean };
}) {
  return <div className={`role-desk role-desk--creator role-desk--${appearance} creator-wallet creator-wallet--${appearance}`}>
    <header className="role-desk__header">
      <Link href="/" aria-label="Cosign home"><img src="/cosign-wordmark.png" alt="Cosign"/></Link>
      <span className="role-desk__role">Creator Office</span>
      <Link className="creator-wallet__back" href="/app/creator/office">Back to Office</Link>
    </header>

    <main className="role-desk__main" aria-labelledby="creator-wallet-title">
      <p className="role-desk__eyebrow">Payments</p>
      <h1 id="creator-wallet-title">Wallet</h1>
      <p className="creator-wallet__intro">Payment records will appear here when Cosign’s payment service is approved and connected.</p>

      <section className="creator-wallet__available" aria-labelledby="creator-wallet-available-title">
        <div>
          <p id="creator-wallet-available-title">Available to withdraw</p>
          <strong>Not available</strong>
          <span>No verified balance is available to show.</span>
        </div>
        <button type="button" disabled aria-describedby="creator-wallet-withdrawal-reason">
          Withdraw to bank
        </button>
        <p id="creator-wallet-withdrawal-reason" className="creator-wallet__withdrawal-reason">
          Withdrawals are unavailable until payment and payout services are ready.
        </p>
      </section>

      <section className="creator-wallet__summary" aria-label="Wallet summary">
        {walletMeasures.map((measure) => <article className="creator-wallet__measure" key={measure.label}>
          <h2>{measure.label}</h2>
          <p>{measure.value}</p>
        </article>)}
      </section>

      <section className="creator-wallet__section" aria-labelledby="creator-wallet-category-title">
        <div className="creator-wallet__section-heading">
          <div><p className="role-desk__eyebrow">Earnings</p><h2 id="creator-wallet-category-title">By category</h2></div>
        </div>
        <ul className="creator-wallet__category-list">
          {earningCategories.map((category) => <li key={category}>
            <span>{category}</span><strong>Not available</strong>
          </li>)}
        </ul>
        <p className="creator-wallet__footnote">Category totals will be shown only when they can be verified from real payment records.</p>
      </section>

      <section className="creator-wallet__section" aria-labelledby="creator-wallet-transactions-title">
        <div className="creator-wallet__section-heading">
          <div><p className="role-desk__eyebrow">Activity</p><h2 id="creator-wallet-transactions-title">Transactions</h2></div>
        </div>
        <div className="creator-wallet__empty" role="status">
          <strong>Payment history isn’t available yet.</strong>
          <p>No transaction or withdrawal records are shown until Cosign can verify them.</p>
        </div>
      </section>

      <section className="creator-wallet__section" aria-labelledby="creator-wallet-destination-title">
        <div className="creator-wallet__section-heading">
          <div><p className="role-desk__eyebrow">Payouts</p><h2 id="creator-wallet-destination-title">Payout destination</h2></div>
        </div>
        <div className="creator-wallet__empty" role="status">
          <strong>No payout destination is connected.</strong>
          <p>Cosign will show a destination here after a supported payout service is approved and set up.</p>
        </div>
        <p className="creator-wallet__footnote">The minimum withdrawal is $15 once withdrawals become available.</p>
      </section>
    </main>

    <DeskNavigation role="creator" current="Office" ready={{
      Desk: ready.desk, Board: ready.board, Community: ready.community,
      Deals: ready.deals, Office: true,
    }}/>
  </div>;
}
