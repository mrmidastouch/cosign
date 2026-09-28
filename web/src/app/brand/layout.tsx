import type { ReactNode } from "react";
import { requireAccountSection } from "@/lib/supabase/require-account-section";

export default async function BrandSectionLayout({ children }: { children: ReactNode }) {
  await requireAccountSection("brand");
  return children;
}
