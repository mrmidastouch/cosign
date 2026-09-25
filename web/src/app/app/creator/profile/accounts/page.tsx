import type { Metadata } from "next";
import { notFound, redirect } from "next/navigation";
import { CreatorAccountsEditor, CreatorAccountsLoadFailure } from "@/components/profile/creator-accounts-editor";
import { creatorDeskPreviewReady } from "@/lib/onboarding-preview-gate";
import { loadAppearance } from "@/lib/supabase/appearance";
import { createServerSupabaseClient } from "@/lib/supabase/server";
import { loadCreatorOnboardingResume } from "@/lib/supabase/onboarding-resume";
import { loadMyCreatorAccountSettings } from "@/lib/supabase/creator-profile-accounts";

export const dynamic = "force-dynamic";
export const metadata: Metadata = { robots: { index: false, follow: false } };

export default async function CreatorProfileAccountsPage() {
  if (!creatorDeskPreviewReady()) notFound();
  const client = await createServerSupabaseClient();
  const { data: auth, error: authError } = await client.auth.getUser();
  if (authError || !auth.user) redirect("/auth");
  const appearance = await loadAppearance(client).catch(() => null) ?? "system";
  const resume = await loadCreatorOnboardingResume(client).catch(() => null);
  if (!resume || resume.kind !== "creator_ready") notFound();

  try {
    const accounts = await loadMyCreatorAccountSettings(client, resume.profileId);
    return <CreatorAccountsEditor profileId={resume.profileId} initial={accounts} appearance={appearance}/>;
  } catch {
    return <CreatorAccountsLoadFailure appearance={appearance}/>;
  }
}
