import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { BrandDeskView, DeskEntryFailure } from "@/components/desks/desk-views";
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
import { createServerSupabaseClient } from "@/lib/supabase/server";
import { redirectToSignIn } from "@/lib/supabase/redirect-to-sign-in";

export const dynamic = "force-dynamic";
export const metadata: Metadata = { robots: { index: false, follow: false } };

type PageProps = { searchParams: Promise<{ workspace?: string }> };
const uuid = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;

export default async function BrandDeskPage({ searchParams }: PageProps) {
  if (!brandDeskPreviewReady()) notFound();
  const client = await createServerSupabaseClient();
  const { data: auth, error: authError } = await client.auth.getUser();
  if (authError || !auth.user) await redirectToSignIn();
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
        <p className="role-desk__eyebrow">Brand Desk</p>
        <h1>Choose a Brand workspace</h1>
        <p>Select the workspace whose priorities you want to see.</p>
        <ul>{resume.workspaces.map((option) => <li key={option.workspaceId}>
          <a href={`/app/brand/desk?workspace=${encodeURIComponent(option.workspaceId)}`}>
            <strong>{option.brandName}</strong><span>@{option.handle}</span>
          </a>
        </li>)}</ul>
      </main>
    </div>;
  }
  if (resume.kind !== "brand_ready") notFound();

  const creatorsReady = brandCreatorDiscoveryPreviewReady();
  const [profileResult, campaignResult, notificationResult, creatorResult] = await Promise.all([
    client.from("profiles").select("avatar_path")
      .eq("id", resume.profileId).maybeSingle(),
    listBrandCampaignSummaries(client, resume.workspaceId, null, 20)
      .then((page) => page.campaigns).catch(() => null),
    brandNotificationsPreviewReady()
      ? countMyUnreadNotifications(client, "brand").catch(() => null)
      : Promise.resolve(null),
    creatorsReady ? loadBrandCreatorPreview(client, resume.workspaceId) : Promise.resolve(null),
  ]);
  const campaignsReady = brandCampaignPreviewReady();
  const notificationsReady = brandNotificationsPreviewReady();
  const avatarUrl = profileResult.data?.avatar_path
    ? await createProfileMediaPreviewUrl(client, profileResult.data.avatar_path).catch(() => null)
    : null;
  return <BrandDeskView
    appearance={appearance}
    brandName={resume.brandName}
    workspaceId={resume.workspaceId}
    avatarUrl={avatarUrl}
    campaigns={campaignResult ?? []}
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
