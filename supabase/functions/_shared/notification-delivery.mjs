const emailPattern = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;
const stagingSupabaseHost = "uezrfdruqotvwzlzglqi.supabase.co";
const productionSupabaseHost = "hecmarjdbxnconcipnxp.supabase.co";
const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;

/**
 * Fail closed unless delivery is explicitly enabled for the matching backend.
 * Both environments are pinned to their one known Supabase project rather
 * than accepting an arbitrary host or non-default port.
 */
export function isNotificationDeliveryTargetAllowed({
  enabled, backendEnvironment, supabaseURL,
}) {
  if (enabled !== true || typeof backendEnvironment !== "string"
      || typeof supabaseURL !== "string") return false;
  let parsed;
  try {
    parsed = new URL(supabaseURL);
  } catch {
    return false;
  }
  if (parsed.protocol !== "https:" || parsed.username || parsed.password || parsed.port
      || parsed.pathname !== "/" || parsed.search || parsed.hash) return false;
  if (backendEnvironment === "staging") {
    return parsed.hostname === stagingSupabaseHost;
  }
  return backendEnvironment === "production"
    && parsed.hostname === productionSupabaseHost;
}

function escapeHTML(value) {
  return value.replace(/[&<>"']/g, (character) => ({
    "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;",
  })[character] ?? character);
}

/**
 * Build generic notification copy. Content, recipient IDs, private paths, and
 * message previews intentionally never enter the provider payload.
 */
export function buildGenericNotificationEmail({
  email, siteOrigin, from, senderName, idempotencyKey,
}) {
  if (typeof email !== "string" || !emailPattern.test(email)
      || typeof from !== "string" || !emailPattern.test(from)
      || typeof senderName !== "string" || !senderName.trim()
      || /[\r\n]/.test(senderName)
      || typeof idempotencyKey !== "string" || !uuidPattern.test(idempotencyKey)) return null;

  let origin;
  try {
    const parsed = new URL(siteOrigin);
    if (parsed.protocol !== "https:" || parsed.username || parsed.password
        || parsed.pathname !== "/" || parsed.search || parsed.hash) return null;
    origin = parsed.origin;
  } catch {
    return null;
  }

  const link = new URL("/app", origin).toString();
  const safeLink = escapeHTML(link);
  const safeSenderName = senderName.trim();
  const subject = "You have a new Cosign update";
  const textContent = `There is a new update waiting in Cosign. Sign in to view it:\n\n${link}`;
  const htmlContent = `<p>There is a new update waiting in Cosign.</p><p><a href="${safeLink}">Sign in to view it</a></p>`;

  return {
    sender: { email: from, name: safeSenderName },
    to: [{ email }],
    replyTo: { email: "support@join-cosign.com", name: "Cosign Support" },
    headers: { idempotencyKey },
    subject,
    textContent,
    htmlContent,
  };
}

/**
 * Return a stable, opaque UUIDv4-shaped key for Brevo's 30-minute
 * idempotency window. Deriving it from the private outbox job id means every
 * retry uses the same key without placing that database id in the email.
 */
export async function notificationEmailIdempotencyKey(jobID) {
  if (typeof jobID !== "string" || !uuidPattern.test(jobID)) return null;
  const input = new TextEncoder().encode(`cosign:notification-email:v1:${jobID.toLowerCase()}`);
  const digest = new Uint8Array(await crypto.subtle.digest("SHA-256", input));
  const bytes = digest.slice(0, 16);
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  const hex = [...bytes].map((byte) => byte.toString(16).padStart(2, "0")).join("");
  return `${hex.slice(0, 8)}-${hex.slice(8, 12)}-${hex.slice(12, 16)}-${hex.slice(16, 20)}-${hex.slice(20)}`;
}

export function classifyProviderStatus(status) {
  if (Number.isInteger(status) && status >= 200 && status < 300) {
    return { outcome: "delivered", errorCode: null };
  }
  if (status === 408) return { outcome: "retry", errorCode: "timeout" };
  if (status === 429) return { outcome: "retry", errorCode: "rate_limited" };
  if (status >= 500 && status <= 599) {
    return { outcome: "retry", errorCode: "provider_unavailable" };
  }
  return { outcome: "failed", errorCode: "provider_rejected" };
}

/**
 * Brevo reports an idempotency-key replay as duplicate_parameter. Since the
 * key is unique per outbox job and only this worker creates it, that response
 * means a previous attempt was already accepted within Brevo's TTL.
 */
export function classifyProviderResponse(status, body) {
  if (body && typeof body === "object" && !Array.isArray(body)
      && body.code === "duplicate_parameter") {
    return { outcome: "delivered", errorCode: null };
  }
  return classifyProviderStatus(status);
}

/** Send one generic notification through Brevo without logging provider data. */
export async function sendBrevoNotificationEmail({ payload, apiKey, fetcher = fetch }) {
  try {
    const response = await fetcher("https://api.brevo.com/v3/smtp/email", {
      method: "POST",
      headers: { "api-key": apiKey, "Content-Type": "application/json" },
      body: JSON.stringify(payload),
      signal: AbortSignal.timeout(10_000),
    });
    const errorBody = response.ok ? null : await response.json().catch(() => null);
    return classifyProviderResponse(response.status, errorBody);
  } catch (error) {
    const timedOut = error instanceof DOMException
      && (error.name === "TimeoutError" || error.name === "AbortError");
    return {
      outcome: "retry",
      errorCode: timedOut ? "timeout" : "network_error",
    };
  }
}

export async function matchesWorkerSecret(candidate, expected) {
  if (typeof candidate !== "string" || typeof expected !== "string"
      || expected.length < 32) return false;
  const encoder = new TextEncoder();
  const [candidateHash, expectedHash] = await Promise.all([
    crypto.subtle.digest("SHA-256", encoder.encode(candidate)),
    crypto.subtle.digest("SHA-256", encoder.encode(expected)),
  ]);
  const left = new Uint8Array(candidateHash);
  const right = new Uint8Array(expectedHash);
  let difference = 0;
  for (let index = 0; index < left.length; index += 1) {
    difference |= left[index] ^ right[index];
  }
  return difference === 0;
}
