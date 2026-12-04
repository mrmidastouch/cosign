import type { ReactNode } from "react";
import { ProductAnalyticsProvider } from "@/components/analytics/product-analytics-provider";
import { CreatorProgressionBootstrap } from "@/components/desks/creator-progression-bootstrap";
import { StaffWorkspaceSection } from "@/components/staff/staff-workspace-section";
import { loadAppearance } from "@/lib/supabase/appearance";
import { requireAccountSection } from "@/lib/supabase/require-account-section";
import { withBoardReadTimeout } from "@/lib/creator-board-read-timeout";

export default async function CreatorSectionLayout({ children }: { children: ReactNode }) {
  const { client, identities, user } = await requireAccountSection("creator");
  if (identities.role === "staff") {
    const appearance = await withBoardReadTimeout(loadAppearance(client)).catch(() => null) ?? "system";
    return <StaffWorkspaceSection section="creator" appearance={appearance}/>;
  }
  const content = identities.role === "creator"
    ? <CreatorProgressionBootstrap key={user.id} userId={user.id}>{children}</CreatorProgressionBootstrap>
    : children;
  return identities.role === "creator"
    ? <ProductAnalyticsProvider userId={user.id} role="creator">{content}</ProductAnalyticsProvider>
    : content;
}
