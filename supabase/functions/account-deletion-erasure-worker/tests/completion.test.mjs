import assert from "node:assert/strict";
import test from "node:test";

const stagingURL = "https://uezrfdruqotvwzlzglqi.supabase.co";
const appleOrigin = "https://appleid.apple.com";
const requestID = "00000000-0000-0000-0000-000000001241";
const ownerID = "00000000-0000-0000-0000-000000001242";
const lease = "00000000-0000-0000-0000-000000001243";
const workerSecret = "a-disposable-worker-secret-for-automated-tests";
const settings = new Map([
  ["SUPABASE_URL", stagingURL],
  ["SUPABASE_SERVICE_ROLE_KEY", "synthetic_service_key_not_for_network"],
  ["COSIGN_BACKEND_ENV", "staging"],
  ["COSIGN_ACCOUNT_DELETION_ERASURE_WORKER_SECRET", workerSecret],
]);
const claim = { request_id: requestID, owner_user_id: ownerID, lease_token: lease, phase: "auth" };

let handler;
globalThis.Deno = { env: { get: (key) => settings.get(key) }, serve: (callback) => { handler = callback; } };
await import("../index.ts");

const rpc = (name) => `/rest/v1/rpc/${name}`;
const authPath = `/auth/v1/admin/users/${ownerID}`;

function installTransport(t, respond, allowMockApple = false) {
  const calls = [];
  t.mock.method(globalThis, "fetch", async (target, init) => {
    const url = new URL(target);
    assert.ok(url.origin === stagingURL || allowMockApple && url.origin === appleOrigin);
    const body = init.body instanceof URLSearchParams ? Object.fromEntries(init.body)
      : init.body === undefined ? undefined : JSON.parse(init.body);
    const operation = { path: url.pathname, method: init.method, body };
    calls.push(operation);
    return await respond(operation);
  });
  return calls;
}

function invoke() {
  return handler(new Request("https://mocked-worker.example/", {
    method: "POST",
    body: "{}",
    headers: { authorization: `Bearer ${workerSecret}` },
  }));
}

test("the default-off worker performs no work", async (t) => {
  const calls = installTransport(t, () => assert.fail("disabled worker attempted a fetch"));
  assert.equal((await invoke()).status, 503);
  assert.deepEqual(calls, []);
});

test("a malformed Auth subject cannot reach any DELETE request", async (t) => {
  settings.set("COSIGN_ACCOUNT_DELETION_ERASURE_WORKER_ENABLED", "true");
  t.after(() => settings.delete("COSIGN_ACCOUNT_DELETION_ERASURE_WORKER_ENABLED"));
  const calls = installTransport(t, ({ path, body }) => {
    if (path === rpc("claim_account_deletion_erasure_work")) {
      return Response.json({ ...claim, owner_user_id: ".." });
    }
    assert.equal(path, rpc("release_account_deletion_storage_lease"));
    assert.deepEqual(body, { p_request_id: requestID, p_lease_token: lease, p_error_code: "worker_response_invalid" });
    return Response.json(true);
  });
  assert.equal((await invoke()).status, 503);
  assert.deepEqual(calls.map(({ method }) => method), ["POST", "POST"]);
});

test("Auth HTTP acceptance requires an exact, durable completion response", async (t) => {
  settings.set("COSIGN_ACCOUNT_DELETION_ERASURE_WORKER_ENABLED", "true");
  t.after(() => settings.delete("COSIGN_ACCOUNT_DELETION_ERASURE_WORKER_ENABLED"));
  let complete = false;
  let authStatus = 204;
  const calls = installTransport(t, ({ path, method, body }) => {
    switch (path) {
      case rpc("claim_account_deletion_erasure_work"):
        return Response.json(claim);
      case rpc("get_claimed_account_deletion_apple_revocation"):
        return Response.json(null);
      case rpc("prepare_account_deletion_relational_erasure"):
        assert.deepEqual(body, { p_request_id: requestID, p_lease_token: lease, p_owner_user_id: ownerID });
        return Response.json(ownerID);
      case authPath:
        assert.equal(method, "DELETE");
        return new Response(null, { status: authStatus });
      case rpc("complete_account_deletion_erasure"):
        assert.deepEqual(body, { p_request_id: requestID, p_lease_token: lease });
        return Response.json(complete);
      case rpc("release_account_deletion_storage_lease"):
        assert.equal(body.p_error_code, complete === false ? "auth_delete_unavailable" : "worker_response_invalid");
        return Response.json(true);
      default:
        return assert.fail(`unexpected mocked route ${path}`);
    }
  });

  const first = await invoke();
  assert.equal(first.status, 503);
  assert.equal(calls.at(-1)?.path, rpc("release_account_deletion_storage_lease"));
  complete = { unexpected: true };
  assert.equal((await invoke()).status, 503);
  complete = true;
  authStatus = 404;
  const retry = await invoke();
  assert.equal(retry.status, 200);
  assert.deepEqual(await retry.json(), { ok: true, claimed: true, phase: "complete", removed_count: 0 });
  assert.equal(calls.at(-1)?.path, rpc("complete_account_deletion_erasure"));
});

test("a partially failed batch settles every active receipt before releasing its lease", async (t) => {
  settings.set("COSIGN_ACCOUNT_DELETION_ERASURE_WORKER_ENABLED", "true");
  t.after(() => settings.delete("COSIGN_ACCOUNT_DELETION_ERASURE_WORKER_ENABLED"));
  const markStarted = Promise.withResolvers();
  const acknowledgeMark = Promise.withResolvers();
  const objects = ["first.png", "second.png"].map((name) => ({
    bucket_id: "public-profile-media",
    object_name: `${ownerID}/${name}`,
  }));
  const calls = installTransport(t, async ({ path, body }) => {
    switch (path) {
      case rpc("claim_account_deletion_erasure_work"):
        return Response.json({ ...claim, phase: "storage" });
      case rpc("get_claimed_account_deletion_apple_revocation"):
        return Response.json(null);
      case rpc("list_account_deletion_storage_work"):
        return Response.json(objects);
      case `/storage/v1/object/public-profile-media/${ownerID}/first.png`:
        return new Response(null, { status: 503 });
      case `/storage/v1/object/public-profile-media/${ownerID}/second.png`:
        return new Response(null, { status: 200 });
      case rpc("mark_account_deletion_storage_object_removed"):
        assert.equal(body.p_object_name, objects[1].object_name);
        markStarted.resolve();
        await acknowledgeMark.promise;
        return Response.json(true);
      case rpc("release_account_deletion_storage_lease"):
        assert.equal(body.p_error_code, "storage_request_failed");
        return Response.json(true);
      default:
        return assert.fail(`unexpected mocked route ${path}`);
    }
  });
  const pending = invoke();
  await markStarted.promise;
  await new Promise((resolve) => setImmediate(resolve));
  assert.equal(calls.at(-1)?.path, rpc("mark_account_deletion_storage_object_removed"));
  acknowledgeMark.resolve();
  const response = await pending;
  assert.equal(response.status, 503);
  assert.equal(calls.at(-1)?.path, rpc("release_account_deletion_storage_lease"));
});

test("a stored Apple grant blocks Storage and Auth until Apple and the exact credential receipt succeed", async (t) => {
  const b64 = (value) => Buffer.from(value).toString("base64url");
  const encode = (value) => b64(JSON.stringify(value));
  const seconds = Math.floor(Date.now() / 1_000);
  const clientID = "com.join-cosign.ios";
  const subject = "synthetic-apple-subject";
  const token = "synthetic-refresh-token";
  const credentialID = crypto.randomUUID();
  const clientSecret = `${encode({ alg: "ES256", kid: "TESTKEY001" })}.${encode({
    iss: "DFJXDBVT57", aud: appleOrigin, sub: clientID, iat: seconds, exp: seconds + 3_600,
  })}.${b64(new Uint8Array(64))}`;
  const keyBytes = crypto.getRandomValues(new Uint8Array(32));
  const key = await crypto.subtle.importKey("raw", keyBytes, "AES-GCM", false, ["encrypt"]);
  const iv = crypto.getRandomValues(new Uint8Array(12));
  const additionalData = new TextEncoder().encode(JSON.stringify(["v1", clientID, ownerID, subject, credentialID]));
  const sealed = await crypto.subtle.encrypt({ name: "AES-GCM", iv, additionalData }, key, new TextEncoder().encode(token));
  const credential = { credential_id: credentialID, apple_subject: subject,
    encrypted_refresh_token: `v1.${b64(iv)}.${b64(sealed)}` };
  const enabled = {
    COSIGN_ACCOUNT_DELETION_ERASURE_WORKER_ENABLED: "true",
    COSIGN_APPLE_SIGN_IN_REVOCATION_ENABLED: "true",
    COSIGN_APPLE_SIGN_IN_CLIENT_SECRET: clientSecret,
    COSIGN_APPLE_REVOCATION_ENCRYPTION_KEY: b64(keyBytes),
  };
  for (const [name, value] of Object.entries(enabled)) settings.set(name, value);
  t.after(() => { for (const name of Object.keys(enabled)) settings.delete(name); });

  let appleStatus = 503;
  let receiptCommitted = false;
  const scope = { p_request_id: requestID, p_lease_token: lease, p_owner_user_id: ownerID };
  const calls = installTransport(t, ({ path, body }) => {
    switch (path) {
      case rpc("claim_account_deletion_erasure_work"):
        return Response.json({ ...claim, phase: "storage" });
      case rpc("get_claimed_account_deletion_apple_revocation"):
        assert.deepEqual(body, scope);
        return Response.json(credential);
      case "/auth/revoke":
        assert.deepEqual(body, { client_id: clientID, client_secret: clientSecret, token, token_type_hint: "refresh_token" });
        return new Response(null, { status: appleStatus });
      case rpc("complete_claimed_account_deletion_apple_revocation"):
        assert.deepEqual(body, { ...scope, p_credential_id: credentialID });
        return Response.json(receiptCommitted);
      case rpc("release_account_deletion_storage_lease"):
        assert.equal(body.p_error_code, "auth_delete_unavailable");
        return Response.json(true);
      case rpc("list_account_deletion_storage_work"):
        assert.equal(appleStatus, 200);
        assert.equal(receiptCommitted, true);
        return Response.json([]);
      case rpc("finish_account_deletion_storage_phase"):
      case rpc("complete_account_deletion_erasure"):
        return Response.json(true);
      case rpc("prepare_account_deletion_relational_erasure"):
        return Response.json(ownerID);
      case authPath:
        return new Response(null, { status: 404 });
      default:
        return assert.fail(`unexpected mocked route ${path}`);
    }
  }, true);

  assert.equal((await invoke()).status, 503);
  assert.ok(!calls.some(({ path }) => path === rpc("complete_claimed_account_deletion_apple_revocation")));
  appleStatus = 200;
  assert.equal((await invoke()).status, 503);
  assert.ok(!calls.some(({ path }) => path === rpc("list_account_deletion_storage_work")));
  receiptCommitted = true;
  assert.equal((await invoke()).status, 200);
  assert.equal(calls.filter(({ path }) => path === "/auth/revoke").length, 3);
  assert.ok(calls.findIndex(({ path }) => path === rpc("list_account_deletion_storage_work")) < calls.findIndex(({ path }) => path === authPath));
});
