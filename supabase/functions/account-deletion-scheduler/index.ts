import { matchesWorkerSecret } from "../_shared/notification-delivery.mjs";
import {
  isPinnedStagingTarget,
  readBoundedRequestBody,
} from "../_shared/account-deletion-worker.mjs";

const stagingURL = "https://uezrfdruqotvwzlzglqi.supabase.co";

function configuredServiceKey(): string | null {
  const value = Deno.env.get("SUPABASE_SECRET_KEYS");
  if (value) {
    try {
      const keys = JSON.parse(value) as Record<string, unknown>;
      const defaultKey = keys.default;
      if (typeof defaultKey === "string" && defaultKey.length > 0) return defaultKey;
    } catch {
      if (value.startsWith("sb_secret_")) return value;
    }
  }
  return Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? null;
}

function jsonResponse(status: number, body: Record<string, unknown>): Response {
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

Deno.serve(async (request: Request): Promise<Response> => {
  if (request.method !== "POST") return jsonResponse(405, { error: "method_not_allowed" });
  if (request.headers.has("origin")) return jsonResponse(403, { error: "forbidden" });

  const suppliedSecret = /^Bearer\s+(.+)$/i.exec(
    request.headers.get("authorization") ?? "",
  )?.[1] ?? "";
  const workerSecret = Deno.env.get("COSIGN_ACCOUNT_DELETION_SCHEDULER_SECRET") ?? "";
  if (!await matchesWorkerSecret(suppliedSecret, workerSecret)) {
    return jsonResponse(401, { error: "unauthorized" });
  }

  const supabaseURL = Deno.env.get("SUPABASE_URL") ?? "";
  const serviceKey = configuredServiceKey();
  if (Deno.env.get("COSIGN_ACCOUNT_DELETION_SCHEDULER_ENABLED")?.trim().toLowerCase() !== "true"
      || !serviceKey
      || !isPinnedStagingTarget(Deno.env.get("COSIGN_BACKEND_ENV"), supabaseURL)) {
    return jsonResponse(503, { error: "scheduler_not_configured" });
  }

  let body: string;
  try {
    body = await readBoundedRequestBody(request, 16);
  } catch {
    return jsonResponse(400, { error: "invalid_request" });
  }
  if (body.trim() && body.trim() !== "{}") {
    return jsonResponse(400, { error: "invalid_request" });
  }

  const headers: Record<string, string> = {
    apikey: serviceKey,
    "Content-Type": "application/json",
    "Content-Profile": "public",
    "Accept-Profile": "public",
  };
  if (!serviceKey.startsWith("sb_secret_")) headers.Authorization = `Bearer ${serviceKey}`;

  try {
    const response = await fetch(`${stagingURL}/rest/v1/rpc/schedule_ready_account_deletions`, {
      method: "POST",
      headers,
      body: "{}",
      signal: AbortSignal.timeout(10_000),
    });
    if (!response.ok) return jsonResponse(503, { error: "scheduler_unavailable" });
    const scheduled = await response.json();
    if (!Number.isInteger(scheduled) || scheduled < 0) {
      return jsonResponse(503, { error: "scheduler_unavailable" });
    }

    // One bounded erasure-work batch per scheduler invocation. The worker is
    // independently default-off, Staging-pinned, and protected by its own key.
    if (Deno.env.get("COSIGN_ACCOUNT_DELETION_ERASURE_WORKER_ENABLED")
      ?.trim().toLowerCase() === "true") {
      const erasureSecret = Deno.env.get("COSIGN_ACCOUNT_DELETION_ERASURE_WORKER_SECRET") ?? "";
      if (erasureSecret.length < 32) {
        return jsonResponse(503, { error: "erasure_worker_not_configured" });
      }
      const workerResponse = await fetch(
        `${stagingURL}/functions/v1/account-deletion-erasure-worker`,
        {
          method: "POST",
          headers: {
            Authorization: `Bearer ${erasureSecret}`,
            "Content-Type": "application/json",
          },
          body: "{}",
          signal: AbortSignal.timeout(120_000),
        },
      );
      if (!workerResponse.ok) return jsonResponse(503, { error: "erasure_worker_unavailable" });
    }
    return jsonResponse(200, { ok: true });
  } catch {
    return jsonResponse(503, { error: "scheduler_unavailable" });
  }
});
