import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { ConnectedAppearanceSettings } from "@/components/settings/appearance-settings";
import { appearanceSettingsBackHref } from "@/lib/appearance-settings-route";
import { appearanceSettingsPreviewReady } from "@/lib/onboarding-preview-gate";
import { loadAppearance, type Appearance } from "@/lib/supabase/appearance";
import { createServerSupabaseClient } from "@/lib/supabase/server";
import { redirectToSignIn } from "@/lib/supabase/redirect-to-sign-in";

export const dynamic = "force-dynamic";
export const metadata: Metadata = { robots: { index: false, follow: false } };

type SearchParams = Promise<{ role?: string; workspace?: string; from?: string }>;

export default async function AppearanceSettingsPage({
  searchParams,
}: { searchParams: SearchParams }) {
  if (!appearanceSettingsPreviewReady()) notFound();
  const client = await createServerSupabaseClient();
  const { data, error } = await client.auth.getUser();
  if (error || !data.user) await redirectToSignIn();

  let initialAppearance: Appearance | null = null;
  let initialLoadError = false;
  try {
    initialAppearance = await loadAppearance(client);
  } catch {
    initialLoadError = true;
  }

  const { role, workspace, from } = await searchParams;
  return <ConnectedAppearanceSettings
    initialAppearance={initialAppearance}
    initialLoadError={initialLoadError}
    backHref={appearanceSettingsBackHref(role, workspace, from)}
  />;
}
