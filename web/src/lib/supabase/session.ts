import type { Database } from "./database.types";
import { createServerClient } from "@supabase/ssr";
import { NextResponse, type NextRequest } from "next/server";
import { getSupabaseConfig } from "./config";
import { runSessionRefresh } from "./session-refresh-deadline";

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
    await supabase.auth.getClaims();
  });
  if (refreshed) return response;
  const unavailable = NextResponse.rewrite(new URL("/session-unavailable", request.url), { status: 503 });
  unavailable.headers.set("Cache-Control", "no-store");
  return unavailable;
}
