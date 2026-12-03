import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { BrandProfileEditor, ProfileEditorLoadFailure } from "@/components/profile/profile-editor";
import { WorkspacePageHeading } from "@/components/desks/workspace-page-heading";
import {
  appearanceSettingsPreviewReady, brandBillingPreviewReady, brandCampaignPreviewReady,
  brandContractsPreviewReady, brandCreatorDiscoveryPreviewReady, brandDeskPreviewReady,
  brandInboxPreviewReady, passwordRecoveryReady, supportTicketsPreviewReady,
} from "@/lib/onboarding-preview-gate";
import { createProfileMediaPreviewUrl } from "@/lib/supabase/profile-media";
import { createServerSupabaseClient } from "@/lib/supabase/server";
import { redirectToSignIn } from "@/lib/supabase/redirect-to-sign-in";
import { loadBrandOnboardingResume } from "@/lib/supabase/onboarding-resume";
import { loadMyBrandProfileForEdit } from "@/lib/supabase/profile-editor";
import { loadAppearance } from "@/lib/supabase/appearance";
import { profileEditorRetryPath } from "@/lib/profile-editor-route";
import { getOptionalSiteOrigin } from "@/lib/site-origin";
import { withBoardReadTimeout } from "@/lib/creator-board-read-timeout";
import { getPublicAuthState } from "@/lib/supabase/request-scope";
import layout from "@/components/profile/profile-editor.module.css";

export const dynamic = "force-dynamic";
export const metadata: Metadata = { robots: { index: false, follow: false } };

type PageProps = { searchParams: Promise<{ workspace?: string }> };
const uuid = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;

function brandNavigationReady() {
  return {
    Desk: brandDeskPreviewReady(),
    Campaigns: brandCampaignPreviewReady(),
    Creators: brandCreatorDiscoveryPreviewReady(),
    Contracts: brandContractsPreviewReady(),
    Inbox: brandInboxPreviewReady(),
    Team: true,
  };
}

export default async function BrandProfileEditPage({ searchParams }: PageProps) {
  if (!brandDeskPreviewReady()) notFound();
  const client = await createServerSupabaseClient();
  const { workspace } = await searchParams;
  if (workspace && !uuid.test(workspace)) notFound();
  const auth = await getPublicAuthState(client);
  if (auth.status === "anonymous") await redirectToSignIn();
  if (auth.status !== "authenticated") {
    return <ProfileEditorLoadFailure role="brand" backHref="/app/brand/desk"
      retryHref={profileEditorRetryPath("brand", workspace)}/>;
  }
  const expectedUserId = auth.user.id;
  let recoverySiteOrigin: string | null = null;
  try { recoverySiteOrigin = getOptionalSiteOrigin(); } catch { /* Keep the recovery action unavailable for invalid origins. */ }
  const recoveryReady = passwordRecoveryReady() && recoverySiteOrigin !== null;
  const [appearanceResult, resume] = await Promise.all([
    withBoardReadTimeout(loadAppearance(client)).catch(() => null),
    withBoardReadTimeout(loadBrandOnboardingResume(client, workspace)).catch((error: unknown) => {
      if (error instanceof Error && error.message === "Brand workspace is unavailable.") notFound();
      return null;
    }),
  ]);
  const appearance = appearanceResult ?? "system";
  if (!resume) {
    return <ProfileEditorLoadFailure role="brand" backHref="/app/brand/desk"
      retryHref={profileEditorRetryPath("brand", workspace)} appearance={appearance}/>;
  }
  if (resume.kind === "choose_brand_workspace") {
    return <div className={`role-desk role-desk--brand role-desk--${appearance} profile-editor-page profile-editor-page--${appearance} ${layout.shell}`}>
      <main className={`desk-workspace-chooser ${layout.chooser}`}>
      <WorkspacePageHeading className="workspace-page-heading--flush" eyebrow="Brand profile" title="Choose a Brand workspace"
        description="Select the profile you want to edit."/>
      <ul>{resume.workspaces.map((option) => <li key={option.workspaceId}>
        <a href={`/app/brand/profile/edit?workspace=${encodeURIComponent(option.workspaceId)}`}>
          <strong>{option.brandName}</strong><span>@{option.handle}</span>
        </a>
      </li>)}</ul>
      </main>
    </div>;
  }
  if (resume.kind !== "brand_ready") notFound();

  try {
    const profile = await withBoardReadTimeout(loadMyBrandProfileForEdit(client, resume.profileId));
    const avatarUrl = profile.avatar_path
      ? await withBoardReadTimeout(createProfileMediaPreviewUrl(client, profile.avatar_path)).catch(() => null)
      : null;
    return <BrandProfileEditor key={`${expectedUserId}:${resume.workspaceId}:${profile.profile_id}`}
      expectedUserId={expectedUserId} initial={profile} initialAvatarUrl={avatarUrl}
      workspaceId={resume.workspaceId} workspaceName={resume.brandName}
      navigationReady={brandNavigationReady()} appearance={appearance}
      appearanceHref={appearanceSettingsPreviewReady()
        ? `/settings/appearance?role=brand&workspace=${encodeURIComponent(resume.workspaceId)}&from=profile`
        : undefined}
      recoveryReady={recoveryReady} recoverySiteOrigin={recoverySiteOrigin}
      billingEnabled={brandBillingPreviewReady()}
      supportEnabled={supportTicketsPreviewReady()}/>;
  } catch {
    return <ProfileEditorLoadFailure role="brand"
      backHref={`/app/brand/desk?workspace=${encodeURIComponent(resume.workspaceId)}`}
      retryHref={profileEditorRetryPath("brand", resume.workspaceId)}
      appearance={appearance} workspaceId={resume.workspaceId} workspaceName={resume.brandName}
      navigationReady={brandNavigationReady()}/>;
  }
}
