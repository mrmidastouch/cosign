import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { ConnectedAppearanceSettings } from "@/components/settings/appearance-settings";
import { appearanceSettingsBackHref } from "@/lib/appearance-settings-route";
import { appearanceSettingsPreviewReady } from "@/lib/onboarding-preview-gate";
import { loadAppearance, type Appearance } from "@/lib/supabase/appearance";
import { createServerSupabaseClient } from "@/lib/supabase/server";
import { redirectToSignIn } from "@/lib/supabase/redirect-to-sign-in";
import { getRequestAuthResponse } from "@/lib/supabase/request-scope";

export const dynamic = "force-dynamic";
export const metadata: Metadata = { robots: { index: false, follow: false } };

type SearchParams = Promise<{ role?: string; workspace?: string; from?: string }>;

export default async function AppearanceSettingsPage({
  searchParams,
}: { searchParams: SearchParams }) {
  if (!appearanceSettingsPreviewReady()) notFound();
  const client = await createServerSupabaseClient();
  const { data, error } = await getRequestAuthResponse(client);
  if (error || !data.user) await redirectToSignIn();

  let initialAppearance: Appearance | null = null;
  try {
    initialAppearance = await loadAppearance(client);
  } catch { /* The browser rechecks the preference after matching the authenticated owner. */ }

  const { role, workspace, from } = await searchParams;
  return <ConnectedAppearanceSettings
    initialAppearance={initialAppearance}
    expectedUserId={data.user!.id}
    backHref={appearanceSettingsBackHref(role, workspace, from)}
  />;
}
