import type { Database } from "../../../lib/supabase/database.types";
import { createServerClient } from "@supabase/ssr";
import { type NextRequest, NextResponse } from "next/server";
import { getSupabaseConfig } from "../../../lib/supabase/config";
import { getSiteOrigin } from "../../../lib/site-origin";
import { resolveEmailAuthReturnTo } from "@/lib/supabase/email-auth";
import {
  emailAuthCallbackFailurePath, isSupportSignupReturnPath, resolveEmailSignupReturnTo,
  resolvePasswordRecoveryReturnTo,
} from "@/lib/supabase/email-auth-routing.mjs";
import {
  buildSocialAuthFailureRedirect, resolveSocialAuthOrigin,
} from "@/lib/supabase/social-auth";
import {
  emailSignupReady, passwordRecoveryReady, socialAuthReady,
  supportTicketsPreviewReady,
} from "@/lib/onboarding-preview-gate";

const privateHeaders = { "Cache-Control": "private, no-store" };

function callbackFailureResponse(
  flow: string | null,
  returnTo: string | null | undefined,
  callbackOrigin: string,
) {
  const destination = flow === "oauth"
    ? new URL(buildSocialAuthFailureRedirect(callbackOrigin, returnTo ?? "/app"))
    : new URL(emailAuthCallbackFailurePath(flow, returnTo), callbackOrigin);
  const response = NextResponse.redirect(destination, 303);
  response.headers.set("Cache-Control", "private, no-store");
  return response;
}

// Handles PKCE auth codes only. The email template and redirect allowlist
// still need project configuration before a public signup flow can use it.
export async function GET(request: NextRequest) {
  let callbackOrigin: string;
  try {
    // Keep the callback, PKCE verifier, and session cookies on the same
    // browser origin. In development this permits only the two local aliases
    // on the configured port; hosted callbacks must match the fixed origin.
    // Next's dev request URL can normalize loopback aliases to its configured
    // hostname, so retain the incoming host (then validate it against the
    // configured origin below) for the PKCE/browser storage origin.
    const requestHost = request.headers.get("x-forwarded-host") ?? request.headers.get("host");
    const forwardedProtocol = request.headers.get("x-forwarded-proto")?.split(",")[0]?.trim();
    const requestProtocol = forwardedProtocol
      ? `${forwardedProtocol.replace(/:$/, "")}:`
      : request.nextUrl.protocol;
    const requestOrigin = requestHost
      ? `${requestProtocol}//${requestHost}`
      : request.nextUrl.origin;
    callbackOrigin = resolveSocialAuthOrigin(
      getSiteOrigin(), requestOrigin,
      process.env.NEXT_PUBLIC_COSIGN_BACKEND_ENV,
    );
  } catch {
    return NextResponse.json(
      { error: "invalid_auth_callback_origin" },
      { status: 400, headers: privateHeaders },
    );
  }
  const flow = request.nextUrl.searchParams.get("flow");
  if (flow !== null && flow !== "recovery" && flow !== "oauth") {
    return NextResponse.json(
      { error: "invalid_auth_callback" },
      { status: 400, headers: privateHeaders },
    );
  }
  const provider = request.nextUrl.searchParams.get("provider");
  const referralCode = request.nextUrl.searchParams.get("ref");
  const safeReferralCode = flow === "oauth" && referralCode && /^[A-Z0-9]{10}$/i.test(referralCode)
    ? referralCode.toUpperCase() : null;
  const providerReturnedError = ["error", "error_code", "error_description"]
    .some((name) => request.nextUrl.searchParams.has(name));
  // Provider denials and expired/cancelled OAuth handoffs are browser-facing
  // outcomes. Resolve them before checking the current launch flag so a
  // provider being disabled during an in-flight sign-in still returns the
  // user to the sign-in screen instead of exposing a JSON 404.
  if (flow === "oauth" && providerReturnedError) {
    return callbackFailureResponse(flow, request.nextUrl.searchParams.get("next"), callbackOrigin);
  }
  const isSocialFlow = flow === "oauth"
    && (provider === "apple" || provider === "google")
    && socialAuthReady(provider);
  const callbackReady = flow === "oauth" ? isSocialFlow
    : flow === "recovery" ? passwordRecoveryReady()
      : emailSignupReady();
  if (!callbackReady) {
    if (flow === "oauth" && (provider === "apple" || provider === "google")) {
      return callbackFailureResponse(flow, request.nextUrl.searchParams.get("next"), callbackOrigin);
    }
    return NextResponse.json(
      { error: "auth_callback_unavailable" },
      { status: 404, headers: privateHeaders },
    );
  }
  const code = request.nextUrl.searchParams.get("code");
  if (!code || code.length > 512) {
    return callbackFailureResponse(flow, request.nextUrl.searchParams.get("next"), callbackOrigin);
  }

  const returnTo = request.nextUrl.searchParams.get("next");
  const safeReturnTo = flow === "recovery" ? resolvePasswordRecoveryReturnTo(returnTo)
    : flow === "oauth" ? resolveEmailAuthReturnTo(returnTo ?? undefined, "/app")
      : resolveEmailSignupReturnTo(returnTo);
  const destination = flow === "recovery"
    ? "/auth/recovery/new-password"
    : isSupportSignupReturnPath(safeReturnTo) && !supportTicketsPreviewReady()
      ? flow === "oauth" ? "/app" : "/onboarding"
      : safeReturnTo;
  const target = new URL(destination, callbackOrigin);
  if (flow === "recovery" && safeReturnTo !== "/app") target.searchParams.set("next", safeReturnTo);
  const response = NextResponse.redirect(target, 303);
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
    if (!error) {
      if (safeReferralCode) {
        // Referral capture is best-effort for OAuth because authentication
        // must never fail just because the optional referral RPC is offline.
        // The server function enforces new, verified accounts and immutable
        // one-time attribution before it records anything.
        try {
          const referralRpc = supabase.rpc as unknown as (
            name: string, args: Record<string, string>,
          ) => Promise<unknown>;
          await referralRpc("attribute_referral_from_signup", { p_code: safeReferralCode });
        } catch {
          // Authentication remains successful if referral bookkeeping is unavailable.
        }
      }
      return response;
    }
  } catch {
    // Network and Auth failures use the same safe, user-facing recovery path.
  }
  return callbackFailureResponse(flow, returnTo, callbackOrigin);
}
