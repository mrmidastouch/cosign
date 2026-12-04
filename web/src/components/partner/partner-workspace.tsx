"use client";

import Link from "next/link";
import { useEffect, useRef, useState } from "react";
import { SignOutControl } from "@/components/auth/sign-out-control";
import { createBrowserSupabaseClient } from "@/lib/supabase/browser";
import { OwnerSessionMismatchError, runWithOwnerAccess } from "@/lib/supabase/owner-access";
import { withBoardReadTimeout } from "@/lib/creator-board-read-timeout";
import { loadPartnerScope, loadPartnerSummary, partnerAccessDenied, partnerScopeKey, type PartnerSummary } from "@/lib/supabase/partner-workspace";
import styles from "./partner.module.css";

const kinds = { ugc: "UGC", tiktok_shop: "TikTok Shop", meta_ads: "Meta Ads" };
const states = { draft: "Draft", pending_checks: "Pending checks", published: "Published", paused: "Paused",
  filled_or_closed: "Closed", archived: "Archived", removed: "Removed" };

export function PartnerWorkspace({ ownerId, appearance }: { ownerId: string; appearance: "light" | "dark" | "system" }) {
  const [data, setData] = useState<PartnerSummary | null>(null);
  const [state, setState] = useState<"loading" | "ready" | "denied" | "error">("loading");
  const [workspace, setWorkspace] = useState("");
  const refreshRef = useRef<() => void>(() => undefined);

  useEffect(() => {
    const client = createBrowserSupabaseClient();
    let active = true;
    let signedIn = false;
    let generation = 0;
    let inFlight = false;
    let saved: PartnerSummary | null = null;
    let denied = false;

    async function refresh(force = false) {
      if (!active || !signedIn || denied || inFlight || document.hidden) return;
      inFlight = true;
      const check = generation;
      let expired = false;
      const current = () => active && signedIn && check === generation && !document.hidden && !expired;
      try {
        const verified = await withBoardReadTimeout(runWithOwnerAccess(client, ownerId, async (owner) => {
          const scope = await loadPartnerScope(owner);
          const previous = saved;
          if (previous && partnerScopeKey(previous.brands) === scope && !force) return previous;
          if (!current()) return null;
          if (!previous || partnerScopeKey(previous.brands) !== scope) setData(null);
          const summary = await loadPartnerSummary(owner);
          if (partnerScopeKey(summary.brands) !== await loadPartnerScope(owner)) return null;
          return summary;
        }));
        if (!current()) return;
        saved = verified;
        setData(verified);
        setState(verified ? "ready" : "loading");
        setWorkspace((value) => verified?.brands.some((brand) => brand.workspace_id === value) ? value : "");
      } catch (cause) {
        if (!current()) return;
        // A timed-out read may still settle; it must not change this or a later retry.
        expired = true;
        saved = null;
        setData(null);
        denied = partnerAccessDenied(cause) || cause instanceof OwnerSessionMismatchError;
        setState(denied ? "denied" : "error");
      } finally {
        inFlight = false;
        if (active && check !== generation) void refresh();
      }
    }

    refreshRef.current = () => { void refresh(true); };
    const { data: { subscription } } = client.auth.onAuthStateChange((_event, session) => {
      if (session?.user.id.toLowerCase() !== ownerId.toLowerCase()) {
        signedIn = false;
        denied = true;
        generation += 1;
        saved = null;
        setData(null);
        setState("denied");
      } else if (!signedIn && !denied) {
        signedIn = true;
        queueMicrotask(() => { void refresh(); });
      }
    });
    function handleVisibility() {
      generation += 1;
      if (document.hidden) setData(null);
      else void refresh();
    }
    const handleFocus = () => { void refresh(); };
    document.addEventListener("visibilitychange", handleVisibility);
    window.addEventListener("focus", handleFocus);
    const timer = window.setInterval(() => { void refresh(); }, 5000);
    return () => {
      active = false;
      subscription.unsubscribe();
      document.removeEventListener("visibilitychange", handleVisibility);
      window.removeEventListener("focus", handleFocus);
      window.clearInterval(timer);
    };
  }, [ownerId]);

  const campaigns = data?.campaigns.filter((campaign) => !workspace || campaign.workspace_id === workspace) ?? [];
  return <div className={`role-desk role-desk--${appearance} ${styles.shell}`}>
    <header className={`role-desk__header ${styles.header}`}>
      <Link href="/" aria-label="Cosign home"><img src="/cosign-wordmark-aligned.png" alt="Cosign"/></Link>
      <div className="role-desk__header-actions">
        <Link className={styles.accountLink} href="/settings/account">Account and data</Link>
        <SignOutControl destination="/" placement="inline"/>
      </div>
    </header>
    <main className={styles.main} aria-labelledby="partner-heading">
      <div className={styles.heading}>
        <h1 id="partner-heading">Partner workspace</h1>
        {data && <button type="button" onClick={() => refreshRef.current()}>Refresh</button>}
      </div>
      {!data && <div className={styles.card} role="status">
        {state === "denied" ? <><p>Your Partner access is unavailable.</p><Link href="/app">Check account access</Link></>
          : state === "error" ? <><p>Partner details couldn’t load.</p><button type="button" onClick={() => refreshRef.current()}>Try again</button></>
            : <p>Checking your Partner access…</p>}
      </div>}
      {data && <>
        <section className={styles.card} aria-labelledby="partner-brands-title">
          <h2 id="partner-brands-title">Brands</h2>
          {data.brands.length === 0 ? <p>No Brands are assigned to your account.</p> : <ul className={styles.brandList}>
            {data.brands.map((brand) => <li key={brand.workspace_id}>
              <strong>{brand.brand_name}</strong><span>{brand.relationship_kind === "assigned" ? "Assigned" : "Referred"}</span>
            </li>)}
          </ul>}
        </section>
        <section className={styles.card} aria-labelledby="partner-campaigns-title">
          <div className={styles.heading}>
            <h2 id="partner-campaigns-title">Campaigns</h2>
            {data.brands.length > 1 && <label>Brand<select value={workspace} onChange={(event) => setWorkspace(event.target.value)}>
              <option value="">All assigned Brands</option>
              {data.brands.map((brand) => <option key={brand.workspace_id} value={brand.workspace_id}>{brand.brand_name}</option>)}
            </select></label>}
          </div>
          {campaigns.length === 0 ? <p>No campaign summaries are available.</p> : <ul className={styles.campaignList}>
            {campaigns.map((campaign) => <li key={campaign.campaign_id}>
              <div><h3>{campaign.campaign_title}</h3><p>{campaign.brand_name}</p></div>
              <p>{kinds[campaign.campaign_kind]} · {states[campaign.campaign_state]} · {campaign.visibility === "public" ? "Public" : "Invite only"}</p>
              <time dateTime={campaign.published_at ?? campaign.created_at}>{new Date(campaign.published_at ?? campaign.created_at).toLocaleDateString()}</time>
            </li>)}
          </ul>}
        </section>
      </>}
    </main>
  </div>;
}
