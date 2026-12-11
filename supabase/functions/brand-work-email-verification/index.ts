import {
  configuredWorkEmailProvider,
  sendBrandWorkEmail,
} from "../_shared/work-email-delivery.mjs";

const emailPattern = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;
const profileIDPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const tokenPattern = /^[A-Za-z0-9_-]{43}$/;
const loopbackHosts = new Set(["localhost", "127.0.0.1"]);
const stagingHosts = new Set(["uezrfdruqotvwzlzglqi.supabase.co", "auth-staging.join-cosign.com"]);
const productionHosts = new Set(["hecmarjdbxnconcipnxp.supabase.co", "auth.join-cosign.com"]);

type RequestBody =
  | { action: "send"; profile_id: string; target?: "web" | "ios" }
  | { action: "verify"; token: string };

type ErrorCode =
  | "auth_required"
  | "provider_not_configured"
  | "rate_limited"
  | "email_changed"
  | "already_verified"
  | "invalid_challenge"
  | "delivery_failed"
  | "verification_unavailable";

type RPCError = { message?: unknown };

function jsonResponse(
  request: Request,
  body: Record<string, unknown>,
  status: number,
  siteOrigin: string | null,
): Response {
  const headers = new Headers({
    "Cache-Control": "private, no-store",
    "Content-Type": "application/json; charset=utf-8",
    "Referrer-Policy": "no-referrer",
    "Vary": "Origin",
    "X-Content-Type-Options": "nosniff",
  });
  const requestOrigin = request.headers.get("origin");
  if (siteOrigin && requestOrigin === siteOrigin) {
    headers.set("Access-Control-Allow-Origin", siteOrigin);
    headers.set("Access-Control-Allow-Headers", "authorization, apikey, content-type, x-client-info");
    headers.set("Access-Control-Allow-Methods", "POST, OPTIONS");
    headers.set("Access-Control-Max-Age", "600");
  }
  return new Response(status === 204 ? null : JSON.stringify(body), { status, headers });
}

function configuredRootURL(value: string | undefined): URL | null {
  if (!value) return null;
  try {
    const parsed = new URL(value);
    const localHTTP = parsed.protocol === "http:" && loopbackHosts.has(parsed.hostname);
    if (parsed.protocol !== "https:" && !localHTTP) return null;
    return parsed.href === `${parsed.origin}/` ? parsed : null;
  } catch {
    return null;
  }
}

function matchesBackendEnvironment(backend: URL, site: URL, environment: string | undefined): boolean {
  switch (environment) {
    case "production":
      return Deno.env.get("COSIGN_ENABLE_BRAND_WORK_EMAIL_VERIFICATION") === "true"
        && productionHosts.has(backend.hostname) && !backend.port
        && site.protocol === "https:" && !loopbackHosts.has(site.hostname);
    case "staging":
      return stagingHosts.has(backend.hostname) && !backend.port;
    case "development":
      return loopbackHosts.has(backend.hostname) && loopbackHosts.has(site.hostname);
    default:
      return false;
  }
}

function toHex(bytes: Uint8Array): string {
  return Array.from(bytes, (byte) => byte.toString(16).padStart(2, "0")).join("");
}

function newToken(): string {
  const bytes = crypto.getRandomValues(new Uint8Array(32));
  return btoa(String.fromCharCode(...bytes))
    .replaceAll("+", "-")
    .replaceAll("/", "_")
    .replace(/=+$/, "");
}

async function sha256(value: string): Promise<string> {
  return toHex(new Uint8Array(await crypto.subtle.digest(
    "SHA-256",
    new TextEncoder().encode(value),
  )));
}

function configuredKey(variable: string, legacyName: string): string | null {
  const value = Deno.env.get(variable);
  if (value) {
    try {
      const keys = JSON.parse(value) as Record<string, unknown>;
      const defaultKey = keys.default;
      if (typeof defaultKey === "string" && defaultKey.length > 0) return defaultKey;
    } catch {
      // Some local or older runtimes expose a single string instead of a key map.
      if (value.startsWith("sb_")) return value;
    }
  }
  return Deno.env.get(legacyName) ?? null;
}

async function currentUserID(
  request: Request,
  supabaseURL: string,
  publicKey: string,
): Promise<string | null> {
  const authorization = request.headers.get("authorization");
  if (!authorization || !/^Bearer\s+\S+$/i.test(authorization)) return null;
  const response = await fetch(`${supabaseURL}/auth/v1/user`, {
    method: "GET",
    headers: { apikey: publicKey, Authorization: authorization },
    signal: AbortSignal.timeout(10_000),
  });
  if (!response.ok) return null;
  const user = await response.json() as { id?: unknown };
  return typeof user.id === "string" && profileIDPattern.test(user.id) ? user.id : null;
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
  // New `sb_secret_` keys are API keys, not JWTs. Keep them in `apikey` only;
  // legacy service_role keys are JWTs and still need the Bearer role header.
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

function mapRPCError(error: unknown): { code: ErrorCode; status: number } {
  const message = error instanceof Error ? error.message : "";
  if (message === "brand_profile_unavailable") return { code: "auth_required", status: 401 };
  if (message === "brand_work_email_rate_limited") return { code: "rate_limited", status: 429 };
  if (message === "brand_work_email_changed") return { code: "email_changed", status: 409 };
  if (message === "brand_work_email_already_verified") return { code: "already_verified", status: 409 };
  if (message === "brand_work_email_challenge_invalid") return { code: "invalid_challenge", status: 400 };
  return { code: "verification_unavailable", status: 503 };
}

Deno.serve(async (request: Request): Promise<Response> => {
  const site = configuredRootURL(Deno.env.get("COSIGN_SITE_ORIGIN"));
  const siteOrigin = site?.origin ?? null;
  if (request.method === "OPTIONS") {
    const requestOrigin = request.headers.get("origin");
    if (!siteOrigin || requestOrigin !== siteOrigin) {
      return jsonResponse(request, { error: "verification_unavailable" }, 403, siteOrigin);
    }
    return jsonResponse(request, {}, 204, siteOrigin);
  }
  if (request.method !== "POST") {
    return jsonResponse(request, { error: "verification_unavailable" }, 405, siteOrigin);
  }

  const backendEnvironment = Deno.env.get("COSIGN_BACKEND_ENV");
  const backend = configuredRootURL(Deno.env.get("SUPABASE_URL"));
  if (!backend || !site || !matchesBackendEnvironment(backend, site, backendEnvironment)) {
    return jsonResponse(request, { error: "provider_not_configured" }, 503, siteOrigin);
  }
  const supabaseURL = backend.origin;
  const publicKey = configuredKey("SUPABASE_PUBLISHABLE_KEYS", "SUPABASE_ANON_KEY")
    ?? Deno.env.get("SUPABASE_PUBLISHABLE_KEY");
  const serviceKey = configuredKey("SUPABASE_SECRET_KEYS", "SUPABASE_SERVICE_ROLE_KEY");
  if (!publicKey || !serviceKey) {
    return jsonResponse(request, { error: "verification_unavailable" }, 503, siteOrigin);
  }

  const requestOrigin = request.headers.get("origin");
  if (requestOrigin && requestOrigin !== siteOrigin) {
    return jsonResponse(request, { error: "verification_unavailable" }, 403, siteOrigin);
  }
  if (request.headers.get("content-type")?.split(";")[0].trim().toLowerCase() !== "application/json") {
    return jsonResponse(request, { error: "verification_unavailable" }, 415, siteOrigin);
  }

  let body: RequestBody;
  try {
    body = await request.json() as RequestBody;
  } catch {
    return jsonResponse(request, { error: "verification_unavailable" }, 400, siteOrigin);
  }

  if (body?.action === "send") {
    if (typeof body.profile_id !== "string" || !profileIDPattern.test(body.profile_id)) {
      return jsonResponse(request, { error: "verification_unavailable" }, 400, siteOrigin);
    }
    if (body.target !== undefined && body.target !== "web" && body.target !== "ios") {
      return jsonResponse(request, { error: "verification_unavailable" }, 400, siteOrigin);
    }
    if (backendEnvironment === "production" && body.target !== "ios") {
      return jsonResponse(request, { error: "provider_not_configured" }, 503, siteOrigin);
    }
    const userID = await currentUserID(request, supabaseURL, publicKey).catch(() => null);
    if (!userID) return jsonResponse(request, { error: "auth_required" }, 401, siteOrigin);
    const provider = configuredWorkEmailProvider(Deno.env);
    const from = Deno.env.get("COSIGN_WORK_EMAIL_FROM");
    const senderName = Deno.env.get("COSIGN_WORK_EMAIL_SENDER_NAME")?.trim() || "Cosign";
    if (!provider || !from || /[\r\n]/.test(from) || /[\r\n]/.test(senderName)) {
      return jsonResponse(request, { error: "provider_not_configured" }, 503, siteOrigin);
    }

    const token = newToken();
    const tokenHash = await sha256(token);
    let email: string;
    try {
      email = await callRPC<string>(supabaseURL, serviceKey,
        "issue_brand_work_email_challenge", {
          p_profile_id: body.profile_id,
          p_owner_user_id: userID,
          p_token_hash: tokenHash,
        });
    } catch (error) {
      const mapped = mapRPCError(error);
      return jsonResponse(request, { error: mapped.code }, mapped.status, siteOrigin);
    }
    if (typeof email !== "string" || !emailPattern.test(email)) {
      return jsonResponse(request, { error: "verification_unavailable" }, 503, siteOrigin);
    }
    const delivered = await sendBrandWorkEmail({
      email,
      token,
      siteOrigin: site.origin,
      nativeCallback: body.target === "ios",
      provider: provider.name,
      apiKey: provider.apiKey,
      from,
      senderName,
    }).catch(() => false);
    if (!delivered) {
      return jsonResponse(request, { error: "delivery_failed" }, 502, siteOrigin);
    }
    return jsonResponse(request, { status: "sent", expires_in_seconds: 1800 }, 200, siteOrigin);
  }

  if (body?.action === "verify") {
    if (typeof body.token !== "string" || !tokenPattern.test(body.token)) {
      return jsonResponse(request, { error: "invalid_challenge" }, 400, siteOrigin);
    }
    const tokenHash = await sha256(body.token);
    try {
      const profileID = await callRPC<string>(supabaseURL, serviceKey,
        "consume_brand_work_email_challenge", {
          p_token_hash: tokenHash,
        });
      if (typeof profileID !== "string" || !profileIDPattern.test(profileID)) {
        return jsonResponse(request, { error: "verification_unavailable" }, 503, siteOrigin);
      }
      return jsonResponse(request, { status: "verified" }, 200, siteOrigin);
    } catch (error) {
      const mapped = mapRPCError(error);
      return jsonResponse(request, { error: mapped.code }, mapped.status, siteOrigin);
    }
  }

  return jsonResponse(request, { error: "verification_unavailable" }, 400, siteOrigin);
});
