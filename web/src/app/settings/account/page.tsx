import type { Metadata } from "next";
import Link from "next/link";
import { loadAppearance, type Appearance } from "@/lib/supabase/appearance";
import { createServerSupabaseClient } from "@/lib/supabase/server";
import { redirectToSignIn } from "@/lib/supabase/redirect-to-sign-in";
import { AccountDataControls } from "@/components/settings/account-data-controls";
import { DeskNavigation } from "@/components/desks/desk-navigation";
import { RoleWorkspaceHeader } from "@/components/desks/role-workspace-header";
import {
  accountLifecyclePreviewReady,
  boardPreviewReady,
  brandCampaignPreviewReady,
  brandContractsPreviewReady,
  brandCreatorDiscoveryPreviewReady,
  brandDeskPreviewReady,
  brandInboxPreviewReady,
  brandOwnershipTransferPreviewReady,
  creatorCommunityPreviewReady,
  creatorDealsPreviewReady,
  creatorDeskPreviewReady,
  partnerWorkspaceReady,
} from "@/lib/onboarding-preview-gate";
import { loadAccountSignupIdentities } from "@/lib/supabase/onboarding";
import { loadCreatorOnboardingResume } from "@/lib/supabase/onboarding-resume";
import { listActiveBrandInboxWorkspaces } from "@/lib/supabase/brand-private-inbox";
import { hasCurrentPartnerAccount } from "@/lib/supabase/partner-workspace";
import styles from "./page.module.css";

export const dynamic = "force-dynamic";
export const metadata: Metadata = { robots: { index: false, follow: false } };

export default async function AccountSettingsPage() {
  const client = await createServerSupabaseClient();
  const { data, error } = await client.auth.getUser();
  const user = data.user;
  if (error || !user) {
    await redirectToSignIn();
    return null;
  }

  const [savedAppearance, { data: creatorAccount, error: creatorAccountError }, identities] = await Promise.all([
    loadAppearance(client).catch(() => null),
    client.from("creator_accounts").select("profile_id").eq("user_id", user.id).maybeSingle(),
    loadAccountSignupIdentities(client).catch(() => null),
  ]);
  const appearance: Appearance = savedAppearance ?? "system";
  const canManageCreatorAccounts = !creatorAccountError
    && creatorAccount !== null
    && creatorDeskPreviewReady();
  let workspaceRole: "creator" | "brand" | null = null;
  let identityName = "";
  let workspaceId: string | undefined;
  let ownershipTeams: { id: string; name: string }[] = [];

  if (identities?.role === "creator") {
    workspaceRole = "creator";
    const resume = await loadCreatorOnboardingResume(client).catch(() => null);
    if (resume?.kind === "creator_ready") identityName = resume.displayName;
  } else if (identities?.role === "brand") {
    const [workspaces, ownerMemberships] = await Promise.all([
      listActiveBrandInboxWorkspaces(client, user.id).catch(() => []),
      brandOwnershipTransferPreviewReady()
        ? client.from("brand_memberships").select("workspace_id")
          .eq("user_id", user.id).eq("role", "owner").is("revoked_at", null) : null,
    ]);
    const ownerIds = new Set(ownerMemberships?.data?.map((row) => row.workspace_id) ?? []);
    ownershipTeams = workspaces.filter((workspace) => ownerIds.has(workspace.id));
    const activeWorkspace = workspaces[0];
    if (activeWorkspace) {
      workspaceRole = "brand";
      identityName = activeWorkspace.name;
      workspaceId = activeWorkspace.id;
    }
  }
  const canReturnToPartner = identities?.role === "unassigned" && partnerWorkspaceReady()
    && await hasCurrentPartnerAccount(client).catch(() => false);
  const accountLifecycleAvailable = accountLifecyclePreviewReady();
  const appearanceClass = appearance === "light" ? styles.light : appearance === "dark" ? styles.dark : styles.system;
  const profileHref = workspaceRole === "brand" && workspaceId
    ? `/app/brand/profile/edit?workspace=${encodeURIComponent(workspaceId)}`
    : "/app/creator/profile/edit";

  return <div className={`${styles.shell} ${appearanceClass}${workspaceRole
    ? ` role-desk role-desk--${workspaceRole} role-desk--${appearance}` : ""}`}>
    {workspaceRole && <RoleWorkspaceHeader role={workspaceRole} name={identityName
      || (workspaceRole === "creator" ? "Creator" : "Brand")}
      profileHref={profileHref} avatarUrl={null} notifications={null} />}
    <main className={styles.page}>
      <div className={styles.inner}>
        <Link className={styles.back} href={canReturnToPartner ? "/app/partner" : "/app"}>
          ‹&nbsp; {canReturnToPartner ? "Back to Partner workspace" : "Back to Cosign"}
        </Link>
        <header className={styles.heading}>
          <h1>Account and data</h1>
        </header>

        <section className={styles.status} aria-labelledby="account-data-status-title">
          <h2 id="account-data-status-title">
            {accountLifecycleAvailable ? "Export or request account deletion" : "Account data controls"}
          </h2>
          {!accountLifecycleAvailable && <p>Review the current status of account export and deletion below.</p>}
          <AccountDataControls key={user.id} expectedUserId={user.id} available={accountLifecycleAvailable}
            ownershipTeams={ownershipTeams} />
        </section>

        <section className={styles.detail} aria-labelledby="account-data-retention-title">
          <h2 id="account-data-retention-title">Stored information</h2>
          <p>Retention details, including legal, financial, and audit exceptions, are still under review.</p>
        </section>

        <section className={styles.detail} aria-labelledby="account-data-social-title">
          <h2 id="account-data-social-title">Connected accounts</h2>
          <div className={styles.socialCopy}>
            <p>Cosign marks a social account as connected only after provider sign-in verifies ownership. A handle in your profile alone does not verify an account.</p>
            {canManageCreatorAccounts && <Link className={styles.detailLink} href="/app/creator/profile/accounts">
              Manage connected accounts <span aria-hidden="true">→</span>
            </Link>}
            <p>If you authorized Cosign directly with a provider, revoke that access with the provider.</p>
          </div>
        </section>

        <nav className={styles.links} aria-label="Account policies">
          <h2>Account policies</h2>
          <Link href="/settings/analytics">Usage analytics preferences <span aria-hidden="true">→</span></Link>
          <Link href="/account-deletion">Account deletion information <span aria-hidden="true">↗</span></Link>
          <Link href="/privacy">Privacy <span aria-hidden="true">↗</span></Link>
        </nav>
      </div>
    </main>
    {workspaceRole === "creator" && <DeskNavigation role="creator" current=""
      identityName={identityName} ready={{ Desk: creatorDeskPreviewReady(), Board: boardPreviewReady(),
        Community: creatorCommunityPreviewReady(), Deals: creatorDealsPreviewReady() }} />}
    {workspaceRole === "brand" && <DeskNavigation role="brand" current="" workspaceId={workspaceId}
      identityName={identityName} ready={{ Desk: brandDeskPreviewReady(), Campaigns: brandCampaignPreviewReady(),
        Creators: brandCreatorDiscoveryPreviewReady(), Contracts: brandContractsPreviewReady(),
        Inbox: brandInboxPreviewReady() }} />}
  </div>;
}
