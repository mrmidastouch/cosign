export const maximumBodyBytes = 256 * 1024;
const signatureToleranceSeconds = 300;

export function envValue(env, key) {
  const value = env?.[key];
  return typeof value === "string" ? value.trim() : "";
}

export function isWebhookSecret(value) {
  return typeof value === "string" && value.startsWith("whsec_")
    && value.length >= 32 && /^[\x21-\x7e]+$/.test(value);
}

export function configuredServiceKey(env) {
  for (const [collectionName, legacyName] of [
    ["SUPABASE_SECRET_KEYS", "SUPABASE_SERVICE_ROLE_KEY"],
    ["SUPABASE_PUBLISHABLE_KEYS", "SUPABASE_ANON_KEY"],
  ]) {
    const value = envValue(env, collectionName);
    if (value) {
      try {
        const parsed = JSON.parse(value);
        if (typeof parsed?.default === "string" && parsed.default.trim()) {
          if (collectionName === "SUPABASE_SECRET_KEYS") return parsed.default.trim();
        }
      } catch {
        if (collectionName === "SUPABASE_SECRET_KEYS" && value.startsWith("sb_secret_")) {
          return value;
        }
      }
    }
    const legacy = envValue(env, legacyName);
    if (legacy && collectionName === "SUPABASE_SECRET_KEYS") return legacy;
  }
  return null;
}

function signatureParts(value) {
  if (typeof value !== "string" || value.length > 8192) return null;
  let timestamp = null;
  const signatures = [];
  for (const part of value.split(",")) {
    const separator = part.indexOf("=");
    if (separator < 1) return null;
    const name = part.slice(0, separator).trim();
    const fieldValue = part.slice(separator + 1).trim();
    if (name === "t") {
      if (timestamp !== null || !/^\d{1,12}$/.test(fieldValue)) return null;
      timestamp = Number(fieldValue);
    } else if (name === "v1") {
      if (!/^[0-9a-f]{64}$/i.test(fieldValue)) return null;
      signatures.push(fieldValue.toLowerCase());
    }
  }
  if (!Number.isSafeInteger(timestamp) || signatures.length === 0) return null;
  return { timestamp, signatures };
}

function bytesFromHex(value) {
  const bytes = new Uint8Array(value.length / 2);
  for (let index = 0; index < bytes.length; index += 1) {
    bytes[index] = Number.parseInt(value.slice(index * 2, index * 2 + 2), 16);
  }
  return bytes;
}

function constantTimeEqual(left, right) {
  if (left.length !== right.length) return false;
  let difference = 0;
  for (let index = 0; index < left.length; index += 1) difference |= left[index] ^ right[index];
  return difference === 0;
}

export async function verifyStripeSignature({
  payload,
  signatureHeader,
  webhookSecret,
  now = Date.now(),
  toleranceSeconds = signatureToleranceSeconds,
}) {
  if (typeof payload !== "string" || !isWebhookSecret(webhookSecret)
      || !Number.isSafeInteger(now) || !Number.isSafeInteger(toleranceSeconds)
      || toleranceSeconds < 1 || toleranceSeconds > 600) return false;
  const parsed = signatureParts(signatureHeader);
  if (!parsed || Math.abs(Math.floor(now / 1000) - parsed.timestamp) > toleranceSeconds) {
    return false;
  }
  const key = await crypto.subtle.importKey(
    "raw",
    new TextEncoder().encode(webhookSecret),
    { name: "HMAC", hash: "SHA-256" },
    false,
    ["sign"],
  );
  const signed = new TextEncoder().encode(`${parsed.timestamp}.${payload}`);
  const expected = new Uint8Array(await crypto.subtle.sign("HMAC", key, signed));
  return parsed.signatures.some((signature) => constantTimeEqual(expected, bytesFromHex(signature)));
}

export async function sha256Hex(value) {
  const digest = new Uint8Array(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(value)));
  return [...digest].map((byte) => byte.toString(16).padStart(2, "0")).join("");
}

export function jsonResponse(status, body) {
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

export async function readBoundedPayload(request) {
  let reader;
  try {
    reader = request.body?.getReader();
  } catch {
    return { invalid: true };
  }
  if (!reader) return { payload: "" };

  const chunks = [];
  let byteLength = 0;
  try {
    while (true) {
      const { done, value } = await reader.read();
      if (done) break;
      if (!(value instanceof Uint8Array)) {
        try { await reader.cancel(); } catch { /* The stream may already be closing. */ }
        return { invalid: true };
      }
      byteLength += value.byteLength;
      if (byteLength > maximumBodyBytes) {
        try { await reader.cancel(); } catch { /* The stream may already be closing. */ }
        return { tooLarge: true };
      }
      chunks.push(value);
    }
  } catch {
    try { await reader.cancel(); } catch { /* The stream may already be closing. */ }
    return { invalid: true };
  } finally {
    try { reader.releaseLock(); } catch { /* Ignore a stream that failed while reading. */ }
  }

  const bytes = new Uint8Array(byteLength);
  let offset = 0;
  for (const chunk of chunks) {
    bytes.set(chunk, offset);
    offset += chunk.byteLength;
  }
  try {
    return { payload: new TextDecoder("utf-8", { fatal: true, ignoreBOM: true }).decode(bytes) };
  } catch {
    return { invalid: true };
  }
}

export function serviceHeaders(config) {
  const headers = {
    apikey: config.serviceKey,
    "Content-Type": "application/json",
    "Content-Profile": "public",
    "Accept-Profile": "public",
  };
  if (!config.serviceKey.startsWith("sb_secret_")) headers.Authorization = `Bearer ${config.serviceKey}`;
  return headers;
}
