import Link from "next/link";
import type { ReactNode } from "react";

type Destination = {
  label: string;
  href?: string;
  icon: ReactNode;
};

const icons: Record<string, ReactNode> = {
  Desk: <><path d="m3 10 9-7 9 7v10a1 1 0 0 1-1 1H4a1 1 0 0 1-1-1z"/><path d="M9 21v-7h6v7"/></>,
  Board: <><rect x="3" y="4" width="18" height="16" rx="3"/><path d="M7 9h10M7 13h7M7 17h5"/></>,
  Community: <><circle cx="9" cy="8" r="3"/><path d="M3 20v-2a6 6 0 0 1 12 0v2M17 8a3 3 0 1 1 0 6M18 16a4 4 0 0 1 3 4"/></>,
  Deals: <><path d="M3 7h18v13H3zM7 7V4h10v3M8 12h8M8 16h5"/></>,
  Training: <><path d="m2 8 10-5 10 5-10 5zM5 10v6c4 3 10 3 14 0v-6M22 8v7"/></>,
  Office: <><rect x="3" y="4" width="18" height="16" rx="2"/><path d="M8 4v16M8 9h10M8 14h10"/></>,
  Campaigns: <><rect x="3" y="4" width="18" height="16" rx="3"/><path d="M7 9h10M7 13h7M7 17h5"/></>,
  Creators: <><circle cx="9" cy="8" r="3"/><path d="M3 20v-2a6 6 0 0 1 12 0v2M17 8a3 3 0 1 1 0 6M18 16a4 4 0 0 1 3 4"/></>,
  Contracts: <><path d="M6 2h9l4 4v16H6zM15 2v5h4M9 12h7M9 16h7"/></>,
  Inbox: <><path d="M4 5h16v14H4zM4 14h5l2 3h2l2-3h5"/></>,
};

function Icon({ label }: { label: string }) {
  return <svg viewBox="0 0 24 24" fill="none" stroke="currentColor"
    strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
    {icons[label]}
  </svg>;
}

export function DeskNavigation({ role, current, ready = {}, workspaceId }: {
  role: "creator" | "brand";
  current: string;
  ready?: Record<string, boolean>;
  workspaceId?: string;
}) {
  const brandDeskHref = workspaceId
    ? `/app/brand/desk?workspace=${encodeURIComponent(workspaceId)}`
    : "/app/brand/desk";
  const workspaceQuery = workspaceId ? `?workspace=${encodeURIComponent(workspaceId)}` : "";
  const creatorDestinations: Destination[] = [
    { label: "Desk", href: ready.Desk ? "/app/creator/desk" : undefined, icon: icons.Desk },
    { label: "Board", href: ready.Board ? "/board" : undefined, icon: icons.Board },
    { label: "Community", href: ready.Community ? "/app/creator/community" : undefined, icon: icons.Community },
    { label: "Deals", href: ready.Deals ? "/deals" : undefined, icon: icons.Deals },
    { label: "Training", href: "/app/creator/training", icon: icons.Training },
    { label: "Office", href: "/app/creator/office", icon: icons.Office },
  ];
  const brandDestinations: Destination[] = [
    { label: "Desk", href: ready.Desk ? brandDeskHref : undefined, icon: icons.Desk },
    { label: "Campaigns", href: ready.Campaigns ? `/brand/campaigns${workspaceQuery}` : undefined, icon: icons.Campaigns },
    { label: "Creators", href: ready.Creators ? `/brand/creators${workspaceQuery}` : undefined, icon: icons.Creators },
    { label: "Contracts", href: ready.Contracts ? `/brand/contracts${workspaceQuery}` : undefined, icon: icons.Contracts },
    { label: "Inbox", href: ready.Inbox ? `/brand/inbox${workspaceQuery}` : undefined, icon: icons.Inbox },
  ];
  const destinations = role === "creator" ? creatorDestinations : brandDestinations;
  return <nav className={`desk-nav desk-nav--${role}`} aria-label={`${role === "creator" ? "Creator" : "Brand"} navigation`}>
    {destinations.map((destination) => {
      const isCurrent = current === destination.label;
      const content = <><Icon label={destination.label}/><span>{destination.label}</span></>;
      return destination.href
        ? <Link key={destination.label} className={`desk-nav__item${isCurrent ? " is-current" : ""}`}
          href={destination.href} aria-current={isCurrent ? "page" : undefined}>{content}</Link>
        : <span key={destination.label} className="desk-nav__item is-disabled" aria-disabled="true"
          title={`${destination.label} is not available yet`}>{content}</span>;
    })}
  </nav>;
}
