import type { NextRequest } from "next/server";
import { NextResponse } from "next/server";
import { refreshSupabaseSession } from "@/lib/supabase/session";
import { onboardingPreviewReady } from "@/lib/onboarding-preview-gate";

export async function proxy(request: NextRequest) {
  if (request.nextUrl.pathname.startsWith("/onboarding") && !onboardingPreviewReady()) {
    return NextResponse.next();
  }
  return refreshSupabaseSession(request);
}

export const config = {
  matcher: ["/auth/:path*", "/creator/:path*", "/brand/:path*", "/onboarding/:path*"],
};
