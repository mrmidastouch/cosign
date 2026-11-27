import type { ReactNode } from "react";
import type { SupabaseClient } from "@supabase/supabase-js";
import { notFound } from "next/navigation";
import type { Database } from "@/lib/supabase/database.types";
import { readStaffSession, type StaffSession } from "@/lib/supabase/staff-session";
import { StaffSessionBoundary } from "./staff-session-boundary";

export async function StaffProtectedPage({ client, userId, appearance, children }: {
  client: SupabaseClient<Database>;
  userId: string;
  appearance: "light" | "dark" | "system";
  children: (session: StaffSession) => ReactNode;
}) {
  const session = await readStaffSession(client).catch(() => null);
  if (!session || session.userId !== userId) notFound();
  return <StaffSessionBoundary key={session.sessionId} session={session} appearance={appearance}>
    {children(session)}
  </StaffSessionBoundary>;
}
