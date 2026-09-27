import type { Database } from "../../../lib/supabase/database.types";
import { createServerClient } from "@supabase/ssr";
import { type NextRequest, NextResponse } from "next/server";
import { getSupabaseConfig } from "../../../lib/supabase/config";
import { getSiteOrigin } from "../../../lib/site-origin";
import { resolveEmailAuthReturnTo } from "@/lib/supabase/email-auth";
import { emailAuthCallbackFailurePath } from "@/lib/supabase/email-auth-routing.mjs";
import { buildSocialAuthFailureRedirect } from "@/lib/supabase/social-auth";
import {
  emailAuthPreviewReady, passwordRecoveryPreviewReady, socialAuthPreviewReady,
  supportTicketsPreviewReady,
} from "@/lib/onboarding-preview-gate";

const privateHeaders = { "Cache-Control": "private, no-store" };

function callbackFailureResponse(flow: string | null, returnTo?: string | null) {
  const destination = flow === "oauth"
    ? new URL(buildSocialAuthFailureRedirect(getSiteOrigin(), returnTo ?? "/app"))
    : new URL(emailAuthCallbackFailurePath(flow), getSiteOrigin());
  const response = NextResponse.redirect(destination, 303);
  response.headers.set("Cache-Control", "private, no-store");
  return response;
}

// Handles PKCE auth codes only. The email template and redirect allowlist
// still need project configuration before a public signup flow can use it.
export async function GET(request: NextRequest) {
  const flow = request.nextUrl.searchParams.get("flow");
  const provider = request.nextUrl.searchParams.get("provider");
  const isSocialFlow = flow === "oauth"
    && (provider === "apple" || provider === "google")
    && socialAuthPreviewReady(provider);
  if (flow === "oauth" ? !isSocialFlow : !emailAuthPreviewReady()) {
    return NextResponse.json(
      { error: "auth_callback_unavailable" },
      { status: 404, headers: privateHeaders },
    );
  }
  if (flow !== null && flow !== "recovery" && flow !== "oauth") {
    return NextResponse.json(
      { error: "invalid_auth_callback" },
      { status: 400, headers: privateHeaders },
    );
  }
  if (flow === "recovery" && !passwordRecoveryPreviewReady()) {
    return NextResponse.json(
      { error: "recovery_unavailable" },
      { status: 404, headers: privateHeaders },
    );
  }
  const code = request.nextUrl.searchParams.get("code");
  const providerReturnedError = ["error", "error_code", "error_description"]
    .some((name) => request.nextUrl.searchParams.has(name));
  if (flow === "oauth" && providerReturnedError) {
    return callbackFailureResponse(flow, request.nextUrl.searchParams.get("next"));
  }
  if (!code || code.length > 512) {
    return callbackFailureResponse(flow, request.nextUrl.searchParams.get("next"));
  }

  const returnTo = request.nextUrl.searchParams.get("next");
  const safeReturnTo = resolveEmailAuthReturnTo(returnTo ?? undefined);
  const destination = flow === "recovery"
    ? "/auth/recovery/new-password"
    : flow === "oauth"
      ? safeReturnTo
    : safeReturnTo !== "/onboarding" && supportTicketsPreviewReady()
      ? safeReturnTo : "/onboarding";
  const response = NextResponse.redirect(new URL(destination, getSiteOrigin()), 303);
  response.headers.set("Cache-Control", "private, no-store");
  const { url, publishableKey } = getSupabaseConfig();
  const supabase = createServerClient<Database>(url, publishableKey, {
    cookies: {
      getAll() {
        return request.cookies.getAll();
      },
      setAll(cookiesToSet, headers) {
        cookiesToSet.forEach(({ name, value, options }) =>
          response.cookies.set(name, value, options),
        );
        if (headers) {
          Object.entries(headers).forEach(([name, value]) =>
            response.headers.set(name, value),
          );
        }
      },
    },
  });

  const flowId = request.nextUrl.searchParams.get("sb_flow_id");
  try {
    const { error } = await supabase.auth.exchangeCodeForSession(
      code,
      flowId ? { flowId } : undefined,
    );
    if (!error) return response;
  } catch {
    // Network and Auth failures use the same safe, user-facing recovery path.
  }
  return callbackFailureResponse(flow, returnTo);
}
