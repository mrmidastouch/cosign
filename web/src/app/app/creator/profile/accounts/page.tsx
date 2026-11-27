import type { Metadata } from "next";
import { notFound, redirect } from "next/navigation";
import { CreatorAccountsEditor, CreatorAccountsLoadFailure } from "@/components/profile/creator-accounts-editor";
import { creatorDeskPreviewReady, instagramConnectionPreviewReady, tiktokConnectionPreviewReady } from "@/lib/onboarding-preview-gate";
import { loadAppearance } from "@/lib/supabase/appearance";
import { getRequestAuthResponse } from "@/lib/supabase/request-scope";
import { createServerSupabaseClient } from "@/lib/supabase/server";
import { redirectToSignIn } from "@/lib/supabase/redirect-to-sign-in";
import { loadCreatorOnboardingResume } from "@/lib/supabase/onboarding-resume";
import { loadMyCreatorAccountSettings } from "@/lib/supabase/creator-profile-accounts";
import { resolveCreatorAccountSettingsEntry } from "@/lib/creator-account-settings-route";
import { parseTikTokConnectionCompletion } from "@/lib/tiktok-web-connection.mjs";
import { parseInstagramConnectionCompletion } from "@/lib/instagram-web-connection.mjs";

export const dynamic = "force-dynamic";
export const metadata: Metadata = { robots: { index: false, follow: false } };

type CreatorProfileAccountsPageProps = {
  searchParams: Promise<Record<string, string | string[] | undefined>>;
};

export default async function CreatorProfileAccountsPage({ searchParams }: CreatorProfileAccountsPageProps) {
  if (!creatorDeskPreviewReady()) notFound();
  const client = await createServerSupabaseClient();
  const { data: auth, error: authError } = await getRequestAuthResponse(client);
  if (authError || !auth.user) {
    await redirectToSignIn();
    notFound();
  }
  const appearance = await loadAppearance(client).catch(() => null) ?? "system";
  const query = await searchParams;
  const provider = typeof query.provider === "string" ? query.provider : null;
  const result = typeof query.result === "string" ? query.result : null;
  const tiktokResult = parseTikTokConnectionCompletion(provider, result);
  const instagramResult = parseInstagramConnectionCompletion(provider, result);
  const purpose = typeof query.purpose === "string" ? query.purpose : null;
  if (provider === "tiktok" && purpose === "performance" && tiktokResult) {
    redirect(`/app/creator/office/performance?performance_result=${encodeURIComponent(tiktokResult)}`);
  }
  const connectionResult = tiktokResult ? { provider: "tiktok" as const, result: tiktokResult }
    : instagramResult ? { provider: "instagram" as const, result: instagramResult } : null;
  let identityName: string | undefined;
  const entry = await resolveCreatorAccountSettingsEntry(
    async () => {
      const resume = await loadCreatorOnboardingResume(client);
      if (resume.kind === "creator_ready") identityName = resume.displayName;
      return resume;
    },
    (profileId) => loadMyCreatorAccountSettings(client, profileId),
  );
  if (entry.kind === "not_ready") notFound();
  if (entry.kind === "retry") return <CreatorAccountsLoadFailure appearance={appearance}/>;
  return <CreatorAccountsEditor key={auth.user.id} profileId={entry.profileId} initial={entry.accounts}
    appearance={appearance} ownerID={auth.user.id}
    identityName={identityName}
    canConnectTikTok={tiktokConnectionPreviewReady()}
    canConnectInstagram={instagramConnectionPreviewReady()}
    connectionResult={connectionResult}/>;
}
