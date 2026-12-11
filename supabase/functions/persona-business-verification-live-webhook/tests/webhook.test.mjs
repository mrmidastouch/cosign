import assert from "node:assert/strict";
import { createHash, createHmac } from "node:crypto";
import test from "node:test";
import { createPersonaBusinessVerificationWebhookHandler } from "../../_shared/persona-business-verification.mjs";

const backend = "https://hecmarjdbxnconcipnxp.supabase.co";
const attemptID = "97000000-0000-0000-0000-000000000003";
const templateID = "itmpl_ProductionTemplate";
const secret = "fixture_production_webhook_secret_for_persona";
const sandboxSecret = "fixture_sandbox_webhook_secret_for_persona";
const now = Date.parse("2026-12-03T19:00:00Z");
const created = "2026-12-03T18:58:00Z";
const env = {
  SUPABASE_URL: backend, SUPABASE_SERVICE_ROLE_KEY: "sb_secret_fixture",
  COSIGN_BACKEND_ENV: "production",
  COSIGN_PERSONA_BUSINESS_VERIFICATION_LIVE_MODE: "production",
  COSIGN_PERSONA_BUSINESS_VERIFICATION_LIVE_WEBHOOK_ENABLED: "true",
  PERSONA_PRODUCTION_BUSINESS_VERIFICATION_TEMPLATE_ID: templateID,
  PERSONA_PRODUCTION_BUSINESS_VERIFICATION_WEBHOOK_SECRET: secret,
  PERSONA_BUSINESS_VERIFICATION_TEMPLATE_ID: "itmpl_SandboxTemplate",
  PERSONA_BUSINESS_VERIFICATION_WEBHOOK_SECRET: sandboxSecret,
};

function event({ name = "inquiry.approved", status = "approved", referenceID = attemptID,
  template = templateID, eventType = "event", resourceType = "inquiry", templateType = "inquiry-template" } = {}) {
  return { data: {
    id: "evt_ProductionDecision", type: eventType,
    attributes: {
      name, "created-at": created,
      payload: { data: {
        id: "inq_ProductionInquiry", type: resourceType,
        attributes: { "reference-id": referenceID, status, fields: { legal_name: "Private Brand" } },
        relationships: { "inquiry-template": { data: { id: template, type: templateType } } },
      } },
    },
  } };
}

function signature(raw, key = secret, at = now / 1000) {
  return `t=${at},v1=${createHmac("sha256", key).update(`${at}.${raw}`).digest("hex")}`;
}

function fixture({ overrideEnv, mode = "production", reduce = () => new Response(null, { status: 204 }) } = {}) {
  const calls = [];
  const handle = createPersonaBusinessVerificationWebhookHandler({
    env: { ...env, ...overrideEnv }, mode, now: () => now,
    fetcher: async (url, init) => {
      calls.push({ url, ...init });
      return reduce();
    },
  });
  function deliver(raw = JSON.stringify(event()), header = signature(raw)) {
    return handle(new Request(backend + "/functions/v1/persona-business-verification-live-webhook", {
      method: "POST", body: raw, headers: { "Persona-Signature": header },
    }));
  }
  return { calls, handle, deliver };
}

test("allows signed terminal decisions to settle when the independent start gate and API key are unavailable", async () => {
  const { calls, deliver } = fixture();
  assert.equal((await deliver()).status, 200);
  assert.equal(calls.length, 1);

  for (const overrideEnv of [
    { COSIGN_PERSONA_BUSINESS_VERIFICATION_LIVE_WEBHOOK_ENABLED: "false" },
    { COSIGN_PERSONA_BUSINESS_VERIFICATION_LIVE_MODE: "sandbox" },
    { COSIGN_BACKEND_ENV: "staging" },
    { SUPABASE_URL: "https://uezrfdruqotvwzlzglqi.supabase.co" },
    { PERSONA_PRODUCTION_BUSINESS_VERIFICATION_WEBHOOK_SECRET: sandboxSecret },
    { PERSONA_PRODUCTION_BUSINESS_VERIFICATION_WEBHOOK_SECRET: undefined },
    { PERSONA_PRODUCTION_BUSINESS_VERIFICATION_TEMPLATE_ID: "itmpl_SandboxTemplate" },
  ]) {
    const invalid = fixture({ overrideEnv });
    assert.ok([404, 503].includes((await invalid.deliver()).status));
    assert.equal(invalid.calls.length, 0);
  }
  const sandbox = fixture({ mode: "sandbox" });
  assert.equal((await sandbox.deliver()).status, 404);
  assert.equal(sandbox.calls.length, 0);
});

test("sends only exact Production inquiry reference, signed decision, template and raw payload hash to service role", async () => {
  const { calls, deliver } = fixture();
  const events = [
    ["inquiry.approved", "approved", "verified"],
    ["inquiry.declined", "declined", "rejected"],
    ["inquiry.marked-for-review", "needs_review", "under_review"],
    ["inquiry.expired", "expired", "action_required"],
    ["inquiry.failed", "failed", "action_required"],
  ];
  for (const [name, status, expected] of events) {
    const raw = JSON.stringify(event({ name, status }), null, 2);
    const response = await deliver(raw);
    assert.equal(response.status, 200);
    assert.deepEqual(await response.json(), { ok: true });
    const call = calls.at(-1);
    assert.equal(call.url, backend + "/rest/v1/rpc/record_persona_production_brand_business_verification_event");
    assert.equal(call.headers.apikey, "sb_secret_fixture");
    assert.equal(call.headers.Authorization, undefined);
    assert.equal(call.redirect, "error");
    assert.deepEqual(JSON.parse(call.body), {
      p_provider_event_id: "evt_ProductionDecision",
      p_attempt_id: attemptID,
      p_template_id: templateID,
      p_provider_reference: "inq_ProductionInquiry",
      p_status: expected,
      p_provider_occurred_at: new Date(created).toISOString(),
      p_payload_sha256: createHash("sha256").update(raw).digest("hex"),
    });
  }
});

test("requires agreeing Production event/resource/status/template types and ignores completed without decision", async () => {
  const { deliver, calls } = fixture();
  for (const bad of [
    { name: "inquiry.approved", status: "pending" },
    { name: "inquiry.declined", status: "approved" },
    { name: "inquiry.marked-for-review", status: "pending" },
    { template: "itmpl_SandboxTemplate" }, { referenceID: "unscoped-workspace" },
    { eventType: "inquiry" }, { resourceType: "case" }, { templateType: "inquiry-template-version" },
  ]) assert.equal((await deliver(JSON.stringify(event(bad)))).status, 400);
  const completed = await deliver(JSON.stringify(event({ name: "inquiry.completed", status: "completed" })));
  assert.equal(completed.status, 200);
  assert.deepEqual(await completed.json(), { ok: true, ignored: true });
  assert.equal(calls.length, 0);
});

test("verifies raw signatures, rotation and freshness without accepting the Sandbox secret", async () => {
  const next = "fixture_rotated_production_secret_for_persona";
  const { calls, handle, deliver } = fixture({ overrideEnv: {
    PERSONA_PRODUCTION_BUSINESS_VERIFICATION_WEBHOOK_SECRETS: JSON.stringify([next, secret]),
  } });
  const raw = JSON.stringify(event(), null, 2);
  assert.equal((await deliver(raw + "\n", signature(raw))).status, 401);
  assert.equal((await deliver(raw, signature(raw, sandboxSecret))).status, 401);
  assert.equal((await deliver(raw, signature(raw, secret, now / 1000 - 301))).status, 401);
  const stream = new ReadableStream({ start(controller) {
    controller.enqueue(new Uint8Array(1024 * 1024 + 1));
    controller.close();
  } });
  assert.equal((await handle(new Request(backend, { method: "POST", body: stream, duplex: "half" }))).status, 413);
  assert.equal(calls.length, 0);
  assert.equal((await deliver(raw, signature(raw, next))).status, 200);
  assert.equal(calls.length, 1);
});

test("production provider events remain retryable if the exact scoped inquiry is not bound yet", async () => {
  const raw = JSON.stringify(event());
  for (const reduce of [
    () => { throw new Error("mock after possible commit"); },
    () => Response.json({ code: "P0002" }, { status: 404 }),
    () => new Response("malformed confirmation", { status: 200 }),
  ]) {
    const { calls, deliver } = fixture({ reduce });
    assert.equal((await deliver(raw)).status, 503);
    assert.equal(calls.length, 1);
  }
});
