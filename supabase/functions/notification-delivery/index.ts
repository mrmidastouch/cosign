import {
  buildGenericNotificationEmail,
  isNotificationDeliveryTargetAllowed,
  matchesWorkerSecret,
  notificationEmailIdempotencyKey,
  sendBrevoNotificationEmail,
} from "../_shared/notification-delivery.mjs";

type NotificationJob = {
  job_id: string;
  notification_id: string;
  recipient_user_id: string;
  recipient_role: "creator" | "brand";
  event_type: string;
  category: string;
  email: string;
};

type RPCError = { message?: unknown };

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

function configuredKey(variable: string, legacyName: string): string | null {
  const value = Deno.env.get(variable);
  if (value) {
    try {
      const keys = JSON.parse(value) as Record<string, unknown>;
      const defaultKey = keys.default;
      if (typeof defaultKey === "string" && defaultKey.length > 0) return defaultKey;
    } catch {
      if (value.startsWith("sb_")) return value;
    }
  }
  return Deno.env.get(legacyName) ?? null;
}

function configuredSiteOrigin(): string | null {
  const value = Deno.env.get("COSIGN_SITE_ORIGIN");
  if (!value) return null;
  try {
    const parsed = new URL(value);
    if (parsed.protocol !== "https:" || parsed.username || parsed.password
        || parsed.pathname !== "/" || parsed.search || parsed.hash) return null;
    return parsed.origin;
  } catch {
    return null;
  }
}

async function callRPC<T>(
  supabaseURL: string,
  serviceKey: string,
  functionName: string,
  parameters: Record<string, unknown>,
): Promise<T> {
  const headers: Record<string, string> = {
    apikey: serviceKey,
    "Content-Type": "application/json",
    "Content-Profile": "public",
    "Accept-Profile": "public",
  };
  if (!serviceKey.startsWith("sb_secret_")) {
    headers.Authorization = `Bearer ${serviceKey}`;
  }
  const response = await fetch(`${supabaseURL}/rest/v1/rpc/${functionName}`, {
    method: "POST",
    headers,
    body: JSON.stringify(parameters),
    signal: AbortSignal.timeout(10_000),
  });
  if (response.ok) return await response.json() as T;
  const payload = await response.json().catch(() => ({})) as RPCError;
  const message = typeof payload.message === "string" ? payload.message : "";
  throw new Error(message);
}

function providerConfiguration(): {
  apiKey: string;
  from: string;
  senderName: string;
} | null {
  if (Deno.env.get("COSIGN_EMAIL_PROVIDER")?.trim().toLowerCase() !== "brevo") return null;
  const apiKey = Deno.env.get("BREVO_API_KEY")?.trim();
  const from = Deno.env.get("COSIGN_WORK_EMAIL_FROM")?.trim();
  const senderName = Deno.env.get("COSIGN_WORK_EMAIL_SENDER_NAME")?.trim() || "Cosign";
  if (!apiKey || !from || !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(from)
      || /[\r\n]/.test(senderName)) return null;
  return { apiKey, from, senderName };
}

async function finishJob(
  supabaseURL: string,
  serviceKey: string,
  job: NotificationJob,
  claimToken: string,
  result: { outcome: "delivered" | "retry" | "failed"; errorCode: string | null },
): Promise<void> {
  await callRPC(supabaseURL, serviceKey, "finish_notification_email_job", {
    p_job_id: job.job_id,
    p_claim_token: claimToken,
    p_outcome: result.outcome,
    p_error_code: result.errorCode,
  });
}

async function deliverOne(
  supabaseURL: string,
  serviceKey: string,
  siteOrigin: string,
  provider: { apiKey: string; from: string; senderName: string },
  job: NotificationJob,
  claimToken: string,
): Promise<"delivered" | "retry" | "failed"> {
  const idempotencyKey = await notificationEmailIdempotencyKey(job.job_id);
  const payload = buildGenericNotificationEmail({
    email: job.email,
    siteOrigin,
    from: provider.from,
    senderName: provider.senderName,
    idempotencyKey,
  });
  if (!payload) {
    await finishJob(supabaseURL, serviceKey, job, claimToken,
      { outcome: "failed", errorCode: "invalid_address" });
    return "failed";
  }

  const disposition = await sendBrevoNotificationEmail({
    payload,
    apiKey: provider.apiKey,
  });

  await finishJob(supabaseURL, serviceKey, job, claimToken, disposition);
  return disposition.outcome;
}

Deno.serve(async (request: Request): Promise<Response> => {
  if (request.method !== "POST") return jsonResponse(405, { error: "method_not_allowed" });
  if (request.headers.has("origin")) return jsonResponse(403, { error: "forbidden" });

  const workerSecret = Deno.env.get("COSIGN_NOTIFICATION_WORKER_SECRET") ?? "";
  const authorization = request.headers.get("authorization") ?? "";
  const suppliedSecret = /^Bearer\s+(.+)$/i.exec(authorization)?.[1] ?? "";
  if (!await matchesWorkerSecret(suppliedSecret, workerSecret)) {
    return jsonResponse(401, { error: "unauthorized" });
  }

  const supabaseURL = Deno.env.get("SUPABASE_URL");
  const serviceKey = configuredKey("SUPABASE_SECRET_KEYS", "SUPABASE_SERVICE_ROLE_KEY");
  const siteOrigin = configuredSiteOrigin();
  const provider = providerConfiguration();
  const backendEnvironment = Deno.env.get("COSIGN_BACKEND_ENV");
  const deliveryEnabled = Deno.env.get("COSIGN_NOTIFICATION_DELIVERY_ENABLED")
    ?.trim().toLowerCase() === "true";
  if (!isNotificationDeliveryTargetAllowed({
    enabled: deliveryEnabled,
    backendEnvironment,
    supabaseURL,
  })
      || !siteOrigin || !supabaseURL || !serviceKey || !provider) {
    return jsonResponse(503, { error: "delivery_not_configured" });
  }

  const claimToken = crypto.randomUUID();
  let jobs: NotificationJob[];
  try {
    jobs = await callRPC<NotificationJob[]>(supabaseURL, serviceKey,
      "claim_notification_email_jobs", { p_limit: 10, p_claim_token: claimToken });
  } catch {
    return jsonResponse(503, { error: "delivery_unavailable" });
  }
  if (!Array.isArray(jobs)) return jsonResponse(503, { error: "delivery_unavailable" });

  const results = await Promise.allSettled(jobs.map((job) =>
    deliverOne(supabaseURL, serviceKey, siteOrigin, provider, job, claimToken)));
  const counts = { delivered: 0, retry: 0, failed: 0 };
  for (const result of results) {
    if (result.status === "fulfilled") counts[result.value] += 1;
    else counts.retry += 1; // Lease expiry safely recovers an unfinished job.
  }
  return jsonResponse(200, { claimed: jobs.length, ...counts });
});
