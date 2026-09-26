import type { Metadata } from "next";
import { notFound, redirect } from "next/navigation";
import { SupportQueue } from "@/components/staff/support-queue";
import { supportTicketsPreviewReady } from "@/lib/onboarding-preview-gate";
import { loadAppearance } from "@/lib/supabase/appearance";
import {
  listSupportTickets,
  SupportTicketError,
} from "@/lib/supabase/support-tickets";
import { createServerSupabaseClient } from "@/lib/supabase/server";

export const dynamic = "force-dynamic";
export const metadata: Metadata = { robots: { index: false, follow: false } };

export default async function SupportQueuePage() {
  if (!supportTicketsPreviewReady()) notFound();
  const client = await createServerSupabaseClient();
  const { data, error } = await client.auth.getUser();
  if (error || !data.user) redirect("/auth?next=%2Fstaff%2Fsupport");
  const appearance = await loadAppearance(client).catch(() => null) ?? "system";
  try {
    return <SupportQueue initial={await listSupportTickets(client, "open")} appearance={appearance}/>;
  } catch (cause) {
    if (cause instanceof SupportTicketError && cause.operation === "unavailable") notFound();
    return <SupportQueue initial={{
      items: [], hasMore: false, nextCursor: null,
    }} appearance={appearance} initialLoadError/>;
  }
}
