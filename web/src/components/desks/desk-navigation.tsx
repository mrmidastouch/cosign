import Link from "next/link";
import type { CSSProperties, ReactNode } from "react";
import { roleNavigationDestinations, type RoleNavigationLabel, type RoleNavigationRole } from "@/lib/role-navigation";

type Destination = {
  label: RoleNavigationLabel;
  href?: string;
  icon: ReactNode;
  locked?: boolean;
  available: boolean;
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
  Team: <><circle cx="9" cy="8" r="3"/><path d="M3 20v-2a6 6 0 0 1 12 0v2M17 8a3 3 0 1 1 0 6M18 16a4 4 0 0 1 3 4"/></>,
};

function Icon({ label }: { label: string }) {
  return <svg viewBox="0 0 24 24" fill="none" stroke="currentColor"
    strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
    {icons[label]}
  </svg>;
}

export function DeskNavigation({ role, current, ready = {}, workspaceId, showIdentity = false,
  showWordmark = false, identityName }: {
  role: RoleNavigationRole;
  current: string;
  ready?: Record<string, boolean>;
  workspaceId?: string;
  showIdentity?: boolean;
  showWordmark?: boolean;
  identityName?: string;
}) {
  const brandDeskHref = workspaceId
    ? `/app/brand/desk?workspace=${encodeURIComponent(workspaceId)}`
    : "/app/brand/desk";
  const workspaceQuery = workspaceId ? `?workspace=${encodeURIComponent(workspaceId)}` : "";
  const creatorHrefs: Partial<Record<RoleNavigationLabel, string>> = {
    Desk: "/app/creator/desk",
    Board: "/board",
    Community: "/app/creator/community",
    Deals: "/deals",
    // Keep training locked, but let people open its status page so tapping the
    // padlock explains why the lessons and quizzes are not available yet.
    Training: "/app/creator/training",
    Office: "/app/creator/office",
  };
  const brandHrefs: Partial<Record<RoleNavigationLabel, string>> = {
    Desk: brandDeskHref,
    Campaigns: `/brand/campaigns${workspaceQuery}`,
    Creators: `/brand/creators${workspaceQuery}`,
    Contracts: `/brand/contracts${workspaceQuery}`,
    Inbox: `/brand/inbox${workspaceQuery}`,
    // Team access is part of every Brand workspace. Do not let a page-specific
    // readiness map make this shared destination disappear on sibling routes.
    Team: `/app/brand/team${workspaceQuery}`,
  };
  const destinations = roleNavigationDestinations[role].map((label) => ({
    label,
    href: role === "creator" ? creatorHrefs[label] : brandHrefs[label],
    icon: icons[label],
    locked: role === "creator" && label === "Training",
    // Keep the rail geometry and destinations stable across pages. A route can
    // disable its own destination explicitly, but an omitted readiness flag
    // must not make that shared navigation item disappear.
    available: ready[label] !== false,
  }));
  const roleName = role === "creator" ? "Creator" : "Brand";

  return <nav className={`desk-nav desk-nav--${role}${showWordmark ? " desk-nav--wordmark" : ""}`}
    style={{ "--desk-nav-columns": destinations.length } as CSSProperties}
    aria-label={`${roleName} navigation`}>
    {showWordmark && <div className="desk-nav__identity desk-nav__identity--wordmark" aria-hidden="true">
      <img src="/cosign-wordmark-aligned.png" alt="" />
    </div>}
    {(role === "creator" || showIdentity) && <div className="desk-nav__identity desk-nav__identity--creator" aria-hidden="true">
      <span className="desk-nav__identity-copy"><strong>{identityName?.trim() || "Creator"}</strong></span>
    </div>}
    {role === "brand" && identityName?.trim() && <div className="desk-nav__identity desk-nav__identity--brand"
      title={identityName.trim()}>
      <strong>{identityName.trim()}</strong>
    </div>}
    {destinations.map((destination) => {
      const isCurrent = current === destination.label;
      const content = <><Icon label={destination.label}/><span className="desk-nav__label">{destination.label}{destination.locked && <svg className="desk-nav__lock" viewBox="0 0 16 16" fill="none" aria-hidden="true"><rect x="3.25" y="7" width="9.5" height="7" rx="1.5"/><path d="M5.25 7V5a2.75 2.75 0 0 1 5.5 0v2"/></svg>}</span></>;
      const className = `desk-nav__item${isCurrent ? " is-current" : ""}${destination.locked ? " desk-nav__item--locked" : ""}`;
      if (!destination.available) {
        return <span key={destination.label} className={`${className} is-disabled`}
          aria-current={isCurrent ? "page" : undefined} aria-disabled="true"
          title={`${destination.label} is not available yet`}>{content}</span>;
      }
      if (destination.locked) {
        return <Link key={destination.label} href={destination.href!} className={className}
          aria-current={isCurrent ? "page" : undefined}
          aria-label="Training, locked for now. Open for details."
          title="Video lessons and quizzes are being planned">{content}</Link>;
      }
      return <Link key={destination.label} className={`desk-nav__item${isCurrent ? " is-current" : ""}`}
        href={destination.href!} aria-current={isCurrent ? "page" : undefined}>{content}</Link>;
    })}
  </nav>;
}
