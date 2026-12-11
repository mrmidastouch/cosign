import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { BrandDeskSetupView, BrandDeskView, DeskEntryFailure } from "@/components/desks/desk-views";
import { WorkspacePageHeading } from "@/components/desks/workspace-page-heading";
import {
  brandApplicantDeepLinkPreviewReady, brandCampaignPreviewReady, brandContractsPreviewReady,
  brandCreatorDiscoveryPreviewReady, brandDeskPreviewReady,
  brandInboxPreviewReady, brandNotificationsPreviewReady,
  supportTicketsPreviewReady,
} from "@/lib/onboarding-preview-gate";
import { listBrandCampaignSummaries } from "@/lib/supabase/brand-campaign-summaries";
import { loadBrandCreatorPreview } from "@/lib/supabase/brand-creator-discovery";
import { countMyUnreadNotifications } from "@/lib/supabase/in-app-notifications";
import { createProfileMediaPreviewUrl } from "@/lib/supabase/profile-media";
import { loadAppearance } from "@/lib/supabase/appearance";
import { loadBrandOnboardingResume } from "@/lib/supabase/onboarding-resume";
import { loadBrandWorkEmailVerification } from "@/lib/supabase/onboarding-drafts";
import { createServerSupabaseClient } from "@/lib/supabase/server";
import { getRequestAuthResponse } from "@/lib/supabase/request-scope";
import { redirectToSignIn } from "@/lib/supabase/redirect-to-sign-in";

export const dynamic = "force-dynamic";
export const metadata: Metadata = { robots: { index: false, follow: false } };

type PageProps = { searchParams: Promise<{ workspace?: string }> };
const uuid = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;

export default async function BrandDeskPage({ searchParams }: PageProps) {
  if (!brandDeskPreviewReady()) notFound();
  const client = await createServerSupabaseClient();
  const { data: auth, error: authError } = await getRequestAuthResponse(client);
  if (authError || !auth.user) return redirectToSignIn();
  const { workspace } = await searchParams;
  if (workspace && !uuid.test(workspace)) notFound();
  const appearancePromise = loadAppearance(client).catch(() => null);
  const resume = await loadBrandOnboardingResume(client, workspace).catch((error: unknown) => {
    if (error instanceof Error && error.message === "Brand workspace is unavailable.") notFound();
    return null;
  });
  const appearance = await appearancePromise ?? "system";
  if (!resume) return <DeskEntryFailure role="brand" appearance={appearance} workspaceId={workspace}/>;
  if (resume.kind === "choose_brand_workspace") {
    return <div className={`role-desk role-desk--${appearance}`}>
      <main className="desk-workspace-chooser">
        <WorkspacePageHeading className="workspace-page-heading--flush" eyebrow="Brand Desk" title="Choose a Brand workspace"
          description="Select the workspace whose priorities you want to see."/>
        <ul>{resume.workspaces.map((option) => <li key={option.workspaceId}>
          <a href={`/app/brand/desk?workspace=${encodeURIComponent(option.workspaceId)}`}>
            <strong>{option.brandName}</strong><span>@{option.handle}</span>
          </a>
        </li>)}</ul>
      </main>
    </div>;
  }
  if (resume.kind === "brand_draft") {
    const verificationResult = await loadBrandWorkEmailVerification(client, resume.profileId)
      .then((verified) => verified)
      .catch(() => null);
    return <BrandDeskSetupView
      appearance={appearance}
      name={resume.brandName}
      handle={resume.handle}
      workspaceId={resume.workspaceId}
      currentScreen={resume.screen}
      workEmailVerified={verificationResult}
    />;
  }
  if (resume.kind !== "brand_ready") notFound();

  const creatorsReady = brandCreatorDiscoveryPreviewReady();
  const [profileResult, campaignResult, notificationResult, creatorResult, membership] = await Promise.all([
    client.from("profiles").select("avatar_path")
      .eq("id", resume.profileId).maybeSingle(),
    listBrandCampaignSummaries(client, resume.workspaceId, null, 20).catch(() => null),
    brandNotificationsPreviewReady()
      ? countMyUnreadNotifications(client, "brand").catch(() => null)
      : Promise.resolve(null),
    creatorsReady ? loadBrandCreatorPreview(client, resume.workspaceId) : Promise.resolve(null),
    client.from("brand_memberships").select("role,revoked_at")
      .eq("workspace_id", resume.workspaceId).eq("user_id", auth.user.id).maybeSingle(),
  ]);
  if (membership.error) return <DeskEntryFailure role="brand" appearance={appearance} workspaceId={resume.workspaceId}/>;
  if (!membership.data || membership.data.revoked_at !== null) notFound();
  const workspaceOwner = membership.data.role === "owner";
  const campaignsReady = brandCampaignPreviewReady();
  const notificationsReady = brandNotificationsPreviewReady();
  const avatarUrl = profileResult.data?.avatar_path
    ? await createProfileMediaPreviewUrl(client, profileResult.data.avatar_path).catch(() => null)
    : null;
  return <BrandDeskView
    userId={auth.user.id}
    appearance={appearance}
    brandName={resume.brandName}
    workspaceId={resume.workspaceId}
    workspaceOwner={workspaceOwner}
    avatarUrl={avatarUrl}
    campaigns={(campaignResult?.campaigns ?? []).filter((campaign) => workspaceOwner || campaign.view_campaigns_visible === true)}
    campaignsHasMore={campaignResult !== null && campaignResult.nextCursor !== null}
    creators={creatorResult?.creators ?? []}
    creatorPortraits={creatorResult?.portraits ?? {}}
    creatorLoadFailed={creatorResult?.loadFailed ?? false}
    unreadCount={notificationResult}
    campaignLoadFailed={campaignResult === null}
    notificationLoadFailed={notificationsReady && notificationResult === null}
    ready={{
      campaigns: campaignsReady,
      creators: creatorsReady,
      inbox: brandInboxPreviewReady(),
      contracts: brandContractsPreviewReady(),
      notifications: notificationsReady,
      applicantLinks: campaignsReady && brandApplicantDeepLinkPreviewReady(),
      support: supportTicketsPreviewReady(),
    }}
  />;
}
