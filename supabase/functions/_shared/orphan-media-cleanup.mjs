const stagingHost = "uezrfdruqotvwzlzglqi.supabase.co";
const allowedBuckets = new Set([
  "public-profile-media",
  "brand-public-media",
  "campaign-shop-media",
]);
const profileObjectPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.(jpg|jpeg|png|webp)$/i;
const shopObjectPattern = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}\/[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}\.(jpg|jpeg|png|webp)$/i;
const minimumAgeMs = 90 * 24 * 60 * 60 * 1000;

function readConfiguredKey(env, primary, legacy) {
  const value = typeof env?.[primary] === "string" ? env[primary].trim() : "";
  if (value) {
    try {
      const parsed = JSON.parse(value);
      if (parsed && typeof parsed === "object" && typeof parsed.default === "string") {
        return parsed.default.trim() || null;
      }
    } catch {
      return value;
    }
  }
  const fallback = typeof env?.[legacy] === "string" ? env[legacy].trim() : "";
  return fallback || null;
}

function targetAllowed(environment, rawURL) {
  let parsed;
  try {
    parsed = new URL(rawURL ?? "");
  } catch {
    return false;
  }
  if (parsed.username || parsed.password || parsed.pathname !== "/"
      || parsed.search || parsed.hash) return false;
  if (environment === "staging") {
    return parsed.protocol === "https:" && !parsed.port && parsed.hostname === stagingHost;
  }
  return environment === "development"
    && parsed.protocol === "http:"
    && parsed.port === "54321"
    && ["localhost", "127.0.0.1", "[::1]"].includes(parsed.hostname);
}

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

async function matchesWorkerSecret(candidate, expected) {
  if (typeof candidate !== "string" || typeof expected !== "string"
      || expected.length < 32 || candidate.length !== expected.length) return false;
  const encoder = new TextEncoder();
  const [candidateHash, expectedHash] = await Promise.all([
    crypto.subtle.digest("SHA-256", encoder.encode(candidate)),
    crypto.subtle.digest("SHA-256", encoder.encode(expected)),
  ]);
  const left = new Uint8Array(candidateHash);
  const right = new Uint8Array(expectedHash);
  let difference = 0;
  for (let index = 0; index < left.length; index += 1) difference |= left[index] ^ right[index];
  return difference === 0;
}

function validCandidate(candidate, now) {
  if (!candidate || typeof candidate !== "object" || Array.isArray(candidate)
      || !allowedBuckets.has(candidate.bucket_id)
      || typeof candidate.object_name !== "string"
      || !(candidate.bucket_id === "campaign-shop-media"
        ? shopObjectPattern.test(candidate.object_name)
        : profileObjectPattern.test(candidate.object_name))) return false;
  const createdAt = Date.parse(candidate.created_at);
  return Number.isFinite(createdAt) && createdAt < now - minimumAgeMs;
}

async function callRPC({ supabaseURL, serviceKey, fetcher }, functionName, parameters) {
  const headers = {
    apikey: serviceKey,
    "Content-Type": "application/json",
    "Content-Profile": "public",
    "Accept-Profile": "public",
  };
  if (!serviceKey.startsWith("sb_secret_")) headers.Authorization = `Bearer ${serviceKey}`;
  const response = await fetcher(`${supabaseURL}/rest/v1/rpc/${functionName}`, {
    method: "POST",
    headers,
    body: JSON.stringify(parameters),
    signal: AbortSignal.timeout(10_000),
  });
  if (!response.ok) throw new Error("cleanup_backend_unavailable");
  return await response.json();
}

async function removeObject({ supabaseURL, serviceKey, fetcher }, bucket, objectName) {
  const encodedName = objectName.split("/").map(encodeURIComponent).join("/");
  const headers = { apikey: serviceKey };
  if (!serviceKey.startsWith("sb_secret_")) headers.Authorization = `Bearer ${serviceKey}`;
  const response = await fetcher(
    `${supabaseURL}/storage/v1/object/${encodeURIComponent(bucket)}/${encodedName}`,
    {
      method: "DELETE",
      headers,
      signal: AbortSignal.timeout(15_000),
    },
  );
  return response.ok || response.status === 404;
}

export function createOrphanMediaCleanupHandler({ env, fetcher = fetch, now = () => Date.now() }) {
  const enabled = env?.COSIGN_ORPHAN_MEDIA_CLEANUP_ENABLED?.trim().toLowerCase() === "true";
  const backendEnvironment = env?.COSIGN_BACKEND_ENV?.trim().toLowerCase();
  const supabaseURL = typeof env?.SUPABASE_URL === "string" ? env.SUPABASE_URL.trim().replace(/\/$/, "") : "";
  const serviceKey = readConfiguredKey(env, "SUPABASE_SECRET_KEYS", "SUPABASE_SERVICE_ROLE_KEY");
  const workerSecret = env?.COSIGN_ORPHAN_MEDIA_CLEANUP_WORKER_SECRET?.trim() ?? "";
  const configured = enabled && targetAllowed(backendEnvironment, supabaseURL)
    && Boolean(serviceKey) && workerSecret.length >= 32;

  return async function handle(request) {
    if (request.method !== "POST") return jsonResponse(405, { error: "method_not_allowed" });
    if (request.headers.has("origin")) return jsonResponse(403, { error: "forbidden" });
    const authorization = request.headers.get("authorization") ?? "";
    const suppliedSecret = /^Bearer\s+(.+)$/i.exec(authorization)?.[1] ?? "";
    if (!await matchesWorkerSecret(suppliedSecret, workerSecret)) {
      return jsonResponse(401, { error: "unauthorized" });
    }
    if (!configured) return jsonResponse(503, { error: "cleanup_not_configured" });

    const rawBody = await request.text().catch(() => "");
    if (rawBody.length > 1024) return jsonResponse(400, { error: "invalid_request" });
    let body = {};
    if (rawBody.trim()) {
      try {
        body = JSON.parse(rawBody);
      } catch {
        return jsonResponse(400, { error: "invalid_request" });
      }
    }
    if (!body || typeof body !== "object" || Array.isArray(body)
        || Object.keys(body).some((key) => key !== "batch_size")
        || body.batch_size !== undefined
          && (!Number.isInteger(body.batch_size) || body.batch_size < 1 || body.batch_size > 50)) {
      return jsonResponse(400, { error: "invalid_request" });
    }

    const batchSize = body.batch_size ?? 25;
    const claimToken = crypto.randomUUID();
    let candidates;
    try {
      candidates = await callRPC(
        { supabaseURL, serviceKey, fetcher },
        "claim_stale_orphan_media_objects",
        { p_limit: batchSize, p_claim_token: claimToken },
      );
    } catch {
      return jsonResponse(503, { error: "cleanup_unavailable" });
    }
    if (!Array.isArray(candidates) || candidates.length > batchSize) {
      return jsonResponse(503, { error: "cleanup_unavailable" });
    }

    const summary = { claimed: candidates.length, removed: 0, skipped: 0, failed: 0 };
    for (const candidate of candidates) {
      let removed = false;
      try {
        if (!validCandidate(candidate, now())) {
          summary.skipped += 1;
        } else {
          const stillOrphaned = await callRPC(
            { supabaseURL, serviceKey, fetcher },
            "is_claimed_stale_orphan_media_object",
            {
              p_bucket_id: candidate.bucket_id,
              p_object_name: candidate.object_name,
              p_claim_token: claimToken,
            },
          );
          if (stillOrphaned !== true) {
            summary.skipped += 1;
          } else {
            removed = await removeObject(
              { supabaseURL, serviceKey, fetcher },
              candidate.bucket_id,
              candidate.object_name,
            );
            if (removed) summary.removed += 1;
            else summary.failed += 1;
          }
        }
      } catch {
        summary.failed += 1;
      }

      try {
        await callRPC(
          { supabaseURL, serviceKey, fetcher },
          "finish_stale_orphan_media_object",
          {
            p_bucket_id: candidate.bucket_id,
            p_object_name: candidate.object_name,
            p_claim_token: claimToken,
            p_removed: removed,
          },
        );
      } catch {
        // The five-minute lease safely makes an interrupted cleanup retryable.
        if (removed) summary.failed += 1;
      }
    }
    return jsonResponse(200, summary);
  };
}

export const orphanMediaCleanupInternals = {
  minimumAgeMs,
  targetAllowed,
  validCandidate,
};
