import {
  configuredWorkEmailProvider,
  sendBrandTeamInvitationEmail,
} from "../_shared/work-email-delivery.mjs";

const emailPattern = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;
const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const tokenPattern = /^[A-Za-z0-9_-]{43}$/;

type RequestBody =
  | { action: "send"; workspace_id: string; email: string; request_id: string }
  | { action: "accept"; token: string };
type RPCError = { message?: unknown };
type InvitationIssue = {
  invitation_id?: unknown;
  invited_email?: unknown;
  role?: unknown;
  status?: unknown;
  expires_at?: unknown;
  should_send?: unknown;
};
type AcceptedInvitation = {
  invitation_id?: unknown;
  workspace_id?: unknown;
  role?: unknown;
};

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

function configuredSiteOrigin(): string | null {
  const value = Deno.env.get("COSIGN_SITE_ORIGIN");
  if (!value) return null;
  try {
    const parsed = new URL(value);
    const loopback = ["localhost", "127.0.0.1"].includes(parsed.hostname);
    if ((!loopback && parsed.protocol !== "https:")
        || (loopback && parsed.protocol !== "https:" && parsed.protocol !== "http:")
        || parsed.username || parsed.password || parsed.pathname !== "/"
        || parsed.search || parsed.hash) return null;
    return parsed.origin;
  } catch {
    return null;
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
  return typeof user.id === "string" && uuidPattern.test(user.id) ? user.id : null;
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

function firstRow<T>(value: T | T[]): T | null {
  return Array.isArray(value) ? value[0] ?? null : value ?? null;
}

function errorResponse(error: unknown): { code: string; status: number } {
  const message = error instanceof Error ? error.message : "";
  switch (message) {
    case "brand_workspace_owner_required":
      return { code: "owner_required", status: 403 };
    case "brand_workspace_invitation_request_conflict":
      return { code: "request_conflict", status: 409 };
    case "brand_workspace_member_already_active":
      return { code: "already_a_member", status: 409 };
    case "brand_workspace_invitation_unavailable":
      return { code: "invitation_unavailable", status: 404 };
    case "brand_workspace_invitation_email_mismatch":
      return { code: "email_mismatch", status: 403 };
    case "account_role_conflict":
      return { code: "account_role_conflict", status: 409 };
    case "invalid_brand_workspace_invitation":
      return { code: "invalid_request", status: 400 };
    default:
      return { code: "invitation_unavailable", status: 503 };
  }
}

function jsonObject(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

Deno.serve(async (request: Request): Promise<Response> => {
  const siteOrigin = configuredSiteOrigin();
  if (request.method === "OPTIONS") {
    const requestOrigin = request.headers.get("origin");
    if (!siteOrigin || requestOrigin !== siteOrigin) {
      return jsonResponse(request, { error: "invitation_unavailable" }, 403, siteOrigin);
    }
    return jsonResponse(request, {}, 204, siteOrigin);
  }
  if (request.method !== "POST") {
    return jsonResponse(request, { error: "invitation_unavailable" }, 405, siteOrigin);
  }

  const supabaseURL = Deno.env.get("SUPABASE_URL");
  const publicKey = configuredKey("SUPABASE_PUBLISHABLE_KEYS", "SUPABASE_ANON_KEY")
    ?? Deno.env.get("SUPABASE_PUBLISHABLE_KEY");
  const serviceKey = configuredKey("SUPABASE_SECRET_KEYS", "SUPABASE_SERVICE_ROLE_KEY");
  const backendEnvironment = Deno.env.get("COSIGN_BACKEND_ENV");
  const supabaseHostname = (() => {
    try {
      return new URL(supabaseURL ?? "").hostname;
    } catch {
      return null;
    }
  })();
  const isProductionProject = supabaseHostname === "hecmarjdbxnconcipnxp.supabase.co";
  const isLocalDevelopment = backendEnvironment === "development"
    && siteOrigin !== null
    && ["localhost", "127.0.0.1"].includes(new URL(siteOrigin).hostname)
    && supabaseHostname !== null
    && ["localhost", "127.0.0.1"].includes(supabaseHostname);
  if ((backendEnvironment !== "staging" && !isLocalDevelopment) || isProductionProject) {
    return jsonResponse(request, { error: "provider_not_configured" }, 503, siteOrigin);
  }
  if (!siteOrigin || !supabaseURL || !publicKey || !serviceKey || !supabaseHostname) {
    return jsonResponse(request, { error: "invitation_unavailable" }, 503, siteOrigin);
  }

  const requestOrigin = request.headers.get("origin");
  if (requestOrigin && requestOrigin !== siteOrigin) {
    return jsonResponse(request, { error: "invitation_unavailable" }, 403, siteOrigin);
  }
  if (request.headers.get("content-type")?.split(";")[0].trim().toLowerCase()
      !== "application/json") {
    return jsonResponse(request, { error: "invitation_unavailable" }, 415, siteOrigin);
  }

  let body: unknown;
  try {
    body = await request.json();
  } catch {
    return jsonResponse(request, { error: "invalid_request" }, 400, siteOrigin);
  }
  if (!jsonObject(body)) {
    return jsonResponse(request, { error: "invalid_request" }, 400, siteOrigin);
  }

  const userID = await currentUserID(request, supabaseURL, publicKey).catch(() => null);
  if (!userID) return jsonResponse(request, { error: "auth_required" }, 401, siteOrigin);

  if (body.action === "send") {
    const typedBody = body as RequestBody & { action: "send" };
    if (typeof typedBody.workspace_id !== "string" || !uuidPattern.test(typedBody.workspace_id)
        || typeof typedBody.request_id !== "string" || !uuidPattern.test(typedBody.request_id)
        || typeof typedBody.email !== "string" || typedBody.email.trim().length > 320
        || !emailPattern.test(typedBody.email.trim())) {
      return jsonResponse(request, { error: "invalid_request" }, 400, siteOrigin);
    }

    const provider = configuredWorkEmailProvider(Deno.env);
    const from = Deno.env.get("COSIGN_WORK_EMAIL_FROM");
    const senderName = Deno.env.get("COSIGN_WORK_EMAIL_SENDER_NAME")?.trim() || "Cosign";
    if (!provider || !from || /[\r\n]/.test(from) || /[\r\n]/.test(senderName)) {
      return jsonResponse(request, { error: "provider_not_configured" }, 503, siteOrigin);
    }

    const token = newToken();
    const tokenHash = await sha256(token);
    let issued: InvitationIssue | null;
    try {
      issued = firstRow(await callRPC<InvitationIssue | InvitationIssue[]>(
        supabaseURL, serviceKey, "issue_brand_workspace_invitation", {
          p_workspace_id: typedBody.workspace_id,
          p_actor_user_id: userID,
          p_email: typedBody.email,
          p_role: "member",
          p_request_id: typedBody.request_id,
          p_token_hash: tokenHash,
        },
      ));
    } catch (error) {
      const mapped = errorResponse(error);
      return jsonResponse(request, { error: mapped.code }, mapped.status, siteOrigin);
    }
    if (!issued || typeof issued.invitation_id !== "string"
        || typeof issued.status !== "string" || typeof issued.expires_at !== "string") {
      return jsonResponse(request, { error: "invitation_unavailable" }, 503, siteOrigin);
    }
    if (issued.should_send !== true) {
      const status = issued.status === "pending" ? "already_sent" : issued.status;
      return jsonResponse(request, {
        status,
        invitation_id: issued.invitation_id,
        expires_at: issued.expires_at,
      }, status === "delivery_failed" ? 409 : 200, siteOrigin);
    }
    if (typeof issued.invited_email !== "string" || !emailPattern.test(issued.invited_email)) {
      return jsonResponse(request, { error: "invitation_unavailable" }, 503, siteOrigin);
    }

    const delivered = await sendBrandTeamInvitationEmail({
      email: issued.invited_email,
      token,
      workspaceID: typedBody.workspace_id,
      siteOrigin,
      provider: provider.name,
      apiKey: provider.apiKey,
      from,
      senderName,
    }).catch(() => false);
    let finalized = false;
    try {
      finalized = await callRPC<boolean>(supabaseURL, serviceKey,
        "finish_brand_workspace_invitation_delivery", {
          p_invitation_id: issued.invitation_id,
          p_token_hash: tokenHash,
          p_delivered: delivered,
        });
    } catch {
      // The token remains unusable while status is `sending`; a new request ID
      // can safely supersede it if this final delivery acknowledgement failed.
    }
    if (!delivered) {
      return jsonResponse(request, {
        error: "delivery_failed",
        invitation_id: issued.invitation_id,
      }, 502, siteOrigin);
    }
    if (!finalized) {
      return jsonResponse(request, {
        error: "invitation_changed",
        invitation_id: issued.invitation_id,
      }, 409, siteOrigin);
    }
    return jsonResponse(request, {
      status: "sent",
      invitation_id: issued.invitation_id,
      expires_at: issued.expires_at,
    }, 200, siteOrigin);
  }

  if (body.action === "accept") {
    const typedBody = body as RequestBody & { action: "accept" };
    if (typeof typedBody.token !== "string" || !tokenPattern.test(typedBody.token)) {
      return jsonResponse(request, { error: "invalid_invitation" }, 400, siteOrigin);
    }
    try {
      const accepted = firstRow(await callRPC<AcceptedInvitation | AcceptedInvitation[]>(
        supabaseURL, serviceKey, "accept_brand_workspace_invitation", {
          p_token_hash: await sha256(typedBody.token),
          p_actor_user_id: userID,
        },
      ));
      if (!accepted || typeof accepted.workspace_id !== "string"
          || typeof accepted.invitation_id !== "string") {
        return jsonResponse(request, { error: "invitation_unavailable" }, 503, siteOrigin);
      }
      return jsonResponse(request, {
        status: "accepted",
        invitation_id: accepted.invitation_id,
        workspace_id: accepted.workspace_id,
      }, 200, siteOrigin);
    } catch (error) {
      const mapped = errorResponse(error);
      return jsonResponse(request, { error: mapped.code }, mapped.status, siteOrigin);
    }
  }

  return jsonResponse(request, { error: "invalid_request" }, 400, siteOrigin);
});
