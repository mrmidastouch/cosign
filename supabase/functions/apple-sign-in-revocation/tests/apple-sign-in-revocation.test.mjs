import assert from "node:assert/strict";
import test from "node:test";
import { appleRevocationConfiguration, createAppleRevocationCaptureHandler, revokeAppleSignInCredential } from "../../_shared/apple-sign-in-revocation.mjs";

const stagingOrigin = "https://uezrfdruqotvwzlzglqi.supabase.co";
const appleOrigin = "https://appleid.apple.com";
const nativeClientID = "com.join-cosign.ios";
const ownerID = "51a00000-0000-4000-8000-000000000001";
const appleSubject = "synthetic-apple-subject";
const refreshToken = "synthetic-apple-refresh-token";
const now = 1_796_245_200_000;
const seconds = Math.floor(now / 1_000);
const b64 = (value) => Buffer.from(value).toString("base64url");
const encode = (value) => b64(JSON.stringify(value));
const clientSecret = `${encode({ alg: "ES256", kid: "TESTKEY001" })}.${encode({
  iss: "DFJXDBVT57", aud: appleOrigin, sub: nativeClientID, iat: seconds, exp: seconds + 3_600,
})}.${b64(new Uint8Array(64))}`;
const settings = {
  COSIGN_BACKEND_ENV: "staging",
  SUPABASE_URL: stagingOrigin,
  SUPABASE_PUBLISHABLE_KEYS: '{"default":"sb_publishable_fixture"}',
  SUPABASE_SECRET_KEYS: '{"default":"sb_secret_fixture"}',
  COSIGN_APPLE_SIGN_IN_CAPTURE_ENABLED: "true",
  COSIGN_APPLE_SIGN_IN_CLIENT_SECRET: clientSecret,
  COSIGN_APPLE_REVOCATION_ENCRYPTION_KEY: b64(crypto.getRandomValues(new Uint8Array(32))),
};
const keys = await crypto.subtle.generateKey({
  name: "RSASSA-PKCS1-v1_5", modulusLength: 2_048, publicExponent: new Uint8Array([1, 0, 1]), hash: "SHA-256",
}, true, ["sign", "verify"]);
const appleKey = { ...await crypto.subtle.exportKey("jwk", keys.publicKey), kid: "apple-fixture-key", alg: "RS256", use: "sig" };

async function appleJWT(overrides = {}, validSignature = true) {
  const input = `${encode({ alg: "RS256", kid: appleKey.kid })}.${encode({
    iss: appleOrigin, aud: nativeClientID, sub: appleSubject, iat: seconds, exp: seconds + 3600, ...overrides,
  })}`;
  const signature = new Uint8Array(await crypto.subtle.sign("RSASSA-PKCS1-v1_5", keys.privateKey, new TextEncoder().encode(input)));
  if (!validSignature) signature[0] ^= 1;
  return `${input}.${b64(signature)}`;
}

function request(body = { authorization_code: "synthetic-single-use-apple-code" }, headers = {}) {
  return new Request("https://local-worker.example/", {
    method: "POST", headers: { authorization: "Bearer synthetic-auth-token", ...headers }, body: JSON.stringify(body),
  });
}

function fixture({ idToken, envUpdates = {}, authStatus = 200, identitySubject = appleSubject } = {}) {
  const config = { ...settings, ...envUpdates };
  let saved;
  const calls = [];
  const env = (key) => config[key];
  const handler = createAppleRevocationCaptureHandler({ env, now: () => now, fetchImplementation: async (url, options) => {
    calls.push(url);
    assert.equal(options.redirect, "error");
    switch (url) {
      case `${stagingOrigin}/auth/v1/user`:
        assert.deepEqual(options.headers, { apikey: "sb_publishable_fixture", Authorization: "Bearer synthetic-auth-token" });
        return Response.json({ id: ownerID, identities: [{ user_id: ownerID, provider: "apple", id: identitySubject,
          identity_data: { sub: identitySubject } }] }, { status: authStatus });
      case `${appleOrigin}/auth/token`:
        assert.deepEqual(Object.fromEntries(options.body), { client_id: nativeClientID, client_secret: clientSecret,
          code: "synthetic-single-use-apple-code", grant_type: "authorization_code" });
        return Response.json({ id_token: idToken ?? await appleJWT(), refresh_token: refreshToken });
      case `${appleOrigin}/auth/keys`:
        return Response.json({ keys: [appleKey] });
      case `${stagingOrigin}/rest/v1/rpc/store_apple_sign_in_revocation_credential`:
        assert.equal(options.headers.apikey, "sb_secret_fixture");
        assert.equal(options.headers.Authorization, undefined);
        saved = JSON.parse(options.body);
        return Response.json(true);
      default: return assert.fail(`Unrecognized mocked endpoint ${url}`);
    }
  } });
  return { handler, env, calls, stored: () => saved };
}

test("disabled, wrong environment, invalid body, or unauthenticated requests cannot reach Apple", async () => {
  const disabled = fixture({ envUpdates: { COSIGN_APPLE_SIGN_IN_CAPTURE_ENABLED: "false" } });
  const wrongEnvironment = fixture({ envUpdates: { COSIGN_BACKEND_ENV: "production" } });
  for (const setup of [disabled, wrongEnvironment]) {
    assert.equal((await setup.handler(request())).status, 503);
    assert.deepEqual(setup.calls, []);
  }
  const unavailable = fixture({ authStatus: 401 });
  assert.equal((await unavailable.handler(request({}, { authorization: "" }))).status, 401);
  assert.equal((await unavailable.handler(request({ authorization_code: "code", ownerID }))).status, 400);
  assert.equal((await unavailable.handler(request(undefined, { origin: "https://example.test" }))).status, 403);
  assert.equal((await unavailable.handler(request())).status, 401);
  assert.deepEqual(unavailable.calls, [`${stagingOrigin}/auth/v1/user`]);
});

test("a verified Apple exchange seals an exact owner-bound refresh token for revocation", async () => {
  const setup = fixture();
  const response = await setup.handler(request());
  assert.equal(response.status, 200);
  assert.deepEqual(await response.json(), { ok: true });
  assert.equal(response.headers.get("cache-control"), "no-store");
  const saved = setup.stored();
  assert.equal(saved.p_owner_user_id, ownerID);
  assert.equal(saved.p_apple_subject, appleSubject);
  assert.ok(saved.p_encrypted_refresh_token.startsWith("v1."));
  assert.ok(!JSON.stringify(saved).includes(refreshToken));
  const credential = { credential_id: saved.p_credential_id, apple_subject: saved.p_apple_subject,
    encrypted_refresh_token: saved.p_encrypted_refresh_token };
  const config = await appleRevocationConfiguration(setup.env, now);
  const revoked = [];
  const fetchImplementation = async (url, options) => {
    revoked.push(url);
    assert.equal(url, `${appleOrigin}/auth/revoke`);
    assert.deepEqual(Object.fromEntries(options.body), { client_id: nativeClientID, client_secret: clientSecret,
      token: refreshToken, token_type_hint: "refresh_token" });
    return new Response(null, { status: 200 });
  };
  await assert.rejects(revokeAppleSignInCredential({ config, ownerID: crypto.randomUUID(), credential, fetchImplementation }));
  await assert.rejects(revokeAppleSignInCredential({ config, ownerID,
    credential: { ...credential, apple_subject: "swapped-subject" }, fetchImplementation }));
  await assert.rejects(revokeAppleSignInCredential({ config, ownerID,
    credential: { ...credential, credential_id: crypto.randomUUID() }, fetchImplementation }));
  assert.deepEqual(revoked, []);
  await revokeAppleSignInCredential({ config, ownerID, credential, fetchImplementation });
  assert.equal(revoked.length, 1);
});

test("wrong Apple subject, audience, expiry or signature never stores a credential", async () => {
  for (const [claims, validSignature] of [
    [{ sub: "other-owner" }, true], [{ aud: "com.other.app" }, true],
    [{ exp: seconds - 1 }, true], [{}, false],
  ]) {
    const setup = fixture({ idToken: await appleJWT(claims, validSignature) });
    const response = await setup.handler(request());
    assert.equal(response.status, 422);
    assert.deepEqual(await response.json(), { error: "apple_credential_unavailable" });
    assert.equal(setup.stored(), undefined);
    assert.ok(!setup.calls.some((url) => url.includes("store_apple_sign_in_revocation_credential")));
  }
});
