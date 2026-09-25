import type { Metadata } from "next";
import { notFound, redirect } from "next/navigation";
import { ConnectedAppearanceSettings } from "@/components/settings/appearance-settings";
import { appearanceSettingsPreviewReady } from "@/lib/onboarding-preview-gate";
import { createServerSupabaseClient } from "@/lib/supabase/server";

export const dynamic = "force-dynamic";
export const metadata: Metadata = { robots: { index: false, follow: false } };

export default async function AppearanceSettingsPage() {
  if (!appearanceSettingsPreviewReady()) notFound();
  const client = await createServerSupabaseClient();
  const { data, error } = await client.auth.getUser();
  if (error || !data.user) redirect("/auth");
  return <ConnectedAppearanceSettings />;
}
