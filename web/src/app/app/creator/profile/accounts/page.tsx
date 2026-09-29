import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { CreatorAccountsEditor, CreatorAccountsLoadFailure } from "@/components/profile/creator-accounts-editor";
import { creatorDeskPreviewReady } from "@/lib/onboarding-preview-gate";
import { loadAppearance } from "@/lib/supabase/appearance";
import { createServerSupabaseClient } from "@/lib/supabase/server";
import { redirectToSignIn } from "@/lib/supabase/redirect-to-sign-in";
import { loadCreatorOnboardingResume } from "@/lib/supabase/onboarding-resume";
import { loadMyCreatorAccountSettings } from "@/lib/supabase/creator-profile-accounts";
import { resolveCreatorAccountSettingsEntry } from "@/lib/creator-account-settings-route";

export const dynamic = "force-dynamic";
export const metadata: Metadata = { robots: { index: false, follow: false } };

export default async function CreatorProfileAccountsPage() {
  if (!creatorDeskPreviewReady()) notFound();
  const client = await createServerSupabaseClient();
  const { data: auth, error: authError } = await client.auth.getUser();
  if (authError || !auth.user) await redirectToSignIn();
  const appearance = await loadAppearance(client).catch(() => null) ?? "system";
  const entry = await resolveCreatorAccountSettingsEntry(
    () => loadCreatorOnboardingResume(client),
    (profileId) => loadMyCreatorAccountSettings(client, profileId),
  );
  if (entry.kind === "not_ready") notFound();
  if (entry.kind === "retry") return <CreatorAccountsLoadFailure appearance={appearance}/>;
  return <CreatorAccountsEditor profileId={entry.profileId} initial={entry.accounts}
    appearance={appearance}/>;
}
