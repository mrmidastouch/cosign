import {
  apnsHostForEnvironment,
  buildGenericPushPayload,
  classifyAPNsResponse,
  createAPNsProviderToken,
  importAPNsPrivateKey,
  isPushDeliveryTargetAllowed,
  sendAPNsRequest,
} from "../_shared/apns-delivery.mjs";
import { matchesWorkerSecret } from "../_shared/notification-delivery.mjs";

type PushTarget = {
  device_id: string;
  device_token: string;
  environment: "development" | "production";
  bundle_id: string;
};

type NotificationJob = {
  job_id: string;
  notification_id: string;
  recipient_user_id: string;
  recipient_role: "creator" | "brand";
  category: string;
  device_targets: PushTarget[];
};

type NotificationContent = {
  notification_id: string;
  event_type: string;
  target_path: string;
  campaign_id: string | null;
  deal_id: string | null;
  delivery_status: "ready" | "access_revoked" | "preference_disabled";
};

type RPCError = { message?: unknown };
type APNsOutcome = ReturnType<typeof classifyAPNsResponse>;
type APNsConfiguration = {
  keyID: string;
  teamID: string;
  privateKey: CryptoKey;
  bundleID: string;
  environment: "development" | "production";
};

let cachedProviderToken: { token: string; expiresAt: number; key: CryptoKey } | null = null;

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

function configuredSupabaseOrigin(): string | null {
  const value = Deno.env.get("SUPABASE_URL");
  if (!value) return null;
  try {
    const parsed = new URL(value);
    if (parsed.protocol !== "https:" || parsed.username || parsed.password
        || parsed.port || parsed.pathname !== "/" || parsed.search || parsed.hash) return null;
    return parsed.origin;
  } catch {
    return null;
  }
}

async function apnsConfiguration(): Promise<APNsConfiguration | null> {
  const keyID = Deno.env.get("APNS_KEY_ID")?.trim().toUpperCase();
  const teamID = Deno.env.get("APNS_TEAM_ID")?.trim().toUpperCase();
  const privateKeyPEM = Deno.env.get("APNS_AUTH_KEY_P8");
  const bundleID = Deno.env.get("COSIGN_APNS_BUNDLE_ID")?.trim();
  const environment = Deno.env.get("COSIGN_APNS_ENVIRONMENT")?.trim().toLowerCase();
  if (!keyID || !teamID || !privateKeyPEM || !bundleID
      || !/^[A-Z0-9]{10}$/.test(keyID) || !/^[A-Z0-9]{10}$/.test(teamID)
      || !/^[A-Za-z0-9][A-Za-z0-9.-]{0,254}$/.test(bundleID)
      || (environment !== "development" && environment !== "production")) return null;
  try {
    return {
      keyID,
      teamID,
      privateKey: await importAPNsPrivateKey(privateKeyPEM),
      bundleID,
      environment,
    };
  } catch {
    return null;
  }
}

async function providerToken(configuration: APNsConfiguration): Promise<string> {
  const now = Date.now();
  if (cachedProviderToken && cachedProviderToken.key === configuration.privateKey
      && cachedProviderToken.expiresAt > now) return cachedProviderToken.token;
  const token = await createAPNsProviderToken({
    privateKey: configuration.privateKey,
    keyID: configuration.keyID,
    teamID: configuration.teamID,
    now,
  });
  cachedProviderToken = { token, key: configuration.privateKey, expiresAt: now + 50 * 60_000 };
  return token;
}

async function callRPC<T>(
  supabaseOrigin: string,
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
  if (!serviceKey.startsWith("sb_secret_")) headers.Authorization = `Bearer ${serviceKey}`;
  const response = await fetch(`${supabaseOrigin}/rest/v1/rpc/${functionName}`, {
    method: "POST",
    headers,
    body: JSON.stringify(parameters),
    signal: AbortSignal.timeout(10_000),
  });
  if (response.ok) return await response.json() as T;
  const payload = await response.json().catch(() => ({})) as RPCError;
  throw new Error(typeof payload.message === "string" ? payload.message : "rpc_unavailable");
}

async function recordTargetResult(
  supabaseOrigin: string,
  serviceKey: string,
  job: NotificationJob,
  claimToken: string,
  target: PushTarget,
  result: APNsOutcome,
): Promise<string> {
  return await callRPC<string>(supabaseOrigin, serviceKey,
    "record_notification_push_target_result", {
      p_job_id: job.job_id,
      p_claim_token: claimToken,
      p_device_id: target.device_id,
      p_device_token: target.device_token,
      p_environment: target.environment,
      p_bundle_id: target.bundle_id,
      p_outcome: result.outcome,
      p_error_code: result.errorCode,
    });
}

async function finishJob(
  supabaseOrigin: string,
  serviceKey: string,
  job: NotificationJob,
  claimToken: string,
  outcome: "delivered" | "retry" | "failed" | "suppressed",
  errorCode: string | null,
): Promise<void> {
  await callRPC(supabaseOrigin, serviceKey, "finish_notification_push_job", {
    p_job_id: job.job_id,
    p_claim_token: claimToken,
    p_outcome: outcome,
    p_error_code: errorCode,
  });
}

async function pushContent(
  supabaseOrigin: string,
  serviceKey: string,
  job: NotificationJob,
  claimToken: string,
): Promise<NotificationContent> {
  const rows = await callRPC<NotificationContent[]>(supabaseOrigin, serviceKey,
    "get_claimed_notification_push_content", {
      p_job_id: job.job_id,
      p_claim_token: claimToken,
    });
  if (!Array.isArray(rows) || rows.length !== 1) throw new Error("notification_claim_lost");
  return rows[0];
}

async function sendToAPNs(
  configuration: APNsConfiguration,
  job: NotificationJob,
  target: PushTarget,
  payload: Record<string, unknown>,
  signedProviderToken: string,
): Promise<APNsOutcome> {
  const host = apnsHostForEnvironment(target.environment);
  if (!host || target.environment !== configuration.environment
      || target.bundle_id !== configuration.bundleID
      || !/^[0-9a-f]{64,512}$/i.test(target.device_token)) {
    return { outcome: "failed", errorCode: "provider_rejected" };
  }
  return await sendAPNsRequest({
    host,
    deviceToken: target.device_token,
    bundleID: target.bundle_id,
    payload,
    providerToken: signedProviderToken,
    notificationID: job.notification_id,
  });
}

async function deliverOne(
  supabaseOrigin: string,
  serviceKey: string,
  configuration: APNsConfiguration,
  job: NotificationJob,
  claimToken: string,
): Promise<{ outcome: "delivered" | "retry" | "failed" | "suppressed"; errorCode: string | null }> {
  const content = await pushContent(supabaseOrigin, serviceKey, job, claimToken);
  if (content.delivery_status !== "ready") {
    await finishJob(supabaseOrigin, serviceKey, job, claimToken,
      "suppressed", content.delivery_status);
    return { outcome: "suppressed", errorCode: content.delivery_status };
  }

  const payload = buildGenericPushPayload({
    notificationID: content.notification_id,
    eventType: content.event_type,
    targetPath: content.target_path,
    campaignID: content.campaign_id,
    dealID: content.deal_id,
  });
  if (!payload || content.notification_id !== job.notification_id) {
    for (const target of job.device_targets) {
      await recordTargetResult(supabaseOrigin, serviceKey, job, claimToken, target,
        { outcome: "failed", errorCode: "provider_rejected" });
    }
    await finishJob(supabaseOrigin, serviceKey, job, claimToken, "failed", "provider_rejected");
    return { outcome: "failed", errorCode: "provider_rejected" };
  }

  const signedProviderToken = await providerToken(configuration);
  const attempts = await Promise.allSettled(job.device_targets.map(async (target) => {
    const state = await callRPC<unknown>(supabaseOrigin, serviceKey,
      "prepare_claimed_notification_push_target", {
        p_job_id: job.job_id,
        p_claim_token: claimToken,
        p_device_id: target.device_id,
        p_device_token: target.device_token,
        p_environment: target.environment,
        p_bundle_id: target.bundle_id,
      });
    if (state === "delivered" || state === "failed" || state === "invalidated") return state;
    if (state !== "ready") throw new Error("notification_target_unavailable");
    const result = await sendToAPNs(configuration, job, target, payload, signedProviderToken);
    return await recordTargetResult(supabaseOrigin, serviceKey, job, claimToken, target, result);
  }));
  let delivered = 0;
  let pending = 0;
  let failed = 0;
  let lastErrorCode: string | null = null;
  for (let index = 0; index < attempts.length; index += 1) {
    const attempt = attempts[index];
    if (attempt.status === "rejected") {
      pending += 1; // The lease safely retries this target if its receipt is unknown.
      lastErrorCode = "network_error";
    } else if (attempt.value === "delivered") {
      delivered += 1;
    } else if (attempt.value === "pending") {
      pending += 1;
    } else if (attempt.value === "failed") {
      failed += 1;
    }
  }

  if (pending > 0) {
    lastErrorCode ??= "provider_unavailable";
    await finishJob(supabaseOrigin, serviceKey, job, claimToken, "retry", lastErrorCode);
    return { outcome: "retry", errorCode: lastErrorCode };
  }
  if (delivered > 0) {
    await finishJob(supabaseOrigin, serviceKey, job, claimToken, "delivered", null);
    return { outcome: "delivered", errorCode: null };
  }
  await finishJob(supabaseOrigin, serviceKey, job, claimToken, "failed",
    failed > 0 ? "provider_rejected" : "device_unregistered");
  return { outcome: "failed", errorCode: failed > 0 ? "provider_rejected" : "device_unregistered" };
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

  const supabaseOrigin = configuredSupabaseOrigin();
  const serviceKey = configuredKey("SUPABASE_SECRET_KEYS", "SUPABASE_SERVICE_ROLE_KEY");
  const backendEnvironment = Deno.env.get("COSIGN_BACKEND_ENV");
  // APNs is independently gated so enabling push can never enable the
  // separate email worker. Keep email on its own disabled master flag.
  const pushEnabled = Deno.env.get("COSIGN_APNS_DELIVERY_ENABLED")
    ?.trim().toLowerCase() === "true";
  const configuration = await apnsConfiguration();
  if (!supabaseOrigin || !serviceKey || !configuration
      || !isPushDeliveryTargetAllowed({
        enabled: pushEnabled,
        backendEnvironment,
        supabaseURL: supabaseOrigin,
        apnsEnvironment: configuration.environment,
      })) {
    return jsonResponse(503, { error: "delivery_not_configured" });
  }

  const claimToken = crypto.randomUUID();
  let jobs: NotificationJob[];
  try {
    jobs = await callRPC<NotificationJob[]>(supabaseOrigin, serviceKey,
      "claim_notification_push_jobs", { p_limit: 10, p_claim_token: claimToken });
  } catch {
    return jsonResponse(503, { error: "delivery_unavailable" });
  }
  if (!Array.isArray(jobs)) return jsonResponse(503, { error: "delivery_unavailable" });

  const results = await Promise.allSettled(jobs.map((job) =>
    deliverOne(supabaseOrigin, serviceKey, configuration, job, claimToken)));
  const counts = { delivered: 0, retry: 0, failed: 0, suppressed: 0 };
  for (const result of results) {
    if (result.status === "fulfilled") counts[result.value.outcome] += 1;
    else counts.retry += 1; // Claim lease recovery handles unexpected failures.
  }
  return jsonResponse(200, { claimed: jobs.length, ...counts });
});
