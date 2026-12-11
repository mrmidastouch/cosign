import assert from "node:assert/strict";
import test from "node:test";

const stagingOrigin = "https://uezrfdruqotvwzlzglqi.supabase.co";
const sandboxOrigin = "https://api.sandbox.push.apple.com";
const bundleID = "com.join-cosign.ios";
const secret = "synthetic-worker-secret-used-for-local-tests";
const fixtureKey = await crypto.subtle.generateKey({ name: "ECDSA", namedCurve: "P-256" }, true, ["sign", "verify"]);
const fixturePKCS8 = await crypto.subtle.exportKey("pkcs8", fixtureKey.privateKey);
const settings = new Map(Object.entries({
  APNS_AUTH_KEY_P8: `-----BEGIN PRIVATE KEY-----\n${Buffer.from(fixturePKCS8).toString("base64")}\n-----END PRIVATE KEY-----`,
  APNS_KEY_ID: "TESTKEY001",
  APNS_TEAM_ID: "TESTTEAM01",
  COSIGN_APNS_BUNDLE_ID: bundleID,
  COSIGN_APNS_DELIVERY_ENABLED: "true",
  COSIGN_APNS_ENVIRONMENT: "development",
  COSIGN_BACKEND_ENV: "staging",
  COSIGN_NOTIFICATION_WORKER_SECRET: secret,
  SUPABASE_SERVICE_ROLE_KEY: "synthetic-role-key",
  SUPABASE_URL: stagingOrigin,
}));

let handler;
globalThis.Deno = { env: { get: (key) => settings.get(key) }, serve: (callback) => { handler = callback; } };
await import("../index.ts");

function target(token) {
  return { device_id: crypto.randomUUID(), device_token: token.repeat(64), environment: "development", bundle_id: bundleID };
}

function fixture(t, decisions) {
  const job = { job_id: crypto.randomUUID(), notification_id: crypto.randomUUID(), device_targets: [...decisions.keys()] };
  const prepared = new Set();
  const attempted = [];
  let finished;
  let lease;
  t.mock.method(globalThis, "fetch", async (destination, options) => {
    const url = new URL(destination);
    if (url.origin === sandboxOrigin) {
      const token = url.pathname.split("/").at(-1);
      attempted.push(token);
      assert.ok(prepared.has(token), "Push reached transport without a ready receipt");
      return new Response(null, { status: 200 });
    }
    assert.equal(url.origin, stagingOrigin);
    const payload = JSON.parse(options.body);
    if (url.pathname.endsWith("/claim_notification_push_jobs")) {
      lease = payload.p_claim_token;
      return Response.json([job]);
    }
    assert.equal(payload.p_job_id, job.job_id);
    assert.equal(payload.p_claim_token, lease);
    switch (url.pathname.split("/").at(-1)) {
      case "get_claimed_notification_push_content":
        return Response.json([{
          notification_id: job.notification_id, event_type: "support_ticket_reply",
          target_path: "/app", campaign_id: null, deal_id: null, delivery_status: "ready",
        }]);
      case "prepare_claimed_notification_push_target": {
        const exact = job.device_targets.find((item) => item.device_id === payload.p_device_id);
        assert.ok(exact);
        assert.equal(payload.p_device_token, exact.device_token);
        assert.equal(payload.p_environment, exact.environment);
        assert.equal(payload.p_bundle_id, exact.bundle_id);
        const decision = decisions.get(exact);
        if (decision === "ready") prepared.add(exact.device_token);
        if (decision === "rpc_unavailable") return Response.json({}, { status: 503 });
        return Response.json(decision);
      }
      case "record_notification_push_target_result":
        assert.equal(payload.p_outcome, "delivered");
        assert.deepEqual(attempted, [payload.p_device_token]);
        return Response.json("delivered");
      case "finish_notification_push_job":
        finished = payload.p_outcome;
        return Response.json(finished);
      default:
        return assert.fail(`Unexpected mocked route ${url.pathname}`);
    }
  });
  return { attempted, finishState: () => finished };
}

async function runWorker() {
  const response = await handler(new Request("https://local-worker.example/", {
    method: "POST", headers: { authorization: `Bearer ${secret}` },
  }));
  assert.equal(response.status, 200);
  return await response.json();
}

test("a retired claimed device is skipped while its current sibling can still deliver", async (t) => {
  const sibling = target("b");
  const result = fixture(t, new Map([[target("a"), "invalidated"], [sibling, "ready"]]));
  assert.deepEqual(await runWorker(), { claimed: 1, delivered: 1, retry: 0, failed: 0, suppressed: 0 });
  assert.deepEqual(result.attempted, [sibling.device_token]);
  assert.equal(result.finishState(), "delivered");
});

test("an unavailable or malformed target receipt fails closed and leaves the work retryable", async (t) => {
  const result = fixture(t, new Map([[target("a"), "rpc_unavailable"], [target("b"), { unexpected: true }]]));
  assert.deepEqual(await runWorker(), { claimed: 1, delivered: 0, retry: 1, failed: 0, suppressed: 0 });
  assert.deepEqual(result.attempted, []);
  assert.equal(result.finishState(), "retry");
});
