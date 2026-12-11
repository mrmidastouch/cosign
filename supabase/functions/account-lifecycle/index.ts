import {
  accountLifecycleEnvironmentAllowed,
  accountLifecycleErrorResponse,
  configuredAccountLifecycleOrigin,
  parseAccountLifecycleBody,
} from "../_shared/account-lifecycle.mjs";

type LifecycleAction =
  | { action: "deletion-status" }
  | { action: "export"; request_id: string }
  | { action: "request-deletion"; request_id: string }
  | { action: "confirm-deletion"; request_id: string; confirmation: string }
  | { action: "cancel-deletion"; request_id: string };

type RPCError = { message?: unknown };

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

function responseHeaders(request: Request, siteOrigin: string | null): Headers {
  const headers = new Headers({
    "Cache-Control": "private, no-store",
    "Content-Type": "application/json; charset=utf-8",
    "Referrer-Policy": "no-referrer",
    "Vary": "Origin",
    "X-Content-Type-Options": "nosniff",
  });
  if (siteOrigin && request.headers.get("origin") === siteOrigin) {
    headers.set("Access-Control-Allow-Origin", siteOrigin);
    headers.set("Access-Control-Allow-Headers", "authorization, apikey, content-type, x-client-info");
    headers.set("Access-Control-Allow-Methods", "POST, OPTIONS");
    headers.set("Access-Control-Max-Age", "600");
    headers.set("Access-Control-Expose-Headers", "Content-Disposition");
  }
  return headers;
}

function jsonResponse(
  request: Request,
  body: Record<string, unknown>,
  status: number,
  siteOrigin: string | null,
): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: responseHeaders(request, siteOrigin),
  });
}

async function readLimitedRequestText(request: Request, maxBytes: number): Promise<string> {
  if (!request.body) return "";
  const reader = request.body.getReader();
  const chunks: Uint8Array[] = [];
  let total = 0;
  try {
    while (true) {
      const { done, value } = await reader.read();
      if (done) break;
      total += value.byteLength;
      if (total > maxBytes) {
        await reader.cancel();
        throw new Error("request_body_too_large");
      }
      chunks.push(value);
    }
  } finally {
    reader.releaseLock();
  }
  const bytes = new Uint8Array(total);
  let offset = 0;
  for (const chunk of chunks) {
    bytes.set(chunk, offset);
    offset += chunk.byteLength;
  }
  return new TextDecoder().decode(bytes);
}

async function callUserRPC<T>(
  request: Request,
  supabaseURL: string,
  publicKey: string,
  functionName: string,
  parameters: Record<string, unknown>,
): Promise<T> {
  const authorization = request.headers.get("authorization");
  if (!authorization || !/^Bearer\s+\S+$/i.test(authorization)) {
    throw new Error("auth_invalid");
  }
  const response = await fetch(`${supabaseURL}/rest/v1/rpc/${functionName}`, {
    method: "POST",
    headers: {
      apikey: publicKey,
      Authorization: authorization,
      "Content-Type": "application/json",
      "Content-Profile": "public",
      "Accept-Profile": "public",
    },
    body: JSON.stringify(parameters),
    signal: AbortSignal.timeout(30_000),
  });
  if (response.ok) return await response.json() as T;
  const payload = await response.json().catch(() => ({})) as RPCError;
  if (response.status === 401 || response.status === 403 && !payload.message) {
    throw new Error("auth_invalid");
  }
  const message = typeof payload.message === "string" ? payload.message : "";
  throw new Error(message);
}

function rpcCall(action: LifecycleAction): { name: string; parameters: Record<string, unknown> } {
  switch (action.action) {
    case "export":
      return { name: "export_my_account_data", parameters: { p_request_id: action.request_id } };
    case "request-deletion":
      return { name: "request_my_account_deletion", parameters: { p_request_id: action.request_id } };
    case "confirm-deletion":
      return {
        name: "confirm_my_account_deletion",
        parameters: { p_request_id: action.request_id, p_confirmation: action.confirmation },
      };
    case "cancel-deletion":
      return { name: "cancel_my_account_deletion", parameters: { p_request_id: action.request_id } };
    case "deletion-status":
      return { name: "get_my_account_deletion_status", parameters: {} };
  }
}

Deno.serve(async (request: Request): Promise<Response> => {
  const siteOrigin = configuredAccountLifecycleOrigin(Deno.env.get("COSIGN_SITE_ORIGIN"));
  if (request.method === "OPTIONS") {
    if (!siteOrigin || request.headers.get("origin") !== siteOrigin) {
      return jsonResponse(request, { error: "account_lifecycle_unavailable" }, 403, siteOrigin);
    }
    return new Response(null, { status: 204, headers: responseHeaders(request, siteOrigin) });
  }
  if (request.method !== "POST") {
    return jsonResponse(request, { error: "account_lifecycle_unavailable" }, 405, siteOrigin);
  }

  const supabaseURL = Deno.env.get("SUPABASE_URL") ?? "";
  const publicKey = configuredKey("SUPABASE_PUBLISHABLE_KEYS", "SUPABASE_ANON_KEY")
    ?? Deno.env.get("SUPABASE_PUBLISHABLE_KEY")
    ?? "";
  const allowedEnvironment = accountLifecycleEnvironmentAllowed({
    backendEnvironment: Deno.env.get("COSIGN_BACKEND_ENV"),
    siteOrigin,
    supabaseURL,
    featureEnabled: Deno.env.get("COSIGN_ACCOUNT_LIFECYCLE_ENABLED"),
  });
  if (!allowedEnvironment || !siteOrigin || !publicKey) {
    return jsonResponse(request, { error: "account_lifecycle_unavailable" }, 503, siteOrigin);
  }

  const origin = request.headers.get("origin");
  if (origin && origin !== siteOrigin) {
    return jsonResponse(request, { error: "account_lifecycle_unavailable" }, 403, siteOrigin);
  }
  if (request.headers.get("content-type")?.split(";")[0].trim().toLowerCase() !== "application/json") {
    return jsonResponse(request, { error: "account_lifecycle_unavailable" }, 415, siteOrigin);
  }
  if (!request.headers.get("authorization")
    || !/^Bearer\s+\S+$/i.test(request.headers.get("authorization") ?? "")) {
    return jsonResponse(request, { error: "auth_required" }, 401, siteOrigin);
  }

  const declaredLength = Number(request.headers.get("content-length") ?? "0");
  if (declaredLength > 8_192) {
    return jsonResponse(request, { error: "invalid_request" }, 413, siteOrigin);
  }
  let parsedBody: unknown;
  try {
    parsedBody = JSON.parse(await readLimitedRequestText(request, 8_192));
  } catch (error) {
    if (error instanceof Error && error.message === "request_body_too_large") {
      return jsonResponse(request, { error: "invalid_request" }, 413, siteOrigin);
    }
    return jsonResponse(request, { error: "invalid_request" }, 400, siteOrigin);
  }
  const action = parseAccountLifecycleBody(parsedBody) as LifecycleAction | null;
  if (!action) {
    return jsonResponse(request, { error: "invalid_request" }, 400, siteOrigin);
  }

  const rpc = rpcCall(action);
  try {
    const result = await callUserRPC<unknown>(request, supabaseURL, publicKey, rpc.name, rpc.parameters);
    if (action.action === "export") {
      const headers = responseHeaders(request, siteOrigin);
      headers.set("Content-Disposition", 'attachment; filename="cosign-account-export.json"');
      return new Response(JSON.stringify(result, null, 2), { status: 200, headers });
    }
    return jsonResponse(request, { result }, 200, siteOrigin);
  } catch (error) {
    const message = error instanceof Error ? error.message : "";
    const mapped = accountLifecycleErrorResponse(message);
    return jsonResponse(request, { error: mapped.code }, mapped.status, siteOrigin);
  }
});
