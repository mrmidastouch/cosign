import type { ReactNode } from "react";
import { ProductAnalyticsProvider } from "@/components/analytics/product-analytics-provider";
import { StaffWorkspaceSection } from "@/components/staff/staff-workspace-section";
import { loadAppearance } from "@/lib/supabase/appearance";
import { requireAccountSection } from "@/lib/supabase/require-account-section";
import { withBoardReadTimeout } from "@/lib/creator-board-read-timeout";

export default async function BrandSectionLayout({ children }: { children: ReactNode }) {
  const { client, identities, user } = await requireAccountSection("brand");
  if (identities.role === "staff") {
    const appearance = await withBoardReadTimeout(loadAppearance(client)).catch(() => null) ?? "system";
    return <StaffWorkspaceSection section="brand" appearance={appearance}/>;
  }
  return identities.role === "brand"
    ? <ProductAnalyticsProvider userId={user.id} role="brand">{children}</ProductAnalyticsProvider>
    : children;
}
