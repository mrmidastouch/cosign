import type { NextRequest } from "next/server";
import { NextResponse } from "next/server";
import { refreshSupabaseSession } from "@/lib/supabase/session";
import {
  appearanceSettingsPreviewReady, brandCampaignPreviewReady, brandCreatorDiscoveryPreviewReady,
  emailSignInReady, onboardingPreviewReady,
} from "@/lib/onboarding-preview-gate";
import { isAuthenticatedReturnPath } from "@/lib/supabase/email-auth-routing.mjs";

export async function proxy(request: NextRequest) {
  // Native TikTok callback fallback is public and never reads a Cosign session.
  if (request.nextUrl.pathname === "/auth/tiktok/callback") return NextResponse.next();
  const supabasePublicConfigIsMissing =
    !process.env.NEXT_PUBLIC_SUPABASE_URL
    && !process.env.NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY
    && !process.env.NEXT_PUBLIC_COSIGN_BACKEND_ENV;
  if (process.env.NODE_ENV === "development"
      && supabasePublicConfigIsMissing
      && isAuthenticatedReturnPath(request.nextUrl.pathname)) {
    return NextResponse.redirect(new URL("/auth", request.url));
  }

  if (isAuthenticatedReturnPath(request.nextUrl.pathname)) {
    request.headers.set(
      "x-cosign-auth-return-to",
      `${request.nextUrl.pathname}${request.nextUrl.search}`,
    );
  }
  if (request.nextUrl.pathname.startsWith("/settings/appearance")
      && !appearanceSettingsPreviewReady()) {
    return NextResponse.next({ request });
  }
  if (request.nextUrl.pathname.startsWith("/onboarding") && !onboardingPreviewReady()) {
    return NextResponse.next({ request });
  }
  if (request.nextUrl.pathname === "/auth" && !emailSignInReady()) {
    return NextResponse.next({ request });
  }
  if (request.nextUrl.pathname.startsWith("/brand/campaigns")
      && !brandCampaignPreviewReady()) {
    return NextResponse.next({ request });
  }
  if (request.nextUrl.pathname.startsWith("/brand/creators")
      && !brandCreatorDiscoveryPreviewReady()) {
    return NextResponse.next({ request });
  }
  return refreshSupabaseSession(request);
}

export const config = {
  matcher: [
    "/auth/:path*", "/app", "/app/:path*", "/board/:path*", "/brand/:path*", "/creator/:path*",
    "/deals/:path*", "/agreements/:path*", "/notifications/:path*", "/onboarding/:path*",
    "/settings/:path*", "/staff/:path*",
  ],
};
