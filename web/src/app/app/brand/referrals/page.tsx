import type { Metadata } from "next";
import { notFound, redirect } from "next/navigation";
import { CreatorReferralProgram } from "@/components/desks/creator-referral-program";
import { brandDeskPreviewReady } from "@/lib/onboarding-preview-gate";
import { loadAppearance } from "@/lib/supabase/appearance";
import { loadBrandOnboardingResume } from "@/lib/supabase/onboarding-resume";
import { createServerSupabaseClient } from "@/lib/supabase/server";
import { redirectToSignIn } from "@/lib/supabase/redirect-to-sign-in";

export const dynamic = "force-dynamic";
export const metadata: Metadata = {
  title: "Referral program · Brand workspace",
  robots: { index: false, follow: false },
};

type PageProps = { searchParams: Promise<{ workspace?: string }> };
const uuid = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;

export default async function BrandReferralProgramPage({ searchParams }: PageProps) {
  if (!brandDeskPreviewReady()) notFound();
  const client = await createServerSupabaseClient();
  const { data: auth, error: authError } = await client.auth.getUser();
  if (authError || !auth.user) return redirectToSignIn();
  const { workspace } = await searchParams;
  if (workspace && !uuid.test(workspace)) notFound();

  const resume = await loadBrandOnboardingResume(client, workspace).catch(() => null);
  if (!resume || resume.kind === "identity_required") notFound();
  if (resume.kind === "choose_brand_workspace") redirect("/app/brand/desk");
  if (resume.kind !== "brand_ready") {
    redirect(`/app/brand/desk${resume.workspaceId ? `?workspace=${encodeURIComponent(resume.workspaceId)}` : ""}`);
  }
  const appearance = await loadAppearance(client).catch(() => null);
  return <CreatorReferralProgram
    appearance={appearance ?? "system"}
    identityName={resume.brandName}
    userId={auth.user.id}
    role="brand"
    workspaceId={resume.workspaceId}
  />;
}
