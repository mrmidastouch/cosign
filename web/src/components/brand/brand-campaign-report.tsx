"use client";

import Link from "next/link";
import { useCallback, useEffect, useMemo, useRef, useState } from "react";
import { DeskNavigation } from "@/components/desks/desk-navigation";
import { brandCampaignReportDenied, loadBrandCampaignReport, type BrandCampaignReport } from "@/lib/supabase/brand-campaign-report";
import { createBrowserSupabaseClient } from "@/lib/supabase/browser";
import { OwnerSessionMismatchError, runWithOwnerAccess } from "@/lib/supabase/owner-access";
import { startVisibleOnlineRefreshPoll } from "@/lib/visible-online-refresh-poll";
import { BrandCampaignNavigation } from "./brand-campaign-navigation";
import campaign from "./brand-campaign-overview.module.css";
import styles from "./brand-campaign-report.module.css";

type ReportView = { kind: "ready"; report: BrandCampaignReport } | { kind: "error" | "access_lost" };
const kinds = { tiktok_shop: "TikTok Shop", ugc: "UGC", meta_ads: "Meta Ads" };
const countFormat = new Intl.NumberFormat("en-US");
const timeFormat = new Intl.DateTimeFormat("en-US", {
  dateStyle: "medium", timeStyle: "short", timeZone: "UTC",
});

function ReportSection({ title, total, rows, empty }: {
  title: string;
  total: number | null;
  rows: [string, number][];
  empty: string;
}) {
  return <section className={styles.section}>
    <div className={styles.sectionTitle}>
      <h2>{title}</h2>
      {total !== null && <strong aria-label={`${countFormat.format(total)} total`}>{countFormat.format(total)}</strong>}
    </div>
    {total ? <dl>{rows.map(([label, count]) => <div key={label}>
      <dt>{label}</dt><dd>{countFormat.format(count)}</dd>
    </div>)}</dl> : <p>{empty}</p>}
  </section>;
}

export function BrandCampaignReportPage({ userId, workspaceId, campaignId, brandName, initialReport, appearance, ready }: {
  userId: string;
  workspaceId: string;
  campaignId: string;
  brandName: string;
  initialReport: BrandCampaignReport | null;
  appearance: "light" | "dark" | "system";
  ready: Record<string, boolean>;
}) {
  const client = useMemo(() => createBrowserSupabaseClient(), []);
  const [view, setView] = useState<ReportView>(initialReport ? { kind: "ready", report: initialReport } : { kind: "error" });
  const [reading, setReading] = useState(false);
  const request = useRef<symbol | null>(null);
  const accessLost = useRef(false);
  const deny = useCallback(() => {
    accessLost.current = true;
    request.current = null;
    setReading(false);
    setView({ kind: "access_lost" });
  }, []);

  const refresh = useCallback(async (manual = false) => {
    if (request.current || accessLost.current || document.hidden || !navigator.onLine) return;
    const active = Symbol();
    request.current = active;
    if (manual) setReading(true);
    try {
      const report = await runWithOwnerAccess(client, userId, (ownerClient) =>
        loadBrandCampaignReport(ownerClient, workspaceId, campaignId));
      if (request.current === active) setView({ kind: "ready", report });
    } catch (cause) {
      if (request.current !== active) return;
      if (cause instanceof OwnerSessionMismatchError || brandCampaignReportDenied(cause)) deny();
      else setView({ kind: "error" });
    } finally {
      if (request.current === active) {
        request.current = null;
        if (manual) setReading(false);
      }
    }
  }, [campaignId, client, deny, userId, workspaceId]);

  useEffect(() => {
    const { data: { subscription } } = client.auth.onAuthStateChange((_event, session) => {
      if (session?.user.id.toLowerCase() !== userId.toLowerCase()) deny();
    });
    const recheck = () => { void refresh(); };
    const stopPoll = startVisibleOnlineRefreshPoll(recheck);
    window.addEventListener("focus", recheck);
    window.addEventListener("online", recheck);
    window.addEventListener("pageshow", recheck);
    document.addEventListener("visibilitychange", recheck);
    return () => {
      request.current = null;
      subscription.unsubscribe();
      stopPoll();
      window.removeEventListener("focus", recheck);
      window.removeEventListener("online", recheck);
      window.removeEventListener("pageshow", recheck);
      document.removeEventListener("visibilitychange", recheck);
    };
  }, [client, deny, refresh, userId]);

  const report = view.kind === "ready" ? view.report : null;
  const path = `/brand/campaigns/${encodeURIComponent(campaignId)}`;
  const workspace = `?workspace=${encodeURIComponent(workspaceId)}`;
  const applications = report?.applications;
  const deliverables = report?.deliverables;
  const links = report?.verified_post_links;
  return <div className={`role-desk role-desk--brand role-desk--${appearance} ${campaign.page}`}>
    <main className={campaign.workspace}>
      {view.kind === "access_lost" ? <div role="alert" className={styles.message}>
        <h1>Campaign report unavailable</h1>
        <p>Your account or campaign access changed.</p>
        <button type="button" onClick={() => window.location.reload()}>Reload page</button>
      </div> : <>
        <div className={campaign.topline}><Link href={`/brand/campaigns${workspace}`}>
          <span aria-hidden="true">‹</span> Campaigns</Link></div>
        <div className={`${campaign.heading} ${styles.heading}`}>
          <div>
            <h1>{report?.title?.trim() || "Campaign report"}</h1>
            {report && <p>{kinds[report.campaign_type]} · All brief versions · <time dateTime={report.as_of}>
              {timeFormat.format(new Date(report.as_of))} UTC</time></p>}
          </div>
          {report && <button type="button" disabled={reading} onClick={() => { void refresh(true); }}>
            {reading ? "Refreshing…" : "Refresh report"}</button>}
        </div>
        <BrandCampaignNavigation className={campaign.tabs} current="report" overviewHref={`${path}${workspace}`}
          applicantsHref={report?.applicants_available ? `${path}/applicants${workspace}` : undefined}
          reportHref={`${path}/report${workspace}`} inboxHref={ready.Inbox ? `/brand/inbox${workspace}` : undefined} />
        {view.kind === "error" && <div className={styles.message} role="alert">
          <p>The campaign report couldn’t load.</p>
          <button type="button" disabled={reading} onClick={() => { void refresh(true); }}>
            {reading ? "Loading…" : "Retry report"}</button>
        </div>}
        {report && <div className={styles.metrics} aria-label="Campaign activity">
          <ReportSection title="Applications" total={applications?.total ?? null}
            empty={applications ? "No applications recorded." : "Requires application review access."}
            rows={applications ? [["Submitted", applications.submitted], ["Under review", applications.under_review],
              ["Accepted", applications.accepted], ["Passed", applications.passed],
              ["Withdrawn", applications.withdrawn], ["Closed", applications.closed]] : []} />
          <ReportSection title="Deliverables" total={deliverables?.total ?? null}
            empty={deliverables ? "No deal deliverables recorded." : "Requires deliverable review access."}
            rows={deliverables ? [["Not started", deliverables.not_started], ["Submitted", deliverables.submitted],
              ["In review", deliverables.in_review], ["Revision requested", deliverables.revision_requested],
              ["Approved", deliverables.approved]] : []} />
          {report.campaign_type === "ugc" && <ReportSection title="Verified post links" total={links?.total ?? null}
            empty={links ? "No verified post links recorded." : "Requires deliverable review access."}
            rows={links ? [["TikTok", links.tiktok], ["Instagram", links.instagram], ["YouTube", links.youtube],
              ["Published after the deadline", links.published_after_deadline]] : []} />}
          <p className={styles.source}>Activity comes from Cosign campaign records. Platform performance metrics are unavailable.</p>
        </div>}
      </>}
    </main>
    {view.kind !== "access_lost" && <DeskNavigation role="brand" current="Campaigns" workspaceId={workspaceId}
      identityName={brandName} ready={ready} />}
  </div>;
}
