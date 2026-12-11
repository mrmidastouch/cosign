import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { BrandBillingPage } from "@/components/brand/brand-billing";
import { WorkspacePageHeading } from "@/components/desks/workspace-page-heading";
import {
  brandBillingPreviewReady, brandCampaignPreviewReady, brandContractsPreviewReady,
  brandCreatorDiscoveryPreviewReady, brandDeskPreviewReady, brandInboxPreviewReady,
} from "@/lib/onboarding-preview-gate";
import { loadAppearance } from "@/lib/supabase/appearance";
import { loadBrandOnboardingResume } from "@/lib/supabase/onboarding-resume";
import { createServerSupabaseClient } from "@/lib/supabase/server";
import { redirectToSignIn } from "@/lib/supabase/redirect-to-sign-in";
import styles from "@/components/brand/brand-billing.module.css";

export const dynamic = "force-dynamic";
export const metadata: Metadata = { robots: { index: false, follow: false } };

type PageProps = { searchParams: Promise<{ workspace?: string }> };
const uuid = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;

export default async function BrandBillingRoute({ searchParams }: PageProps) {
  if (!brandBillingPreviewReady()) notFound();
  const client = await createServerSupabaseClient();
  const { data: auth, error: authError } = await client.auth.getUser();
  if (authError || !auth.user) return redirectToSignIn();
  const authenticatedUser = auth.user;

  const { workspace } = await searchParams;
  if (workspace && !uuid.test(workspace)) notFound();
  const selectedWorkspace = workspace?.toLowerCase();
  const appearancePromise = loadAppearance(client).catch(() => null);
  const resume = await loadBrandOnboardingResume(client, selectedWorkspace).catch((error: unknown) => {
    if (error instanceof Error && error.message === "Brand workspace is unavailable.") notFound();
    return null;
  });
  const appearance = await appearancePromise ?? "system";
  if (!resume) {
    const retryHref = workspace
      ? `/app/brand/billing?workspace=${encodeURIComponent(workspace)}`
      : "/app/brand/billing";
    return <main className={`role-desk role-desk--brand role-desk--${appearance} brand-billing__failure ${styles.failure}`}>
      <section role="alert">
        <h1>Brand billing could not load</h1>
        <p>Your workspace could not be verified. Check your connection and retry.</p>
        <a href={retryHref}>Try again</a>
      </section>
    </main>;
  }
  if (resume.kind === "choose_brand_workspace") {
    return <main className={`role-desk role-desk--brand role-desk--${appearance} brand-billing__chooser ${styles.chooser}`}>
      <WorkspacePageHeading className="workspace-page-heading--flush" eyebrow="Brand settings" title="Choose a Brand workspace"
        description="Select the workspace whose billing screen you want to open."/>
      <ul>{resume.workspaces.map((option) => <li key={option.workspaceId}>
        <a href={`/app/brand/billing?workspace=${encodeURIComponent(option.workspaceId)}`}>
          <strong>{option.brandName}</strong><span>@{option.handle}</span>
        </a>
      </li>)}</ul>
    </main>;
  }
  if (resume.kind !== "brand_ready") notFound();
  return <BrandBillingPage workspaceId={resume.workspaceId} ownerId={authenticatedUser.id}
    brandName={resume.brandName} appearance={appearance} navigationReady={{
      Desk: brandDeskPreviewReady(), Campaigns: brandCampaignPreviewReady(),
      Creators: brandCreatorDiscoveryPreviewReady(), Contracts: brandContractsPreviewReady(),
      Inbox: brandInboxPreviewReady(),
    }}/>
}
