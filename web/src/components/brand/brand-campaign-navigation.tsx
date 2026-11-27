"use client";

import Link from "next/link";
import { useSyncExternalStore } from "react";

function subscribeToLocation(update: () => void) {
  window.addEventListener("hashchange", update);
  window.addEventListener("popstate", update);
  return () => {
    window.removeEventListener("hashchange", update);
    window.removeEventListener("popstate", update);
  };
}

function currentHash() { return window.location.hash; }
function serverHash() { return ""; }

export function BrandCampaignNavigation({
  className, current, overviewHref, applicantsHref, reportHref, inboxHref,
}: {
  className: string;
  current: "overview" | "applicants" | "report";
  overviewHref: string;
  applicantsHref?: string;
  reportHref?: string;
  inboxHref?: string;
}) {
  const hash = useSyncExternalStore(subscribeToLocation, currentHash, serverHash);
  const onOverview = current === "overview";
  const onDeliverables = onOverview && hash === "#deliverables";

  return <nav className={className} aria-label="Campaign pages">
    {onOverview
      ? <a href="#overview" aria-current={!onDeliverables ? "location" : undefined}>Overview</a>
      : <Link href={overviewHref}>Overview</Link>}
    {applicantsHref && <Link href={applicantsHref}
      aria-current={current === "applicants" ? "page" : undefined}>Applicants</Link>}
    {onOverview
      ? <a href="#deliverables" aria-current={onDeliverables ? "location" : undefined}>Deliverables</a>
      : <Link href={`${overviewHref}#deliverables`}>Deliverables</Link>}
    {reportHref && <Link href={reportHref} aria-current={current === "report" ? "page" : undefined}>Report</Link>}
    {inboxHref && <Link href={inboxHref}>Brand inbox</Link>}
  </nav>;
}
