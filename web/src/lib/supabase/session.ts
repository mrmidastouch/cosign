import type { Database } from "./database.types";
import { createServerClient } from "@supabase/ssr";
import { NextResponse, type NextRequest } from "next/server";
import { getSupabaseConfig } from "./config";
import { runSessionRefresh, sessionRefreshUnavailable } from "./session-refresh-deadline";
import { sessionUnavailableHtml } from "./session-unavailable";

export async function refreshSupabaseSession(request: NextRequest) {
  const { url, publishableKey } = getSupabaseConfig();
  let response = NextResponse.next({ request });

  const refreshed = await runSessionRefresh(async (isCurrent) => {
    const supabase = createServerClient<Database>(url, publishableKey, {
      cookies: {
        getAll() {
          return request.cookies.getAll();
        },
        setAll(cookiesToSet, headers) {
          if (!isCurrent()) return;
          cookiesToSet.forEach(({ name, value }) => request.cookies.set(name, value));
          response = NextResponse.next({ request });
          cookiesToSet.forEach(({ name, value, options }) =>
            response.cookies.set(name, value, options),
          );
          if (headers) {
            Object.entries(headers).forEach(([name, value]) => response.headers.set(name, value));
          }
        },
      },
    });

    // Verify the token and refresh it before any Server Component reads cookies.
    const { error } = await supabase.auth.getClaims();
    if (sessionRefreshUnavailable(error)) throw new Error("Session refresh unavailable");
  });
  if (refreshed) return response;
  return new NextResponse(sessionUnavailableHtml(), {
    status: 503,
    headers: {
      "Content-Type": "text/html; charset=utf-8",
      "Cache-Control": "no-store",
      "Content-Security-Policy": "default-src 'none'; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'",
    },
  });
}
