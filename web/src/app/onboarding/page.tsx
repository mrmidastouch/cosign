import type { Metadata } from "next";
import { notFound, redirect } from "next/navigation";
import { ConnectedOnboardingStart } from "@/components/onboarding/onboarding-start";
import { createServerSupabaseClient } from "@/lib/supabase/server";
import {
  brandDeskPreviewReady, creatorDeskPreviewReady, creatorPerformanceAvailability,
  emailSignInReady, onboardingPreviewReady,
} from "@/lib/onboarding-preview-gate";
import { SignOutControl } from "@/components/auth/sign-out-control";
import { redirectToSignIn } from "@/lib/supabase/redirect-to-sign-in";
import { brandWorkspaceOnboardingReturnTo, creatorCampaignOnboardingReturnTo, creatorCampaignReturnTo } from "@/lib/supabase/email-auth-routing.mjs";
import { hasCurrentPartnerAccount } from "@/lib/supabase/partner-workspace";

export const dynamic = "force-dynamic";
export const metadata: Metadata = { robots: { index: false, follow: false } };

// This prelaunch route stays closed until Auth callbacks and later onboarding
// steps can be exercised with real accounts. It is never linked publicly.
export default async function OnboardingPage({ searchParams }: {
  searchParams: Promise<{ role?: string; workspace?: string; campaign?: string | string[]; version?: string | string[] }>;
}) {
  if (!onboardingPreviewReady()) notFound();

  const query = await searchParams;
  const initialRole = query.role === "creator" || query.role === "brand" ? query.role : undefined;
  if (query.workspace !== undefined && ((query.role !== undefined && query.role !== "brand")
      || !brandWorkspaceOnboardingReturnTo(query.workspace))) notFound();
  const workspaceId = query.workspace?.toLowerCase();
  const campaignSetup = query.role === "creator" && typeof query.campaign === "string" && typeof query.version === "string"
    ? creatorCampaignOnboardingReturnTo(query.campaign, query.version) : null;
  if ((query.campaign !== undefined || query.version !== undefined) && (!campaignSetup || query.workspace !== undefined)) notFound();
  const campaignReturn = campaignSetup ? creatorCampaignReturnTo(query.campaign, query.version) : null;

  const client = await createServerSupabaseClient();
  const { data, error } = await client.auth.getUser();
  if (error || !data.user) return redirectToSignIn();
  if (await hasCurrentPartnerAccount(client).catch(() => null) !== false) redirect("/app");

  return <>
    <SignOutControl destination={emailSignInReady() ? "/auth?mode=signin" : "/"} />
    <ConnectedOnboardingStart userId={data.user.id} initialRole={initialRole} initialWorkspaceId={workspaceId}
      initialCampaignReturn={campaignReturn ?? undefined} initialReturnTo={campaignSetup ?? undefined} deskReady={{
      creator: creatorDeskPreviewReady(),
      brand: brandDeskPreviewReady(),
    }} canConnectYouTube={creatorDeskPreviewReady() && creatorPerformanceAvailability().youtube} />
  </>;
}
