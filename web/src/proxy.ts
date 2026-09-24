import type { NextRequest } from "next/server";
import { refreshSupabaseSession } from "@/lib/supabase/session";

export async function proxy(request: NextRequest) {
  return refreshSupabaseSession(request);
}

export const config = {
  matcher: ["/auth/:path*", "/creator/:path*", "/brand/:path*"],
};
