"use client";

import Link from "next/link";
import { useRouter } from "next/navigation";
import { useCallback, useEffect, useMemo, useRef, useState } from "react";
import { createBrowserSupabaseClient } from "@/lib/supabase/browser";
import { claimReferralRewards, loadReferralDashboard, type ReferralDashboard, type ReferralReward } from "@/lib/supabase/referrals";
import { DeskNavigation } from "@/components/desks/desk-navigation";
import { WorkspacePageHeading } from "@/components/desks/workspace-page-heading";
import styles from "./creator-referral-program.module.css";

type Props = {
  appearance: "light" | "dark" | "system";
  identityName: string;
  userId: string;
  role: "creator" | "brand";
  workspaceId?: string;
};

const currencyNumber = (minor: number, currency: string) => {
  const digits = new Intl.NumberFormat("en", { style: "currency", currency }).resolvedOptions().maximumFractionDigits ?? 2;
  return new Intl.NumberFormat(undefined, { style: "currency", currency }).format(minor / (10 ** digits));
};

const dateLabel = (value: string) => new Intl.DateTimeFormat(undefined, { dateStyle: "medium" }).format(new Date(value));

function rewardName(type: string): string {
  switch (type) {
    case "transaction_commission": return "Paid deal commission";
    case "creator_earnings_100": return "Creator reached $100";
    case "creator_earnings_1000": return "Creator reached $1,000";
    case "creator_earnings_5000": return "Creator reached $5,000";
    case "brand_first_paid_campaign": return "Brand’s first paid campaign";
    case "brand_creator_payouts_10000": return "Brand reached $10,000 in Creator payouts";
    case "creator_subscription_share": return "Creator subscription share";
    case "brand_subscription_share": return "Brand subscription share";
    case "subscription_month_6": return "Six-month subscription milestone";
    case "subscription_month_12": return "Twelve-month subscription milestone";
    default: return "Referral reward";
  }
}

function rewardRemaining(reward: ReferralReward): number {
  return Math.max(0, reward.net_amount_minor ?? (reward.amount_minor - (reward.reversed_amount_minor ?? 0)));
}

export function CreatorReferralProgram({ appearance, identityName, userId, role, workspaceId }: Props) {
  const client = useMemo(() => createBrowserSupabaseClient(), []);
  const router = useRouter();
  const [dashboard, setDashboard] = useState<ReferralDashboard | null>(null);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);
  const [notice, setNotice] = useState<string | null>(null);
  const [claiming, setClaiming] = useState<string | null>(null);
  const generation = useRef(0);
  const claimInFlight = useRef(false);
  const roleName = role === "creator" ? "Creator Office" : "Brand workspace";
  const backHref = role === "creator" ? "/app/creator/office" : `/app/brand/desk${workspaceId ? `?workspace=${encodeURIComponent(workspaceId)}` : ""}`;
  const themeClass = appearance === "dark" ? styles.dark : appearance === "system" ? styles.system : styles.light;

  const reload = useCallback(async () => {
    const current = ++generation.current;
    setLoading(true);
    setError(null);
    try {
      const result = await loadReferralDashboard(client, userId);
      if (current === generation.current) setDashboard(result);
    } catch (reason) {
      if (current !== generation.current) return;
      setDashboard(null);
      const message = reason instanceof Error ? reason.message : "Referrals couldn’t load right now. Try again.";
      if (message.includes("sign-in changed")) {
        const next = `${window.location.pathname}${window.location.search}`;
        router.replace(`/auth?mode=signin&next=${encodeURIComponent(next)}`);
        return;
      }
      setError(message);
    } finally {
      if (current === generation.current) setLoading(false);
    }
  }, [client, router, userId]);

  useEffect(() => {
    let active = true;
    const { data: { subscription } } = client.auth.onAuthStateChange((event, session) => {
      if (!active || (session && session.user.id.toLowerCase() === userId.toLowerCase())) return;
      if (!session && event !== "SIGNED_OUT") return;
      generation.current += 1;
      setDashboard(null);
      setNotice(null);
      setError(null);
      setClaiming(null);
      const next = `${window.location.pathname}${window.location.search}`;
      router.replace(`/auth?mode=signin&next=${encodeURIComponent(next)}`);
    });
    void reload();
    return () => {
      active = false;
      generation.current += 1;
      subscription.unsubscribe();
    };
  }, [client, reload, router, userId]);

  const active = Boolean(dashboard?.program_enabled && dashboard.referral_access_enabled);
  const signupLink = dashboard && typeof window !== "undefined"
    ? `${window.location.origin}/auth?mode=signup&ref=${encodeURIComponent(dashboard.code)}` : "";

  async function copyLink() {
    if (!signupLink) return;
    try {
      await navigator.clipboard.writeText(signupLink);
      setNotice("Referral link copied.");
      setError(null);
    } catch {
      setNotice("Copying isn’t available in this browser. Select and copy the link below.");
    }
  }

  async function claim(currency: string) {
    if (!active || claiming || claimInFlight.current) return;
    claimInFlight.current = true;
    const current = generation.current;
    let reloadGeneration: number | null = null;
    setClaiming(currency);
    setNotice(null);
    setError(null);
    try {
      const result = await claimReferralRewards(client, userId, currency);
      if (current !== generation.current) return;
      setNotice(`${currencyNumber(result.amount_minor, result.currency_code)} was added to your Cosign balance ledger. No money was transferred.`);
      const pendingReload = reload();
      reloadGeneration = generation.current;
      await pendingReload;
    } catch (reason) {
      if (current === generation.current) setError(reason instanceof Error ? reason.message : "The claim could not be confirmed. Refresh and check your balance.");
    } finally {
      claimInFlight.current = false;
      if (current === generation.current || reloadGeneration === generation.current) setClaiming(null);
    }
  }

  return <div className={`${styles.shell} ${themeClass} role-desk role-desk--${role} role-desk--${appearance}`}>
    <header className={`${styles.topbar} role-desk__header`}>
      <Link href="/" aria-label="Cosign home"><img src="/cosign-wordmark-aligned.png" alt="Cosign"/></Link>
      <span className="role-desk__role">{roleName}</span>
      <Link className={styles.back} href={backHref}><span aria-hidden="true">←</span> Back</Link>
    </header>

    <main className={`${styles.main} role-desk__main`} aria-labelledby="creator-referral-title">
      <WorkspacePageHeading
        id="creator-referral-title"
        className={styles.heading}
        eyebrow={roleName}
        title="Referral program"
        description="Refer a Creator or Brand. Track signups, qualifying activity, and rewards in one place."
      />

      {loading && !dashboard ? <section className={styles.status} role="status">
        <p className={styles.statusLabel}><span aria-hidden="true"/>Loading</p>
        <h2>Loading your referral dashboard…</h2>
      </section> : error && !dashboard ? <section className={styles.status} role="alert">
        <p className={styles.statusLabel}><span aria-hidden="true"/>Unavailable</p>
        <h2>Referral details couldn’t load.</h2>
        <p>{error}</p>
        <button className={styles.action} type="button" onClick={() => void reload()}>Try again</button>
      </section> : dashboard ? <>
        <section className={styles.status} aria-labelledby="referral-status-title">
          <p className={styles.statusLabel}><span aria-hidden="true"/>{active ? "Program open" : dashboard.program_enabled ? "Access paused" : "Pending launch"}</p>
          <h2 id="referral-status-title">{active ? "Your referral link is ready." : dashboard.program_enabled ? "Referral access is paused." : "Your referral code is reserved."}</h2>
          <p>{active
            ? "Share it with someone new. Their signup is attributed once and stays connected to your account."
            : dashboard.program_enabled
              ? "Links and reward claims are paused for this account. Contact Cosign support if you think this is a mistake."
              : "Referral sharing and claims stay off until the program launch and refund window are configured."}</p>
          <div className={styles.codeRow}>
            <div><span>Your code</span><strong>{dashboard.code}</strong></div>
            {active && <button className={styles.action} type="button" onClick={() => void copyLink()}>Copy invite link</button>}
          </div>
          {active && <label className={styles.linkField}>Invite link
            <input readOnly value={signupLink} onFocus={(event) => event.currentTarget.select()} aria-label="Your referral signup link"/>
          </label>}
        </section>

        <section className={styles.dashboard} aria-label="Referral activity">
          <article className={styles.card}>
            <p className={styles.eyebrow}>Your referrals</p>
            <div className={styles.metrics}>
              <div><strong>{dashboard.summary.signups}</strong><span>Signed up</span></div>
              <div><strong>{dashboard.summary.qualified}</strong><span>Qualified</span></div>
            </div>
            <div className={styles.amountGroups}>
              {amountRows("Pending", dashboard.summary.pending)}
              {amountRows("Available to claim", dashboard.summary.available)}
              {amountRows("Claimed", dashboard.summary.claimed)}
              {amountRows("Cosign balance", dashboard.summary.balance)}
            </div>
            {active && Object.entries(dashboard.summary.available).filter(([, amount]) => amount > 0).map(([currency, amount]) =>
              <button className={styles.claim} key={currency} type="button" disabled={claiming !== null}
                onClick={() => void claim(currency)}>
                {claiming === currency ? "Adding to your balance…" : `Add ${currencyNumber(amount, currency)} to Cosign balance`}
                <span aria-hidden="true">→</span>
              </button>)}
            <p className={styles.note}>{active
              ? "A claim records the reward in your Cosign balance. It does not transfer money. Withdrawals remain unavailable until Stripe payout setup and verification are complete and your TikTok and Instagram accounts are verified. The $15 minimum will apply."
              : "Reward totals are shown for reference. Claims stay disabled until the program is live and its refund window is configured."}</p>
          </article>

          <article className={styles.card}>
            <div className={styles.sectionHeading}><div><p className={styles.eyebrow}>Attributed accounts</p><h2>People who joined</h2></div><span>{dashboard.referrals.length} shown</span></div>
            {dashboard.referrals.length === 0 ? <p className={styles.empty}>No one has joined through your code yet.</p> :
              <ul className={styles.records}>{dashboard.referrals.map((invite) => <li key={invite.id}>
                <span className={styles.recordMark} aria-hidden="true">{invite.display_name.slice(0, 1).toUpperCase()}</span>
                <div><strong>{invite.display_name}</strong><span>{invite.role ? invite.role === "creator" ? "Creator" : "Brand" : "Cosign member"} · {invite.status === "qualified" ? "Qualified" : "Signed up"}</span></div>
                <time dateTime={invite.attributed_at}>{dateLabel(invite.attributed_at)}</time>
              </li>)}</ul>}
          </article>

          <article className={styles.card}>
            <div className={styles.sectionHeading}><div><p className={styles.eyebrow}>Reward history</p><h2>Earned and pending</h2></div><span>{dashboard.rewards.length} shown</span></div>
            {dashboard.rewards.length === 0 ? <p className={styles.empty}>Qualified rewards will appear here with their release dates.</p> :
              <ul className={styles.records}>{dashboard.rewards.map((reward) => {
                const remaining = rewardRemaining(reward);
                const status = (reward.reversed_amount_minor ?? 0) > 0
                  ? remaining === 0 ? "Reversed" : `Adjusted · ${reward.status}`
                  : reward.status.charAt(0).toUpperCase() + reward.status.slice(1);
                return <li key={reward.id}>
                  <span className={styles.rewardMark} aria-hidden="true">{reward.status === "available" ? "✓" : "·"}</span>
                  <div><strong>{rewardName(reward.type)}</strong><span>{status} · eligible {dateLabel(reward.eligible_at)}</span></div>
                  <b>{currencyNumber(remaining, reward.currency)}</b>
                </li>;
              })}</ul>}
          </article>

          <article className={styles.card}>
            <p className={styles.eyebrow}>Program rules</p>
            <h2>When rewards count</h2>
            <ul className={styles.rules}>
              <li>Any Creator or Brand account may refer either role. Each new account keeps its original attribution.</li>
              <li>Commissions are 25% of Cosign’s 0.5% transaction fee for 12 months. The Creator’s contracted amount is unchanged.</li>
              <li>Rewards qualify after verification and a completed paid deal, Brand approval, and the configured refund/dispute window.</li>
              <li>Creator milestones: $5 at $100 earned, $10 at $1,000, and $25 at $5,000. Brand milestones: $10 after the first paid campaign and $100 at $10,000 in Creator payouts.</li>
              <li>Self-referrals, duplicate accounts, and fabricated deals do not qualify. Refunds and chargebacks can reverse rewards.</li>
            </ul>
            <p className={styles.note}>Subscription rewards remain inactive until subscriptions launch. Cosign balance claims are ledger entries, not a payment or withdrawal.</p>
          </article>
        </section>
      </> : null}

      {(notice || (dashboard && error)) && <p className={styles.feedback} role={error ? "alert" : "status"}>{error ?? notice}</p>}
    </main>

    <DeskNavigation role={role} current={role === "creator" ? "Office" : "Desk"}
      workspaceId={workspaceId} identityName={identityName}
      ready={role === "creator" ? { Office: true } : { Desk: true }}/>
  </div>;
}

function amountRows(title: string, amounts: Record<string, number>) {
  const entries = Object.entries(amounts).filter(([, amount]) => amount !== 0).sort(([left], [right]) => left.localeCompare(right));
  if (!entries.length) return null;
  return <div className={styles.amountGroup} key={title}><span>{title}</span>{entries.map(([currency, amount]) =>
    <strong key={currency}>{currencyNumber(amount, currency)}</strong>)}</div>;
}
