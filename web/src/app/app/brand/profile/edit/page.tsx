import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { BrandProfileEditor, ProfileEditorLoadFailure } from "@/components/profile/profile-editor";
import { appearanceSettingsPreviewReady, brandBillingPreviewReady, brandDeskPreviewReady, passwordRecoveryPreviewReady, supportTicketsPreviewReady } from "@/lib/onboarding-preview-gate";
import { createProfileMediaPreviewUrl } from "@/lib/supabase/profile-media";
import { createServerSupabaseClient } from "@/lib/supabase/server";
import { redirectToSignIn } from "@/lib/supabase/redirect-to-sign-in";
import { loadBrandOnboardingResume } from "@/lib/supabase/onboarding-resume";
import { loadMyBrandProfileForEdit } from "@/lib/supabase/profile-editor";
import { loadAppearance } from "@/lib/supabase/appearance";
import { profileEditorRetryPath } from "@/lib/profile-editor-route";
import { getOptionalSiteOrigin } from "@/lib/site-origin";

export const dynamic = "force-dynamic";
export const metadata: Metadata = { robots: { index: false, follow: false } };

type PageProps = { searchParams: Promise<{ workspace?: string }> };
const uuid = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;

export default async function BrandProfileEditPage({ searchParams }: PageProps) {
  if (!brandDeskPreviewReady()) notFound();
  const client = await createServerSupabaseClient();
  const { data: auth, error: authError } = await client.auth.getUser();
  if (authError || !auth.user) await redirectToSignIn();
  let recoverySiteOrigin: string | null = null;
  try { recoverySiteOrigin = getOptionalSiteOrigin(); } catch { /* Keep the recovery action unavailable for invalid origins. */ }
  const recoveryReady = passwordRecoveryPreviewReady() && recoverySiteOrigin !== null;
  const appearance = await loadAppearance(client).catch(() => null) ?? "system";
  const { workspace } = await searchParams;
  if (workspace && !uuid.test(workspace)) notFound();

  const resume = await loadBrandOnboardingResume(client, workspace).catch((error: unknown) => {
    if (error instanceof Error && error.message === "Brand workspace is unavailable.") notFound();
    return null;
  });
  if (!resume) {
    return <ProfileEditorLoadFailure role="brand" backHref="/app/brand/desk"
      retryHref={profileEditorRetryPath("brand", workspace)} appearance={appearance}/>;
  }
  if (resume.kind === "choose_brand_workspace") {
    return <main className="desk-workspace-chooser">
      <p className="role-desk__eyebrow">Brand settings</p>
      <h1>Choose a Brand workspace</h1>
      <p>Select the profile you want to edit.</p>
      <ul>{resume.workspaces.map((option) => <li key={option.workspaceId}>
        <a href={`/app/brand/profile/edit?workspace=${encodeURIComponent(option.workspaceId)}`}>
          <strong>{option.brandName}</strong><span>@{option.handle}</span>
        </a>
      </li>)}</ul>
    </main>;
  }
  if (resume.kind !== "brand_ready") notFound();

  try {
    const profile = await loadMyBrandProfileForEdit(client, resume.profileId);
    const avatarUrl = profile.avatar_path
      ? await createProfileMediaPreviewUrl(client, profile.avatar_path).catch(() => null)
      : null;
    return <BrandProfileEditor initial={profile} initialAvatarUrl={avatarUrl}
      workspaceId={resume.workspaceId} appearance={appearance}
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
      appearance={appearance}/>;
  }
}
