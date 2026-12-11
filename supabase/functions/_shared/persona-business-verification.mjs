const stagingSupabaseHost = "uezrfdruqotvwzlzglqi.supabase.co";
const productionSupabaseHost = "hecmarjdbxnconcipnxp.supabase.co";
const personaOrigin = "https://api.withpersona.com";
const personaHostedAuthorities = new Set(["withpersona.com", "inquiry.withpersona.com"]);
const personaVersion = "2026-09-29";
const maxRequestBytes = 4 * 1024;
const maxWebhookBytes = 1024 * 1024;
const uuidPattern = /^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$/i;
const inquiryPattern = /^inq_[A-Za-z0-9]+$/;
const templatePattern = /^itmpl_[A-Za-z0-9]+$/;
const timestampPattern = /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d+)?(?:Z|[+-]\d{2}:\d{2})$/;
const inquiryPageSize = 10;
const maxInquiryPages = 4;
const productionCreationWindow = 20 * 60 * 60 * 1000;

const sandboxRoute = {
  providerCode: "persona",
  reserve: "reserve_brand_business_verification_attempt",
  bind: "bind_brand_business_verification_attempt",
  anchor: "get_persona_brand_verification_creation_anchor",
  status: "get_my_brand_business_verification_status",
  recordEvent: "record_persona_brand_business_verification_event",
};
const productionRoute = {
  providerCode: "persona_production",
  reserve: "reserve_brand_business_verification_live_attempt",
  bind: "bind_brand_business_verification_live_attempt",
  anchor: "get_persona_production_brand_verification_creation_anchor",
  status: "get_my_brand_business_verification_live_status",
  recordEvent: "record_persona_production_brand_business_verification_event",
};

function envValue(env, key) {
  const value = env?.[key];
  return typeof value === "string" ? value.trim() : "";
}

function keyFromEnvironment(env, collectionName, legacyName) {
  const value = envValue(env, collectionName);
  if (value) {
    try {
      const parsed = JSON.parse(value);
      if (typeof parsed?.default === "string" && parsed.default.trim()) {
        return parsed.default.trim();
      }
    } catch {
      if (/^sb_(?:secret|publishable)_/.test(value)) return value;
    }
  }
  return envValue(env, legacyName);
}

function exactBackend(supabaseURL, hostname) {
  if (typeof supabaseURL !== "string") return false;
  try {
    const parsed = new URL(supabaseURL);
    return parsed.protocol === "https:" && parsed.hostname === hostname
      && !parsed.username && !parsed.password && !parsed.port
      && parsed.pathname === "/" && !parsed.search && !parsed.hash;
  } catch {
    return false;
  }
}

export function personaBusinessVerificationTargetAllowed({
  enabled, mode, backendEnvironment, supabaseURL,
}) {
  return enabled === "true" && mode === "sandbox" && backendEnvironment === "staging"
    && exactBackend(supabaseURL, stagingSupabaseHost);
}

function productionConfig(env, webhook) {
  const supabaseURL = envValue(env, "SUPABASE_URL");
  if (envValue(env, "COSIGN_PERSONA_BUSINESS_VERIFICATION_LIVE_MODE") !== "production"
      || envValue(env, "COSIGN_BACKEND_ENV") !== "production"
      || envValue(env, "COSIGN_PERSONA_BUSINESS_VERIFICATION_LIVE_WEBHOOK_ENABLED") !== "true"
      || (!webhook && envValue(env, "COSIGN_PERSONA_BUSINESS_VERIFICATION_LIVE_ENABLED") !== "true")
      || !exactBackend(supabaseURL, productionSupabaseHost)) return { disabled: true };

  const publishableKey = keyFromEnvironment(env, "SUPABASE_PUBLISHABLE_KEYS", "SUPABASE_ANON_KEY");
  const serviceKey = keyFromEnvironment(env, "SUPABASE_SECRET_KEYS", "SUPABASE_SERVICE_ROLE_KEY");
  const personaKey = envValue(env, "PERSONA_PRODUCTION_API_KEY");
  const templateID = envValue(env, "PERSONA_PRODUCTION_BUSINESS_VERIFICATION_TEMPLATE_ID");
  const secrets = webhookSecrets(env, "PERSONA_PRODUCTION_BUSINESS_VERIFICATION_WEBHOOK");
  const sandboxSecrets = webhookSecrets(env);
  if (!serviceKey || !templatePattern.test(templateID)
      || templateID === envValue(env, "PERSONA_BUSINESS_VERIFICATION_TEMPLATE_ID")
      || secrets.length === 0 || secrets.some((secret) => sandboxSecrets.includes(secret))
      || (!webhook && (!publishableKey || !/^persona_production_[A-Za-z0-9_-]{16,}$/.test(personaKey)))) {
    return { configurationError: true };
  }
  return {
    supabaseURL: new URL(supabaseURL).origin,
    publishableKey, serviceKey, personaKey, templateID, secrets,
    production: true, route: productionRoute,
  };
}

function runtimeConfig(env, mode) {
  if (mode === "production") return productionConfig(env, false);
  if (mode !== "sandbox") return { disabled: true };
  const supabaseURL = envValue(env, "SUPABASE_URL");
  if (!personaBusinessVerificationTargetAllowed({
    enabled: envValue(env, "COSIGN_PERSONA_BUSINESS_VERIFICATION_ENABLED"),
    mode: envValue(env, "COSIGN_PERSONA_BUSINESS_VERIFICATION_MODE"),
    backendEnvironment: envValue(env, "COSIGN_BACKEND_ENV"),
    supabaseURL,
  })) return { disabled: true };

  const publishableKey = keyFromEnvironment(env, "SUPABASE_PUBLISHABLE_KEYS", "SUPABASE_ANON_KEY");
  const serviceKey = keyFromEnvironment(env, "SUPABASE_SECRET_KEYS", "SUPABASE_SERVICE_ROLE_KEY");
  const personaKey = envValue(env, "PERSONA_SANDBOX_API_KEY");
  const templateID = envValue(env, "PERSONA_BUSINESS_VERIFICATION_TEMPLATE_ID");
  if (!publishableKey || !serviceKey
      || !/^persona_sandbox_[A-Za-z0-9_-]{16,}$/.test(personaKey)
      || !templatePattern.test(templateID)) return { configurationError: true };
  return {
    supabaseURL: new URL(supabaseURL).origin,
    publishableKey,
    serviceKey,
    personaKey,
    templateID,
    route: sandboxRoute,
  };
}

function webhookConfig(env, mode) {
  if (mode === "production") return productionConfig(env, true);
  if (mode !== "sandbox") return { disabled: true };
  const supabaseURL = envValue(env, "SUPABASE_URL");
  if (!personaBusinessVerificationTargetAllowed({
    enabled: envValue(env, "COSIGN_PERSONA_BUSINESS_VERIFICATION_ENABLED"),
    mode: envValue(env, "COSIGN_PERSONA_BUSINESS_VERIFICATION_MODE"),
    backendEnvironment: envValue(env, "COSIGN_BACKEND_ENV"),
    supabaseURL,
  })) return { disabled: true };

  const serviceKey = keyFromEnvironment(env, "SUPABASE_SECRET_KEYS", "SUPABASE_SERVICE_ROLE_KEY");
  const personaKey = envValue(env, "PERSONA_SANDBOX_API_KEY");
  const templateID = envValue(env, "PERSONA_BUSINESS_VERIFICATION_TEMPLATE_ID");
  const secrets = webhookSecrets(env);
  if (!serviceKey || !/^persona_sandbox_[A-Za-z0-9_-]{16,}$/.test(personaKey)
      || !templatePattern.test(templateID) || secrets.length === 0) {
    return { configurationError: true };
  }
  return {
    supabaseURL: new URL(supabaseURL).origin,
    serviceKey,
    templateID,
    secrets,
    route: sandboxRoute,
  };
}

function webhookSecrets(env, prefix = "PERSONA_BUSINESS_VERIFICATION_WEBHOOK") {
  const configured = envValue(env, `${prefix}_SECRETS`);
  if (configured) {
    try {
      const parsed = JSON.parse(configured);
      if (Array.isArray(parsed)) {
        return parsed.filter((value) => typeof value === "string" && value.length >= 32);
      }
    } catch {
      return [];
    }
  }
  const single = envValue(env, `${prefix}_SECRET`);
  return single.length >= 32 ? [single] : [];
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

function bearerToken(request) {
  const header = request.headers.get("authorization") ?? "";
  if (header.length > 8192) return null;
  return /^Bearer\s+([^\s]+)$/i.exec(header)?.[1] ?? null;
}

function rpcHeaders(config, accessToken) {
  const headers = {
    apikey: accessToken ? config.publishableKey : config.serviceKey,
    "Content-Type": "application/json",
    "Content-Profile": "public",
    "Accept-Profile": "public",
  };
  if (accessToken) {
    headers.Authorization = `Bearer ${accessToken}`;
  } else if (!config.serviceKey.startsWith("sb_secret_")) {
    headers.Authorization = `Bearer ${config.serviceKey}`;
  }
  return headers;
}

async function verifiedUser({ config, accessToken, fetcher }) {
  const response = await fetcher(`${config.supabaseURL}/auth/v1/user`, {
    method: "GET",
    headers: { apikey: config.publishableKey, Authorization: `Bearer ${accessToken}` },
    redirect: "error",
    signal: AbortSignal.timeout(10_000),
  });
  const user = await response.json().catch(() => null);
  return response.ok && uuidPattern.test(user?.id ?? "") ? user.id : null;
}

async function callRPC({ config, name, body, fetcher, accessToken, expectsVoid = false }) {
  const response = await fetcher(`${config.supabaseURL}/rest/v1/rpc/${name}`, {
    method: "POST",
    headers: rpcHeaders(config, accessToken),
    body: JSON.stringify(body),
    redirect: "error",
    signal: AbortSignal.timeout(10_000),
  });
  if (!response.ok) {
    const payload = await response.json().catch(() => null);
    const error = new Error("supabase_rpc_unavailable");
    error.rpcCode = payload?.code;
    error.rpcMessage = payload?.message;
    throw error;
  }
  if (response.status === 204) return !config.production || expectsVoid ? true : null;
  const result = config.production ? await response.json() : await response.json().catch(() => null);
  return result === null && (!config.production || expectsVoid) ? true : result;
}

async function readRequestText(request, maximum, production) {
  if (!production) return await request.text();
  const stream = request.body?.getReader();
  if (!stream) return "";
  const decoder = new TextDecoder("utf-8", { fatal: true, ignoreBOM: true });
  let text = "";
  let bytes = 0;
  try {
    while (true) {
      const { value, done } = await stream.read();
      if (done) return text + decoder.decode();
      bytes += value.byteLength;
      if (bytes > maximum) {
        try { await stream.cancel(); } catch { /* The stream may be closed. */ }
        return null;
      }
      text += decoder.decode(value, { stream: true });
    }
  } finally {
    stream.releaseLock();
  }
}

async function parseStartRequest(request, production) {
  if (!/^application\/json(?:\s*;|$)/i.test(request.headers.get("content-type") ?? "")) {
    return { error: "unsupported_media_type" };
  }
  const length = request.headers.get("content-length");
  if (length !== null && Number.isFinite(Number(length)) && Number(length) > maxRequestBytes) {
    return { error: "invalid_request" };
  }
  let raw;
  try { raw = await readRequestText(request, maxRequestBytes, production); } catch { return { error: "invalid_request" }; }
  if (raw === null || new TextEncoder().encode(raw).byteLength > maxRequestBytes) return { error: "invalid_request" };
  try {
    const body = JSON.parse(raw);
    if (!body || typeof body !== "object" || Array.isArray(body)
        || Object.keys(body).some((key) => !["workspace_id", "request_id"].includes(key))
        || !uuidPattern.test(body.workspace_id ?? "")
        || !uuidPattern.test(body.request_id ?? "")) return { error: "invalid_request" };
    return { workspaceID: body.workspace_id.toLowerCase(), requestID: body.request_id.toLowerCase() };
  } catch {
    return { error: "invalid_request" };
  }
}

function personaHeaders(config, idempotencyKey) {
  return {
    Authorization: `Bearer ${config.personaKey}`,
    "Content-Type": "application/json",
    Accept: "application/json",
    "Persona-Version": personaVersion,
    "Idempotency-Key": idempotencyKey,
  };
}

function validHostedURL(value) {
  if (typeof value !== "string" || value.length > 2048) return null;
  try {
    const url = new URL(value);
    const rawAuthority = /^https:\/\/([^/?#]+)/i.exec(value)?.[1]?.toLowerCase();
    return url.protocol === "https:" && personaHostedAuthorities.has(rawAuthority)
      && url.hostname === rawAuthority && !url.port && !value.includes("#")
      && url.pathname === "/verify" && url.search.length > 0
      && !url.username && !url.password ? url.toString() : null;
  } catch {
    return null;
  }
}

function timestampMilliseconds(value) {
  return typeof value === "string" && timestampPattern.test(value) ? Date.parse(value) : NaN;
}

async function findCreatedInquiry({ config, referenceID, createdAfter, fetcher }) {
  const url = new URL("/api/v1/inquiries", personaOrigin);
  url.searchParams.set("filter[reference-id]", referenceID);
  url.searchParams.set("fields[inquiry]", "reference-id,created-at,status,inquiry-template");
  url.searchParams.set("page[size]", String(inquiryPageSize));
  const seen = new Set();
  let lastCreatedAt = Infinity;
  let match = null;
  for (let page = 0; page < maxInquiryPages; page += 1) {
    const response = await fetcher(url.toString(), {
      method: "GET",
      headers: {
        Authorization: `Bearer ${config.personaKey}`,
        Accept: "application/json",
        "Persona-Version": personaVersion,
      },
      redirect: "error",
      signal: AbortSignal.timeout(5_000),
    });
    if (!response.ok) throw new Error("persona_inquiry_list_unavailable");
    const payload = await response.json();
    const rows = payload?.data;
    const next = payload?.links?.next;
    if (!Array.isArray(rows) || rows.length > inquiryPageSize
        || (next !== null && (typeof next !== "string" || !next || !rows.length))) {
      throw new Error("invalid_persona_inquiry_page");
    }
    for (const row of rows) {
      const id = row?.id;
      const attrs = row?.attributes;
      const template = row?.relationships?.["inquiry-template"]?.data;
      const time = timestampMilliseconds(attrs?.["created-at"]);
      if (row?.type !== "inquiry" || !inquiryPattern.test(id ?? "") || seen.has(id)
          || attrs?.["reference-id"] !== referenceID || !Number.isFinite(time) || time > lastCreatedAt
          || template?.type !== "inquiry-template" || !templatePattern.test(template.id ?? "")
          || typeof attrs.status !== "string" || !attrs.status) {
        throw new Error("invalid_persona_inquiry");
      }
      seen.add(id);
      lastCreatedAt = time;
      if (template.id !== config.templateID || time < createdAfter) {
        if (config.production) throw new Error("unexpected_persona_inquiry_at_attempt");
        continue;
      }
      if (match) throw new Error("ambiguous_persona_inquiry");
      match = { inquiryID: id, createdAt: attrs["created-at"], status: attrs.status };
    }
    if (next === null || lastCreatedAt < createdAfter) return match;
    // Persona pages newest first. Build the next scoped request locally;
    // provider pagination URLs must never receive the API credential.
    url.searchParams.set("page[after]", rows.at(-1).id);
  }
  throw new Error("persona_inquiry_paging_incomplete");
}

async function createInquiryLink({ config, reservation, referenceID, fetcher }) {
  const idempotencyKey = `cosign_brand_verification_create_${reservation.attempt_id}`;
  const response = await fetcher(`${personaOrigin}/api/v1/inquiries`, {
    method: "POST",
    headers: personaHeaders(config, idempotencyKey),
    body: JSON.stringify({
      data: { attributes: {
        "inquiry-template-id": config.templateID,
        "reference-id": referenceID,
      } },
    }),
    redirect: "error",
    signal: AbortSignal.timeout(15_000),
  });
  if (!response.ok) return null;
  const value = await response.json().catch(() => null);
  const inquiry = value?.data;
  const inquiryID = inquiry?.id;
  const createdAt = inquiry?.attributes?.["created-at"];
  const hostedURL = validHostedURL(value?.meta?.["one-time-link"]);
  if (!inquiryPattern.test(inquiryID ?? "") || !hostedURL
      || typeof createdAt !== "string" || !Number.isFinite(Date.parse(createdAt))) return null;
  const template = inquiry.relationships?.["inquiry-template"]?.data;
  if (config.production && (inquiry.type !== "inquiry" || inquiry.attributes?.["reference-id"] !== referenceID
      || template?.type !== "inquiry-template" || template.id !== config.templateID
      || !Number.isFinite(timestampMilliseconds(createdAt)))) return null;
  return { inquiryID, createdAt, hostedURL };
}

async function bindInquiry({ config, reservation, userID, inquiry, fetcher }) {
  const bound = await callRPC({
    config,
    name: config.route.bind,
    body: {
      p_attempt_id: reservation.attempt_id,
      p_actor_user_id: userID,
      p_provider_reference: inquiry.inquiryID,
      p_provider_created_at: inquiry.createdAt,
    },
    fetcher,
  });
  return bound === true || (Array.isArray(bound) && (!config.production || bound.length === 1) && bound[0] === true);
}

async function reactivateInquiry({ config, reservation, requestID, inquiryID, fetcher }) {
  const key = `cosign_brand_verification_reactivate_${reservation.attempt_id}_${requestID}`;
  const response = await fetcher(`${personaOrigin}/api/v1/inquiries/${inquiryID}/resume`, {
    method: "POST",
    headers: personaHeaders(config, key),
    body: "{}",
    redirect: "error",
    signal: AbortSignal.timeout(10_000),
  });
  return response.ok;
}

async function resumeInquiryLink({ config, reservation, requestID, fetcher }) {
  if (!inquiryPattern.test(reservation.provider_reference ?? "")) return null;
  const idempotencyKey = `cosign_brand_verification_resume_${reservation.attempt_id}_${requestID}`;
  const response = await fetcher(
    `${personaOrigin}/api/v1/inquiries/${encodeURIComponent(reservation.provider_reference)}/generate-one-time-link`,
    {
      method: "POST",
      headers: personaHeaders(config, idempotencyKey),
      body: "{}",
      redirect: "error",
      signal: AbortSignal.timeout(15_000),
    },
  );
  if (!response.ok) return null;
  const value = await response.json().catch(() => null);
  return validHostedURL(value?.meta?.["one-time-link"]);
}

export function createPersonaBusinessVerificationStartHandler({
  env, mode = "sandbox", fetcher = fetch, now = Date.now,
}) {
  return async (request) => {
    const config = runtimeConfig(env, mode);
    if (config.disabled) return jsonResponse(404, { error: "not_found" });
    if (config.configurationError) return jsonResponse(503, { error: "verification_not_configured" });
    if (request.method !== "POST") return jsonResponse(405, { error: "method_not_allowed" });
    const parsed = await parseStartRequest(request, config.production);
    if (parsed.error === "unsupported_media_type") return jsonResponse(415, { error: parsed.error });
    if (parsed.error) return jsonResponse(400, { error: parsed.error });

    const accessToken = bearerToken(request);
    if (!accessToken) return jsonResponse(401, { error: "authentication_required" });
    let userID;
    try { userID = await verifiedUser({ config, accessToken, fetcher }); } catch { userID = null; }
    if (!userID) return jsonResponse(401, { error: "authentication_required" });

    let reservation;
    let reservationError;
    try {
      const rows = await callRPC({
        config,
        name: config.route.reserve,
        body: {
          p_workspace_id: parsed.workspaceID,
          p_actor_user_id: userID,
          p_request_id: parsed.requestID,
          ...(config.production ? { p_template_id: config.templateID } : {}),
        },
        fetcher,
      });
      reservation = Array.isArray(rows) && (!config.production || rows.length === 1) ? rows[0] : null;
    } catch (error) {
      reservationError = error;
      reservation = null;
    }
    if (!reservation) {
      if (reservationError?.rpcCode === "42501"
          && reservationError?.rpcMessage === "brand_workspace_owner_required") {
        return jsonResponse(403, { error: "brand_workspace_owner_required" });
      }
      return jsonResponse(503, { error: "verification_temporarily_unavailable" });
    }
    if (reservation.attempt_status === "verified") {
      return jsonResponse(200, { ok: true, status: "verified" });
    }
    if (reservation.attempt_status === "rejected") {
      return jsonResponse(409, { error: "verification_attempt_rejected" });
    }
    if (reservation.attempt_status === "action_required") {
      return jsonResponse(409, { error: "verification_attempt_restart_required" });
    }
    if (reservation.attempt_status === "superseded") {
      return jsonResponse(409, { error: "verification_attempt_superseded" });
    }
    if (reservation.attempt_status === "under_review") {
      return jsonResponse(200, { ok: true, status: "under_review" });
    }
    if (!uuidPattern.test(reservation.attempt_id ?? "")
        || (config.production && (reservation.provider_reference
          ? reservation.attempt_status !== "pending" : reservation.attempt_status !== "creating"))) {
      return jsonResponse(503, { error: "verification_temporarily_unavailable" });
    }

    let hostedURL;
    let recovered = false;
    const referenceID = config.production ? reservation.attempt_id : parsed.workspaceID;
    try {
      if (reservation.provider_reference) {
        hostedURL = await resumeInquiryLink({
          config, reservation, requestID: parsed.requestID, fetcher,
        });
      } else if (reservation.attempt_status === "creating") {
        let anchor;
        try {
          anchor = await callRPC({
            config, name: config.route.anchor, fetcher,
            body: {
              p_workspace_id: parsed.workspaceID,
              p_actor_user_id: userID,
              p_attempt_id: reservation.attempt_id,
            },
          });
        } catch (error) {
          if (error?.rpcCode === "42501") {
            return jsonResponse(403, { error: "brand_workspace_owner_required" });
          }
          return jsonResponse(503, { error: "verification_temporarily_unavailable" });
        }
        const started = timestampMilliseconds(anchor);
        if (!Number.isFinite(started)) {
          return jsonResponse(503, { error: "verification_temporarily_unavailable" });
        }
        // Persona may report creation at whole-second precision.
        const prior = await findCreatedInquiry({
          config, referenceID, createdAfter: Math.floor(started / 1000) * 1000, fetcher,
        });
        if (prior) {
          if (prior.status === "expired" && !await reactivateInquiry({
            config, reservation, requestID: parsed.requestID, inquiryID: prior.inquiryID, fetcher,
          })) {
            return jsonResponse(502, { error: "verification_link_unavailable" });
          }
          recovered = await bindInquiry({ config, reservation, userID, inquiry: prior, fetcher });
          // A submitted inquiry binds for the signed webhook without a new link.
          const resumableStatuses = config.production
            ? ["created", "started", "pending", "expired"] : ["created", "pending", "expired"];
          if (recovered && resumableStatuses.includes(prior.status)) {
            hostedURL = await resumeInquiryLink({
              config, reservation: { ...reservation, provider_reference: prior.inquiryID },
              requestID: parsed.requestID, fetcher,
            });
          }
        } else {
          if (config.production) {
            // A missing inquiry after the safe replay window is not evidence it was never created.
            const age = now() - started;
            if (!Number.isFinite(age) || age < -10_000 || age >= productionCreationWindow) {
              return jsonResponse(503, { error: "verification_temporarily_unavailable" });
            }
          }
          const created = await createInquiryLink({
            config, reservation, referenceID, fetcher,
          });
          if (created && await bindInquiry({ config, reservation, userID, inquiry: created, fetcher })) {
            hostedURL = created.hostedURL;
          }
        }
      }
    } catch (error) {
      if (config.production && error?.rpcCode === "42501") {
        return jsonResponse(403, { error: "brand_workspace_owner_required" });
      }
      hostedURL = null;
    }
    if (!hostedURL && !recovered) return jsonResponse(502, { error: "verification_link_unavailable" });

    let current;
    try {
      const rows = await callRPC({
        config,
        name: config.route.status,
        body: { p_workspace_id: parsed.workspaceID },
        fetcher,
        accessToken,
      });
      current = Array.isArray(rows) && rows.length === 1 ? rows[0] : null;
    } catch (error) {
      if (error?.rpcCode === "42501") {
        return jsonResponse(403, { error: "brand_workspace_owner_required" });
      }
    }
    if ((current?.status === "verified" || current?.status === "under_review")
        && (!config.production || current.provider_code === config.route.providerCode)) {
      return jsonResponse(200, { ok: true, status: current.status });
    }
    if (current?.can_start === false) {
      return jsonResponse(403, { error: "brand_workspace_owner_required" });
    }
    if (current?.status !== "pending" || current.provider_code !== config.route.providerCode
        || current.can_start !== true) {
      return jsonResponse(503, { error: "verification_temporarily_unavailable" });
    }
    if (!hostedURL) return jsonResponse(502, { error: "verification_link_unavailable" });
    return jsonResponse(200, {
      ok: true,
      status: recovered || reservation.provider_reference ? "resumed" : "pending",
      hosted_url: hostedURL,
    });
  };
}

function hexBytes(value) {
  if (typeof value !== "string" || !/^[0-9a-f]{64}$/i.test(value)) return null;
  const bytes = new Uint8Array(32);
  for (let index = 0; index < 32; index += 1) {
    bytes[index] = Number.parseInt(value.slice(index * 2, index * 2 + 2), 16);
  }
  return bytes;
}

export async function verifyPersonaSignature(rawBody, signatureHeader, secrets, now = Date.now()) {
  if (typeof rawBody !== "string" || typeof signatureHeader !== "string"
      || signatureHeader.length > 4096 || !Array.isArray(secrets) || secrets.length === 0) return false;
  const currentSeconds = Math.floor(now / 1000);
  const pairs = signatureHeader.trim().split(/\s+/).filter(Boolean);
  if (pairs.length === 0 || pairs.length > 4) return false;
  const parsed = pairs.map((pair) => {
    const match = /^t=(\d{1,12}),v1=([0-9a-f]{64})$/i.exec(pair);
    if (!match) return null;
    const timestamp = Number(match[1]);
    if (!Number.isSafeInteger(timestamp) || Math.abs(currentSeconds - timestamp) > 300) return null;
    return { timestamp: match[1], signature: hexBytes(match[2]) };
  });
  if (parsed.some((item) => item === null)) return false;

  const encoder = new TextEncoder();
  for (const secret of secrets) {
    if (typeof secret !== "string" || secret.length < 32) continue;
    const key = await crypto.subtle.importKey(
      "raw", encoder.encode(secret), { name: "HMAC", hash: "SHA-256" }, false, ["verify"],
    );
    for (const item of parsed) {
      if (await crypto.subtle.verify(
        "HMAC", key, item.signature, encoder.encode(`${item.timestamp}.${rawBody}`),
      )) return true;
    }
  }
  return false;
}

function normalizedProviderEvent(body, config) {
  const event = body?.data;
  const envelope = event?.attributes;
  const inquiry = envelope?.payload?.data;
  const attrs = inquiry?.attributes;
  const eventID = event?.id;
  const eventName = envelope?.name;
  const occurredAt = envelope?.["created-at"];
  const template = inquiry?.relationships?.["inquiry-template"]?.data;
  const referenceID = attrs?.["reference-id"];
  const providerReference = inquiry?.id;
  if (typeof eventID !== "string" || !/^evt_[A-Za-z0-9]+$/.test(eventID)
      || typeof eventName !== "string" || !inquiryPattern.test(providerReference ?? "")
      || template?.id !== config.templateID || !uuidPattern.test(referenceID ?? "")
      || typeof occurredAt !== "string" || !Number.isFinite(Date.parse(occurredAt))) return null;

  const statusByEvent = {
    "inquiry.approved": ["approved", "verified"],
    "inquiry.declined": ["declined", "rejected"],
    "inquiry.marked-for-review": ["needs_review", "under_review"],
    "inquiry.expired": ["expired", "action_required"],
    "inquiry.failed": ["failed", "action_required"],
  };
  if (!Object.hasOwn(statusByEvent, eventName)) return { ignored: true };
  const [providerStatus, status] = statusByEvent[eventName];
  if (config.production && (event.type !== "event" || inquiry.type !== "inquiry"
      || template.type !== "inquiry-template" || attrs.status !== providerStatus
      || !Number.isFinite(timestampMilliseconds(occurredAt)))) return null;
  return {
    eventID,
    referenceID: referenceID.toLowerCase(),
    providerReference,
    status,
    occurredAt: new Date(occurredAt).toISOString(),
  };
}

export function createPersonaBusinessVerificationWebhookHandler({
  env, mode = "sandbox", fetcher = fetch, now = Date.now,
}) {
  return async (request) => {
    const config = webhookConfig(env, mode);
    if (config.disabled) return jsonResponse(404, { error: "not_found" });
    if (config.configurationError) return jsonResponse(503, { error: "verification_not_configured" });
    if (request.method !== "POST") return jsonResponse(405, { error: "method_not_allowed" });
    const length = request.headers.get("content-length");
    if (length !== null && Number.isFinite(Number(length)) && Number(length) > maxWebhookBytes) {
      return jsonResponse(413, { error: "invalid_request" });
    }
    let rawBody;
    try { rawBody = await readRequestText(request, maxWebhookBytes, config.production); }
    catch { return jsonResponse(400, { error: "invalid_request" }); }
    if (rawBody === null || new TextEncoder().encode(rawBody).byteLength > maxWebhookBytes) {
      return jsonResponse(413, { error: "invalid_request" });
    }
    if (!await verifyPersonaSignature(
      rawBody,
      request.headers.get("persona-signature"),
      config.secrets,
      now(),
    )) return jsonResponse(401, { error: "invalid_signature" });

    let body;
    try { body = JSON.parse(rawBody); } catch { return jsonResponse(400, { error: "invalid_request" }); }
    const event = normalizedProviderEvent(body, config);
    if (!event) return jsonResponse(400, { error: "invalid_event" });
    if (event.ignored) return jsonResponse(200, { ok: true, ignored: true });

    const digest = new Uint8Array(await crypto.subtle.digest(
      "SHA-256", new TextEncoder().encode(rawBody),
    ));
    const payloadHash = Array.from(digest, (byte) => byte.toString(16).padStart(2, "0")).join("");
    let result;
    try {
      result = await callRPC({
        config,
        name: config.route.recordEvent,
        body: {
          p_provider_event_id: event.eventID,
          ...(config.production
            ? { p_attempt_id: event.referenceID, p_template_id: config.templateID }
            : { p_workspace_id: event.referenceID }),
          p_provider_reference: event.providerReference,
          p_status: event.status,
          p_provider_occurred_at: event.occurredAt,
          p_payload_sha256: payloadHash,
        },
        fetcher,
        expectsVoid: true,
      });
    } catch { result = null; }
    if (result === null) return jsonResponse(503, { error: "event_processing_unavailable" });
    return jsonResponse(200, { ok: true });
  };
}
