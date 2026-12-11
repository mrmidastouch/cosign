const stagingHost = "uezrfdruqotvwzlzglqi.supabase.co";
const privateBucket = "private-support-attachments";
const objectPattern = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}\/[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}\.jpg$/i;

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
      || candidate.bucket_id !== privateBucket
      || typeof candidate.attachment_id !== "string"
      || !/^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i.test(candidate.attachment_id)
      || typeof candidate.object_name !== "string"
      || !objectPattern.test(candidate.object_name)) return false;
  const expiresAt = Date.parse(candidate.expires_at);
  return Number.isFinite(expiresAt) && expiresAt <= now;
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
  if (!response.ok) throw new Error("support_attachment_cleanup_backend_unavailable");
  return await response.json();
}

async function removeObject({ supabaseURL, serviceKey, fetcher }, bucket, objectName) {
  const encodedName = objectName.split("/").map(encodeURIComponent).join("/");
  const headers = { apikey: serviceKey };
  if (!serviceKey.startsWith("sb_secret_")) headers.Authorization = `Bearer ${serviceKey}`;
  const response = await fetcher(
    `${supabaseURL}/storage/v1/object/${encodeURIComponent(bucket)}/${encodedName}`,
    { method: "DELETE", headers, signal: AbortSignal.timeout(15_000) },
  );
  return response.ok || response.status === 404;
}

export function createSupportAttachmentCleanupHandler({
  env,
  fetcher = fetch,
  now = () => Date.now(),
}) {
  const enabled = env?.COSIGN_SUPPORT_ATTACHMENT_CLEANUP_ENABLED?.trim().toLowerCase() === "true";
  const backendEnvironment = env?.COSIGN_BACKEND_ENV?.trim().toLowerCase();
  const supabaseURL = typeof env?.SUPABASE_URL === "string"
    ? env.SUPABASE_URL.trim().replace(/\/$/, "") : "";
  const serviceKey = readConfiguredKey(env, "SUPABASE_SECRET_KEYS", "SUPABASE_SERVICE_ROLE_KEY");
  const workerSecret = env?.COSIGN_SUPPORT_ATTACHMENT_CLEANUP_WORKER_SECRET?.trim() ?? "";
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
    const client = { supabaseURL, serviceKey, fetcher };
    let candidates;
    try {
      candidates = await callRPC(client, "claim_expired_support_ticket_attachments", {
        p_limit: batchSize,
        p_claim_token: claimToken,
      });
    } catch {
      return jsonResponse(503, { error: "cleanup_unavailable" });
    }
    if (!Array.isArray(candidates) || candidates.length > batchSize) {
      return jsonResponse(503, { error: "cleanup_unavailable" });
    }

    const summary = { claimed: candidates.length, removed: 0, skipped: 0, failed: 0 };
    for (const candidate of candidates) {
      if (!validCandidate(candidate, now())) {
        summary.skipped += 1;
        continue;
      }
      let removed = false;
      try {
        const claimed = await callRPC(client, "is_claimed_expired_support_ticket_attachment", {
          p_attachment_id: candidate.attachment_id,
          p_claim_token: claimToken,
        });
        if (claimed !== true) {
          summary.skipped += 1;
          continue;
        }
        removed = await removeObject(client, candidate.bucket_id, candidate.object_name);
        if (!removed) {
          summary.failed += 1;
          continue;
        }
        const finished = await callRPC(client, "finish_expired_support_ticket_attachment", {
          p_attachment_id: candidate.attachment_id,
          p_claim_token: claimToken,
          p_removed: true,
        });
        if (finished === true) summary.removed += 1;
        else summary.failed += 1;
      } catch {
        summary.failed += 1;
      } finally {
        if (!removed) {
          try {
            await callRPC(client, "finish_expired_support_ticket_attachment", {
              p_attachment_id: candidate.attachment_id,
              p_claim_token: claimToken,
              p_removed: false,
            });
          } catch {
            // The five-minute claim lease makes interrupted cleanup retryable.
          }
        }
      }
    }
    return jsonResponse(200, summary);
  };
}

export const supportAttachmentCleanupInternals = {
  objectPattern,
  privateBucket,
  targetAllowed,
  validCandidate,
};
