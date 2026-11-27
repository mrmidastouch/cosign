import type { Metadata } from "next";
import Link from "next/link";
import { notFound } from "next/navigation";
import { ProductAnalyticsSettings } from "@/components/settings/product-analytics-settings";
import { loadAccountSignupIdentities } from "@/lib/supabase/onboarding";
import { loadAppearance, type Appearance } from "@/lib/supabase/appearance";
import { createServerSupabaseClient } from "@/lib/supabase/server";
import { redirectToSignIn } from "@/lib/supabase/redirect-to-sign-in";
import { DeskNavigation } from "@/components/desks/desk-navigation";
import { RoleWorkspaceHeader } from "@/components/desks/role-workspace-header";
import {
  boardPreviewReady,
  brandCampaignPreviewReady,
  brandContractsPreviewReady,
  brandCreatorDiscoveryPreviewReady,
  brandDeskPreviewReady,
  brandInboxPreviewReady,
  creatorCommunityPreviewReady,
  creatorDealsPreviewReady,
  creatorDeskPreviewReady,
} from "@/lib/onboarding-preview-gate";
import { loadCreatorOnboardingResume } from "@/lib/supabase/onboarding-resume";
import { listActiveBrandInboxWorkspaces } from "@/lib/supabase/brand-private-inbox";
import styles from "./page.module.css";

export const dynamic = "force-dynamic";
export const metadata: Metadata = { title: "Usage analytics · Cosign", robots: { index: false, follow: false } };

export default async function ProductAnalyticsSettingsPage() {
  const client = await createServerSupabaseClient();
  const { data, error } = await client.auth.getUser();
  if (error || !data.user) return redirectToSignIn();
  const user = data.user;

  let identities;
  try { identities = await loadAccountSignupIdentities(client); }
  catch { notFound(); }
  if (identities.role !== "creator" && identities.role !== "brand") notFound();

  const appearance: Appearance = await loadAppearance(client).catch(() => null) ?? "system";
  let identityName = "";
  let workspaceId: string | undefined;
  if (identities.role === "creator") {
    const resume = await loadCreatorOnboardingResume(client).catch(() => null);
    if (resume?.kind === "creator_ready") identityName = resume.displayName;
  } else {
    const workspaces = await listActiveBrandInboxWorkspaces(client, user.id).catch(() => []);
    identityName = workspaces[0]?.name ?? "";
    workspaceId = workspaces[0]?.id;
  }
  const profileHref = identities.role === "brand" && workspaceId
    ? `/app/brand/profile/edit?workspace=${encodeURIComponent(workspaceId)}`
    : identities.role === "brand" ? "/app/brand/profile/edit" : "/app/creator/profile/edit";

  return <div className={`${styles.shell} role-desk role-desk--${identities.role} role-desk--${appearance}`}>
    <RoleWorkspaceHeader role={identities.role} name={identityName || (identities.role === "creator" ? "Creator" : "Brand")}
      profileHref={profileHref} avatarUrl={null} notifications={null}/>
    <main className={styles.page}>
      <div className={styles.inner}>
        <Link className={styles.back} href="/settings/account">‹&nbsp; Account and data</Link>
        <ProductAnalyticsSettings userId={user.id} role={identities.role}/>
      </div>
    </main>
    {identities.role === "creator" && <DeskNavigation role="creator" current=""
      identityName={identityName} ready={{ Desk: creatorDeskPreviewReady(), Board: boardPreviewReady(),
        Community: creatorCommunityPreviewReady(), Deals: creatorDealsPreviewReady() }} />}
    {identities.role === "brand" && <DeskNavigation role="brand" current="" workspaceId={workspaceId}
      identityName={identityName} ready={{ Desk: brandDeskPreviewReady(), Campaigns: brandCampaignPreviewReady(),
        Creators: brandCreatorDiscoveryPreviewReady(), Contracts: brandContractsPreviewReady(),
        Inbox: brandInboxPreviewReady() }} />}
  </div>;
}
