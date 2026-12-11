import { matchesWorkerSecret } from "./notification-delivery.mjs";

const stagingSupabaseHost = "uezrfdruqotvwzlzglqi.supabase.co";

function jsonResponse(status, body) {
  return new Response(JSON.stringify(body), {
    status,
    headers: {
      "Cache-Control": "no-store",
      "Content-Type": "application/json; charset=utf-8",
      "Referrer-Policy": "no-referrer",
      "X-Content-Type-Options": "nosniff",
    },
  });
}

export function isAnalyticsRetentionTargetAllowed({ backendEnvironment, supabaseURL }) {
  if (backendEnvironment !== "staging" || typeof supabaseURL !== "string") return false;
  try {
    const parsed = new URL(supabaseURL);
    return parsed.protocol === "https:" && !parsed.username && !parsed.password
      && !parsed.port && parsed.pathname === "/" && !parsed.search && !parsed.hash
      && parsed.hostname === stagingSupabaseHost;
  } catch {
    return false;
  }
}

/** Execute only the existing aggregate-free, service-role retention RPC. */
export async function handleProductAnalyticsRetentionRequest(
  request,
  {
    enabled,
    backendEnvironment,
    supabaseURL,
    serviceKey,
    workerSecret,
  },
  fetcher = fetch,
) {
  if (request.method !== "POST") return jsonResponse(405, { error: "method_not_allowed" });
  if (request.headers.has("origin")) return jsonResponse(403, { error: "forbidden" });

  const suppliedSecret = /^Bearer\s+(.+)$/i.exec(
    request.headers.get("authorization") ?? "",
  )?.[1] ?? "";
  if (!await matchesWorkerSecret(suppliedSecret, workerSecret ?? "")) {
    return jsonResponse(401, { error: "unauthorized" });
  }
  if (enabled !== true || !serviceKey
      || !isAnalyticsRetentionTargetAllowed({ backendEnvironment, supabaseURL })) {
    return jsonResponse(503, { error: "retention_not_configured" });
  }

  const headers = {
    apikey: serviceKey,
    "Content-Type": "application/json",
    "Content-Profile": "public",
    "Accept-Profile": "public",
  };
  if (!serviceKey.startsWith("sb_secret_")) headers.Authorization = `Bearer ${serviceKey}`;

  try {
    const response = await fetcher(
      `${new URL(supabaseURL).origin}/rest/v1/rpc/prune_product_analytics_events`,
      {
        method: "POST",
        headers,
        body: "{}",
        signal: AbortSignal.timeout(10_000),
      },
    );
    if (!response.ok) return jsonResponse(503, { error: "retention_unavailable" });
    // The RPC returns only a row count. Drain it without exposing analytics data.
    await response.arrayBuffer();
    return jsonResponse(200, { ok: true });
  } catch {
    return jsonResponse(503, { error: "retention_unavailable" });
  }
}
