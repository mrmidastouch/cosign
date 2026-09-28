import type { ReactNode } from "react";
import { requireAccountSection } from "@/lib/supabase/require-account-section";

export default async function CreatorBoardLayout({ children }: { children: ReactNode }) {
  await requireAccountSection("creator");
  return children;
}
