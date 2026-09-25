import type { Metadata } from "next";
import { notFound, redirect } from "next/navigation";
import { CreatorSafetyReportsQueue } from "@/components/staff/creator-safety-reports-queue";
import { listCreatorSafetyReports } from "@/lib/supabase/creator-safety-reports";
import { createServerSupabaseClient } from "@/lib/supabase/server";

export const dynamic = "force-dynamic";
export const metadata: Metadata = { robots: { index: false, follow: false } };

export default async function CreatorSafetyReportsPage() {
  const client = await createServerSupabaseClient();
  const { data, error } = await client.auth.getUser();
  if (error || !data.user) redirect("/auth");

  try {
    const initial = await listCreatorSafetyReports(client, "open");
    return <CreatorSafetyReportsQueue initial={initial}/>;
  } catch {
    // The server RPC checks a provisioned staff capability. A preview switch
    // or knowledge of this route never grants staff access.
    notFound();
  }
}
