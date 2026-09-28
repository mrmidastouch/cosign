import type { ReactNode } from "react";
import { StaffWorkspaceSection } from "@/components/staff/staff-workspace-section";
import { loadAppearance } from "@/lib/supabase/appearance";
import { requireAccountSection } from "@/lib/supabase/require-account-section";

export default async function CreatorSectionLayout({ children }: { children: ReactNode }) {
  const { client, identities } = await requireAccountSection("creator");
  if (identities.role === "staff") {
    const appearance = await loadAppearance(client).catch(() => null) ?? "system";
    return <StaffWorkspaceSection section="creator" appearance={appearance}/>;
  }
  return children;
}
