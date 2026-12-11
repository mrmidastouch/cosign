import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { SupportCenter } from "@/components/support/support-center";
import { supportTicketsPreviewReady } from "@/lib/onboarding-preview-gate";
import { loadAppearance } from "@/lib/supabase/appearance";
import { getMySupportTicket, SupportTicketError, listMySupportTickets } from "@/lib/supabase/support-tickets";
import { createServerSupabaseClient } from "@/lib/supabase/server";
import { redirectToSignIn } from "@/lib/supabase/redirect-to-sign-in";

export const dynamic = "force-dynamic";
export const metadata: Metadata = { robots: { index: false, follow: false } };

type PageProps = { searchParams: Promise<{
  mode?: string | string[];
  ticket?: string | string[];
}> };

export default async function SupportPage({ searchParams }: PageProps) {
  if (!supportTicketsPreviewReady()) notFound();
  const query = await searchParams;
  const mode = query.mode === "bug" ? "bugReport" : "contact";
  const selectedTicketID = mode === "contact" && typeof query.ticket === "string"
    && /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i.test(query.ticket)
    ? query.ticket.toLowerCase() : undefined;
  const client = await createServerSupabaseClient();
  const { data, error } = await client.auth.getUser();
  if (error || !data.user) return redirectToSignIn();
  const appearance = await loadAppearance(client).catch(() => null) ?? "system";
  const configuredVersion = process.env.NEXT_PUBLIC_COSIGN_BUILD_VERSION?.trim() ?? "";
  const clientVersion = configuredVersion.slice(0, 64) || "web";
  const empty = { items: [], hasMore: false, nextCursor: null };
  const initial = mode === "bugReport" ? empty : await listMySupportTickets(client).catch((cause) => {
    if (cause instanceof SupportTicketError && cause.operation === "unavailable") notFound();
    return null;
  });
  const listedTicket = initial?.items.find((ticket) => ticket.ticket_id === selectedTicketID);
  const linkedTicket = listedTicket ?? (selectedTicketID
    ? await getMySupportTicket(client, selectedTicketID).catch(() => undefined)
    : null);
  return <SupportCenter initial={initial ?? empty} clientVersion={clientVersion} userId={data.user.id}
    mode={mode} appearance={appearance} selectedTicketID={selectedTicketID} initialSelectedTicket={linkedTicket}
    initialLoadError={initial === null}/>;
}
