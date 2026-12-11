async function matchesWorkerSecret(candidate, expected) {
  if (typeof candidate !== "string" || typeof expected !== "string" || expected.length < 32) return false;
  const encoder = new TextEncoder();
  const [leftDigest, rightDigest] = await Promise.all([
    crypto.subtle.digest("SHA-256", encoder.encode(candidate)),
    crypto.subtle.digest("SHA-256", encoder.encode(expected)),
  ]);
  const left = new Uint8Array(leftDigest), right = new Uint8Array(rightDigest);
  let difference = 0;
  for (let index = 0; index < left.length; index += 1) difference |= left[index] ^ right[index];
  return difference === 0;
}

const allowedSupabaseHostsByEnvironment = {
  staging: "uezrfdruqotvwzlzglqi.supabase.co",
  production: "hecmarjdbxnconcipnxp.supabase.co",
};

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

export function isDailyQuestReconciliationTargetAllowed({ backendEnvironment, supabaseURL }) {
  const expectedHost = typeof backendEnvironment === "string"
      && Object.hasOwn(allowedSupabaseHostsByEnvironment, backendEnvironment)
    ? allowedSupabaseHostsByEnvironment[backendEnvironment]
    : null;
  if (!expectedHost || typeof supabaseURL !== "string") return false;
  try {
    const parsed = new URL(supabaseURL);
    return parsed.protocol === "https:" && !parsed.username && !parsed.password
      && !parsed.port && parsed.pathname === "/" && !parsed.search && !parsed.hash
      && parsed.hostname === expectedHost;
  } catch {
    return false;
  }
}

/** Execute bounded, service-role daily quest recovery and report aggregate health. */
export async function handleDailyQuestReconciliationRequest(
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
      || !isDailyQuestReconciliationTargetAllowed({ backendEnvironment, supabaseURL })) {
    return jsonResponse(503, { error: "reconciliation_not_configured" });
  }

  const headers = {
    apikey: serviceKey,
    "Content-Type": "application/json",
    "Content-Profile": "public",
    "Accept-Profile": "public",
  };
  if (!serviceKey.startsWith("sb_secret_")) headers.Authorization = `Bearer ${serviceKey}`;

  try {
    const uncaptured = await fetcher(
      `${new URL(supabaseURL).origin}/rest/v1/rpc/reconcile_daily_quest_uncaptured`,
      { method: "POST", headers, body: "{}", signal: AbortSignal.timeout(10_000) },
    );
    if (!uncaptured.ok) return jsonResponse(503, { error: "reconciliation_unavailable" });
    const uncapturedCount = await uncaptured.json();
    if (!Number.isSafeInteger(uncapturedCount) || uncapturedCount < 0 || uncapturedCount > 100) {
      return jsonResponse(503, { error: "reconciliation_unavailable" });
    }
    const response = await fetcher(
      `${new URL(supabaseURL).origin}/rest/v1/rpc/reconcile_daily_quest_awards`,
      {
        method: "POST",
        headers,
        body: "{}",
        signal: AbortSignal.timeout(10_000),
      },
    );
    if (!response.ok) return jsonResponse(503, { error: "reconciliation_unavailable" });
    // Both recovery RPCs return only counts. Health reports aggregate queue counts.
    const awardCount = await response.json();
    if (!Number.isSafeInteger(awardCount) || awardCount < 0 || awardCount > 100) {
      return jsonResponse(503, { error: "reconciliation_unavailable" });
    }
    const health = await fetcher(`${new URL(supabaseURL).origin}/rest/v1/rpc/get_daily_quest_reconciliation_health`, {
      method: "POST", headers, body: "{}", signal: AbortSignal.timeout(10_000),
    });
    if (!health.ok) return jsonResponse(503, { error: "reconciliation_unavailable" });
    const counts = await health.json();
    if (!counts || [counts.due, counts.deferred, counts.review].some((value) => !Number.isSafeInteger(value) || value < 0)) {
      return jsonResponse(503, { error: "reconciliation_unavailable" });
    }
    if (counts.due || counts.deferred || counts.review) return jsonResponse(503, { error: "reconciliation_pending" });
    return jsonResponse(200, { ok: true });
  } catch {
    return jsonResponse(503, { error: "reconciliation_unavailable" });
  }
}
