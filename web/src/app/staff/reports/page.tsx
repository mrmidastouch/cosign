import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { CreatorSafetyReportsQueue } from "@/components/staff/creator-safety-reports-queue";
import { listCreatorSafetyReportsWithContent } from "@/lib/supabase/creator-safety-reports";
import { loadAppearance } from "@/lib/supabase/appearance";
import { createServerSupabaseClient } from "@/lib/supabase/server";
import { redirectToSignIn } from "@/lib/supabase/redirect-to-sign-in";

export const dynamic = "force-dynamic";
export const metadata: Metadata = { robots: { index: false, follow: false } };

export default async function CreatorSafetyReportsPage() {
  const client = await createServerSupabaseClient();
  const { data, error } = await client.auth.getUser();
  if (error || !data.user) return redirectToSignIn();
  const appearance = await loadAppearance(client).catch(() => null) ?? "system";

  try {
    const initial = await listCreatorSafetyReportsWithContent(client, "open");
    return <CreatorSafetyReportsQueue key={data.user.id.toLowerCase()} ownerId={data.user.id}
      initial={initial} appearance={appearance}/>;
  } catch {
    // The server RPC checks a provisioned staff capability. A preview switch
    // or knowledge of this route never grants staff access.
    notFound();
  }
}
