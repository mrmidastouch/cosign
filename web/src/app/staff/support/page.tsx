import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { SupportQueue } from "@/components/staff/support-queue";
import { supportTicketsPreviewReady } from "@/lib/onboarding-preview-gate";
import { loadAppearance } from "@/lib/supabase/appearance";
import {
  listSupportTickets,
  SupportTicketError,
} from "@/lib/supabase/support-tickets";
import { createServerSupabaseClient } from "@/lib/supabase/server";
import { redirectToSignIn } from "@/lib/supabase/redirect-to-sign-in";

export const dynamic = "force-dynamic";
export const metadata: Metadata = { robots: { index: false, follow: false } };

export default async function SupportQueuePage() {
  if (!supportTicketsPreviewReady()) notFound();
  const client = await createServerSupabaseClient();
  const { data, error } = await client.auth.getUser();
  const userId = data.user?.id;
  if (error || !userId) return redirectToSignIn();
  const appearance = await loadAppearance(client).catch(() => null) ?? "system";
  try {
    return <SupportQueue key={userId.toLowerCase()} initial={await listSupportTickets(client, "open")}
      appearance={appearance} userId={userId}/>;
  } catch (cause) {
    if (cause instanceof SupportTicketError && cause.operation === "unavailable") notFound();
    return <SupportQueue key={userId.toLowerCase()} initial={{
      items: [], hasMore: false, nextCursor: null,
    }} appearance={appearance} userId={userId} initialLoadError/>;
  }
}
