import type { ReactNode } from "react";
import { StaffWorkspaceSection } from "@/components/staff/staff-workspace-section";
import { loadAppearance } from "@/lib/supabase/appearance";
import { requireAccountSection } from "@/lib/supabase/require-account-section";

export default async function BrandSectionLayout({ children }: { children: ReactNode }) {
  const { client, identities } = await requireAccountSection("brand");
  if (identities.role === "staff") {
    const appearance = await loadAppearance(client).catch(() => null) ?? "system";
    return <StaffWorkspaceSection section="brand" appearance={appearance}/>;
  }
  return children;
}
