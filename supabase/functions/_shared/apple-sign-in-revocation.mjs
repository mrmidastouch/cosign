import { isPinnedStagingTarget, readBoundedRequestBody } from "./account-deletion-worker.mjs";

const appleOrigin = "https://appleid.apple.com";
const nativeClientID = "com.join-cosign.ios";
const appleTeamID = "DFJXDBVT57";
const timeLimit = 8_000;
const uuid = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;
const appleSubject = /^[\x21-\x7e]{1,512}$/;
const opaqueToken = /^[\x21-\x7e]{1,4096}$/;

function decodeBase64(value) {
  const raw = atob(value.replaceAll("-", "+").replaceAll("_", "/"));
  return Uint8Array.from(raw, (character) => character.charCodeAt(0));
}

function encodeBase64URL(bytes) {
  return btoa(String.fromCharCode(...bytes)).replaceAll("+", "-").replaceAll("/", "_").replace(/=+$/, "");
}

function jwtParts(token) {
  if (typeof token !== "string" || token.length > 16_384) return null;
  const parts = token.split(".");
  if (parts.length !== 3 || parts.some((part) => !/^[A-Za-z0-9_-]+$/.test(part))) return null;
  try {
    const utf8 = new TextDecoder("utf-8", { fatal: true });
    return {
      header: JSON.parse(utf8.decode(decodeBase64(parts[0]))),
      claims: JSON.parse(utf8.decode(decodeBase64(parts[1]))),
      signingInput: new TextEncoder().encode(`${parts[0]}.${parts[1]}`),
      signature: decodeBase64(parts[2]),
    };
  } catch {
    return null;
  }
}

function configuredKey(env, variable, legacy) {
  const raw = env(variable);
  if (raw?.startsWith("sb_")) return raw;
  if (raw) {
    try {
      const value = JSON.parse(raw)?.default;
      if (typeof value === "string" && value) return value;
    } catch { return null; }
  }
  return env(legacy) ?? null;
}

function post(url, headers, body) {
  return { url, options: { method: "POST", headers, body, redirect: "error", signal: AbortSignal.timeout(timeLimit) } };
}

async function responseJSON(response, maxBytes = 65_536) {
  return JSON.parse(await readBoundedRequestBody(response, maxBytes));
}

export async function appleRevocationConfiguration(env, now = Date.now()) {
  if (!isPinnedStagingTarget(env("COSIGN_BACKEND_ENV"), env("SUPABASE_URL"))) return null;
  const clientSecret = env("COSIGN_APPLE_SIGN_IN_CLIENT_SECRET");
  const signedSecret = jwtParts(clientSecret);
  const currentSeconds = Math.floor(now / 1_000);
  const claims = signedSecret?.claims;
  if (signedSecret?.header?.alg !== "ES256" || signedSecret.signature.byteLength !== 64
      || !/^[A-Z0-9]{10}$/.test(signedSecret?.header?.kid ?? "")
      || claims?.iss !== appleTeamID || claims?.aud !== appleOrigin || claims?.sub !== nativeClientID
      || !Number.isSafeInteger(claims?.iat) || !Number.isSafeInteger(claims?.exp)
      || claims.iat > currentSeconds + 60 || claims.exp <= currentSeconds || claims.exp <= claims.iat) return null;

  try {
    const keyBytes = decodeBase64(env("COSIGN_APPLE_REVOCATION_ENCRYPTION_KEY") ?? "");
    if (keyBytes.byteLength !== 32) return null;
    const encryptionKey = await crypto.subtle.importKey("raw", keyBytes, "AES-GCM", false, ["encrypt", "decrypt"]);
    return { clientSecret, encryptionKey };
  } catch {
    return null;
  }
}

async function appleForm(fetchImplementation, path, config, fields) {
  const { url, options } = post(`${appleOrigin}${path}`, {
    "Content-Type": "application/x-www-form-urlencoded",
    "Cache-Control": "no-store",
  }, new URLSearchParams({ client_id: nativeClientID, client_secret: config.clientSecret, ...fields }));
  return await fetchImplementation(url, options);
}

async function verifiedAppleSubject(fetchImplementation, token, now) {
  const jwt = jwtParts(token);
  const currentSeconds = Math.floor(now / 1_000);
  const claims = jwt?.claims;
  const keyID = jwt?.header?.kid;
  if (jwt?.header?.alg !== "RS256" || typeof keyID !== "string" || !/^[A-Za-z0-9_-]{1,64}$/.test(keyID)
      || claims?.iss !== appleOrigin || claims?.aud !== nativeClientID
      || typeof claims?.sub !== "string" || !appleSubject.test(claims.sub)
      || !Number.isSafeInteger(claims.iat) || !Number.isSafeInteger(claims.exp)
      || claims.iat > currentSeconds + 60 || claims.iat < currentSeconds - 600
      || claims.exp <= currentSeconds || claims.exp <= claims.iat) return null;

  const response = await fetchImplementation(`${appleOrigin}/auth/keys`, {
    redirect: "error", signal: AbortSignal.timeout(timeLimit),
  });
  if (response.status !== 200) return null;
  const { keys } = await responseJSON(response);
  if (!Array.isArray(keys) || keys.length > 64) return null;
  const matches = keys.filter((key) => key?.kid === keyID && key?.kty === "RSA"
    && key?.alg === "RS256" && key?.use === "sig");
  if (matches.length !== 1) return null;
  const { kty, n, e, alg } = matches[0];
  const publicKey = await crypto.subtle.importKey("jwk", { kty, n, e, alg }, {
    name: "RSASSA-PKCS1-v1_5", hash: "SHA-256",
  }, false, ["verify"]);
  const verified = await crypto.subtle.verify("RSASSA-PKCS1-v1_5", publicKey, jwt.signature, jwt.signingInput);
  return verified ? claims.sub : null;
}

function binding(ownerID, subject, credentialID) {
  return new TextEncoder().encode(JSON.stringify(["v1", nativeClientID, ownerID.toLowerCase(), subject, credentialID.toLowerCase()]));
}

async function encryptedCredential(config, ownerID, subject, refreshToken) {
  const credentialID = crypto.randomUUID();
  const iv = crypto.getRandomValues(new Uint8Array(12));
  const ciphertext = await crypto.subtle.encrypt({
    name: "AES-GCM", iv, additionalData: binding(ownerID, subject, credentialID),
  }, config.encryptionKey, new TextEncoder().encode(refreshToken));
  return {
    credential_id: credentialID,
    apple_subject: subject,
    encrypted_refresh_token: `v1.${encodeBase64URL(iv)}.${encodeBase64URL(new Uint8Array(ciphertext))}`,
  };
}

export async function revokeAppleSignInCredential({ config, ownerID, credential, fetchImplementation = fetch }) {
  const { credential_id: credentialID, apple_subject: subject, encrypted_refresh_token: sealed } = credential ?? {};
  if (!config || typeof ownerID !== "string" || !uuid.test(ownerID)
      || typeof credentialID !== "string" || !uuid.test(credentialID)
      || typeof subject !== "string" || !appleSubject.test(subject)
      || typeof sealed !== "string" || sealed.length > 6_000) throw new Error("apple_revocation_unavailable");
  const parts = sealed.split(".");
  if (parts.length !== 3 || parts[0] !== "v1" || !/^[A-Za-z0-9_-]{16}$/.test(parts[1])
      || !/^[A-Za-z0-9_-]+$/.test(parts[2])) throw new Error("apple_revocation_unavailable");

  const tokenBytes = await crypto.subtle.decrypt({
    name: "AES-GCM", iv: decodeBase64(parts[1]), additionalData: binding(ownerID, subject, credentialID),
  }, config.encryptionKey, decodeBase64(parts[2]));
  const token = new TextDecoder("utf-8", { fatal: true }).decode(tokenBytes);
  if (!opaqueToken.test(token)) throw new Error("apple_revocation_unavailable");
  const response = await appleForm(fetchImplementation, "/auth/revoke", config, { token, token_type_hint: "refresh_token" });
  if (response.status !== 200) throw new Error("apple_revocation_unavailable");
}

function json(status, data) {
  return new Response(JSON.stringify(data), {
    status, headers: { "Cache-Control": "no-store", "Content-Type": "application/json; charset=utf-8" },
  });
}

function trustedAppleIdentity(user) {
  if (typeof user?.id !== "string" || !uuid.test(user.id) || !Array.isArray(user.identities)) return null;
  const apple = user.identities.filter((identity) => identity?.provider === "apple" && identity?.user_id === user.id);
  if (apple.length !== 1) return null;
  // GoTrue exposes the verified provider_id as `id` on an Auth identity.
  const subject = apple[0].id;
  const metadataSubject = apple[0].identity_data?.sub;
  if (typeof subject !== "string" || !appleSubject.test(subject)
      || (metadataSubject !== undefined && metadataSubject !== subject)) return null;
  return { ownerID: user.id, subject };
}

export function createAppleRevocationCaptureHandler({ env, fetchImplementation = fetch, now = Date.now }) {
  return async (request) => {
    if (request.method !== "POST") return json(405, { error: "method_not_allowed" });
    if (request.headers.has("origin")) return json(403, { error: "forbidden" });
    if (env("COSIGN_APPLE_SIGN_IN_CAPTURE_ENABLED") !== "true") return json(503, { error: "unavailable" });
    const bearer = request.headers.get("authorization");
    if (typeof bearer !== "string" || bearer.length > 16_384 || !/^Bearer [A-Za-z0-9._-]+$/i.test(bearer)) {
      return json(401, { error: "authentication_required" });
    }

    let code;
    try {
      const body = await responseJSON(request, 8_256);
      code = body?.authorization_code;
      if (Object.keys(body).length !== 1 || typeof code !== "string" || !opaqueToken.test(code)) {
        return json(400, { error: "invalid_request" });
      }
    } catch {
      return json(400, { error: "invalid_request" });
    }

    const config = await appleRevocationConfiguration(env, now());
    const publishableKey = configuredKey(env, "SUPABASE_PUBLISHABLE_KEYS", "SUPABASE_ANON_KEY");
    const serviceKey = configuredKey(env, "SUPABASE_SECRET_KEYS", "SUPABASE_SERVICE_ROLE_KEY");
    if (!config || !publishableKey || !serviceKey) return json(503, { error: "unavailable" });
    const supabaseURL = new URL(env("SUPABASE_URL")).origin;

    try {
      const auth = await fetchImplementation(`${supabaseURL}/auth/v1/user`, {
        headers: { apikey: publishableKey, Authorization: bearer },
        redirect: "error", signal: AbortSignal.timeout(timeLimit),
      });
      if (auth.status === 401 || auth.status === 403) return json(401, { error: "authentication_required" });
      if (auth.status !== 200) return json(503, { error: "unavailable" });
      const identity = trustedAppleIdentity(await responseJSON(auth));
      if (!identity) return json(403, { error: "apple_identity_required" });

      const response = await appleForm(fetchImplementation, "/auth/token", config, { code, grant_type: "authorization_code" });
      if (response.status !== 200) return json(422, { error: "apple_credential_unavailable" });
      const { id_token: idToken, refresh_token: refreshToken } = await responseJSON(response);
      if (typeof refreshToken !== "string" || !opaqueToken.test(refreshToken)
          || await verifiedAppleSubject(fetchImplementation, idToken, now()) !== identity.subject) {
        return json(422, { error: "apple_credential_unavailable" });
      }

      const saved = await encryptedCredential(config, identity.ownerID, identity.subject, refreshToken);
      const headers = { apikey: serviceKey, "Content-Type": "application/json" };
      if (!serviceKey.startsWith("sb_secret_")) headers.Authorization = `Bearer ${serviceKey}`;
      const { url, options } = post(`${supabaseURL}/rest/v1/rpc/store_apple_sign_in_revocation_credential`, headers,
        JSON.stringify({ p_owner_user_id: identity.ownerID, p_credential_id: saved.credential_id,
          p_apple_subject: saved.apple_subject, p_encrypted_refresh_token: saved.encrypted_refresh_token }));
      const result = await fetchImplementation(url, options);
      if (result.status !== 200 || await responseJSON(result, 16) !== true) return json(503, { error: "unavailable" });
      return json(200, { ok: true });
    } catch {
      return json(503, { error: "unavailable" });
    }
  };
}
