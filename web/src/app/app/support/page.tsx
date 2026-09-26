import type { Metadata } from "next";
import { notFound, redirect } from "next/navigation";
import { SupportCenter } from "@/components/support/support-center";
import { supportTicketsPreviewReady } from "@/lib/onboarding-preview-gate";
import { loadAppearance } from "@/lib/supabase/appearance";
import { SupportTicketError, listMySupportTickets } from "@/lib/supabase/support-tickets";
import { createServerSupabaseClient } from "@/lib/supabase/server";

export const dynamic = "force-dynamic";
export const metadata: Metadata = { robots: { index: false, follow: false } };

type PageProps = { searchParams: Promise<{ mode?: string | string[] }> };

export default async function SupportPage({ searchParams }: PageProps) {
  if (!supportTicketsPreviewReady()) notFound();
  const mode = (await searchParams).mode === "bug" ? "bugReport" : "contact";
  const client = await createServerSupabaseClient();
  const { data, error } = await client.auth.getUser();
  if (error || !data.user) redirect(mode === "bugReport"
    ? "/auth?next=%2Fapp%2Fsupport%3Fmode%3Dbug" : "/auth?next=%2Fapp%2Fsupport");
  const appearance = await loadAppearance(client).catch(() => null) ?? "system";
  const configuredVersion = process.env.NEXT_PUBLIC_COSIGN_BUILD_VERSION?.trim() ?? "";
  const clientVersion = configuredVersion.slice(0, 64) || "web preview";
  try {
    const initial = mode === "bugReport"
      ? { items: [], hasMore: false, nextCursor: null }
      : await listMySupportTickets(client);
    return <SupportCenter initial={initial} clientVersion={clientVersion} mode={mode} appearance={appearance}/>;
  } catch (cause) {
    const unavailable = cause instanceof SupportTicketError
      && cause.operation === "unavailable";
    if (unavailable) notFound();
    return <SupportCenter initial={{
      items: [], hasMore: false, nextCursor: null,
    }} clientVersion={clientVersion} mode={mode} appearance={appearance} initialLoadError/>;
  }
}
