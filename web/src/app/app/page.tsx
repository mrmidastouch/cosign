import type { Metadata } from "next";
import { redirect } from "next/navigation";
import { brandDeskPreviewReady, creatorDeskPreviewReady } from "@/lib/onboarding-preview-gate";
import { createServerSupabaseClient } from "@/lib/supabase/server";
import { loadOwnedSignupIdentities } from "@/lib/supabase/onboarding";
import { loadBrandOnboardingResume, loadCreatorOnboardingResume } from "@/lib/supabase/onboarding-resume";

export const dynamic = "force-dynamic";
export const metadata: Metadata = { robots: { index: false, follow: false } };

export default async function WorkspaceEntryPage() {
  const client = await createServerSupabaseClient();
  const { data, error } = await client.auth.getUser();
  if (error || !data.user) redirect("/auth");

  const identities = await loadOwnedSignupIdentities(client);
  if (identities.creator && identities.brands.length === 0) {
    const resume = await loadCreatorOnboardingResume(client);
    redirect(resume.kind === "creator_ready" && creatorDeskPreviewReady()
      ? "/app/creator/desk" : "/onboarding");
  }
  if (!identities.creator && identities.brands.length > 0) {
    if (identities.brands.length > 1) redirect(brandDeskPreviewReady()
      ? "/app/brand/desk" : "/onboarding");
    const resume = await loadBrandOnboardingResume(client);
    redirect(resume.kind === "brand_ready" && brandDeskPreviewReady()
      ? "/app/brand/desk" : "/onboarding");
  }

  // The onboarding role route remains the documented shared entry for a new
  // account. This route never renders a cross-workspace or role-switch control.
  redirect("/onboarding");
}
