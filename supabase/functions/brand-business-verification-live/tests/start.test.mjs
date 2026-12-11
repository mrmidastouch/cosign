import assert from "node:assert/strict";
import test from "node:test";
import { createPersonaBusinessVerificationStartHandler } from "../../_shared/persona-business-verification.mjs";

const backend = "https://hecmarjdbxnconcipnxp.supabase.co";
const endpoint = backend + "/functions/v1/brand-business-verification-live";
const provider = "https://api.withpersona.com/api/v1/inquiries";
const workspaceID = "97000000-0000-0000-0000-000000000001";
const actorID = "97000000-0000-0000-0000-000000000002";
const attemptID = "97000000-0000-0000-0000-000000000003";
const requestID = "97000000-0000-0000-0000-000000000004";
const otherRequestID = "97000000-0000-0000-0000-000000000005";
const templateID = "itmpl_ProductionTemplate";
const inquiryID = "inq_ProductionInquiry";
const now = Date.parse("2026-12-03T19:00:00Z");
const anchor = "2026-12-03T18:00:00Z";
const hostedURL = "https://inquiry.withpersona.com/verify?code=provider-fixture";
const env = {
  SUPABASE_URL: backend,
  SUPABASE_PUBLISHABLE_KEYS: JSON.stringify({ default: "sb_publishable_fixture" }),
  SUPABASE_SECRET_KEYS: JSON.stringify({ default: "sb_secret_fixture" }),
  COSIGN_BACKEND_ENV: "production",
  COSIGN_PERSONA_BUSINESS_VERIFICATION_LIVE_MODE: "production",
  COSIGN_PERSONA_BUSINESS_VERIFICATION_LIVE_ENABLED: "true",
  COSIGN_PERSONA_BUSINESS_VERIFICATION_LIVE_WEBHOOK_ENABLED: "true",
  PERSONA_PRODUCTION_API_KEY: "persona_production_fixtureKeyOnly0123456789",
  PERSONA_PRODUCTION_BUSINESS_VERIFICATION_TEMPLATE_ID: templateID,
  PERSONA_PRODUCTION_BUSINESS_VERIFICATION_WEBHOOK_SECRET: "fixture_production_webhook_secret_for_persona",
  PERSONA_BUSINESS_VERIFICATION_TEMPLATE_ID: "itmpl_SandboxTemplate",
  PERSONA_BUSINESS_VERIFICATION_WEBHOOK_SECRET: "fixture_sandbox_webhook_secret_for_persona",
};

function inquiry({ id = inquiryID, referenceID = attemptID, template = templateID, status = "created", created = anchor } = {}) {
  return {
    type: "inquiry", id,
    attributes: { "reference-id": referenceID, "created-at": created, status, fields: { name: "Provider private data" } },
    relationships: { "inquiry-template": { data: { type: "inquiry-template", id: template } } },
  };
}

function fixture({
  overrideEnv, mode = "production", reservation, reserveStatus = 200,
  anchorResponse = anchor, list = [], listLinks = null, create = inquiry(), bind = true, bindStatus = 200,
  current = { status: "pending", can_start: true, provider_code: "persona_production" }, currentStatus = 200,
  authStatus = 200,
} = {}) {
  const calls = [];
  const handler = createPersonaBusinessVerificationStartHandler({
    env: { ...env, ...overrideEnv }, mode, now: () => now,
    fetcher: async (url, init) => {
      const address = new URL(url);
      const rpc = address.origin === backend && address.pathname.startsWith("/rest/v1/rpc/")
        ? address.pathname.split("/").at(-1) : null;
      calls.push({ address, rpc, ...init });
      if (address.pathname === "/auth/v1/user") return Response.json({ id: actorID }, { status: authStatus });
      switch (rpc) {
        case "reserve_brand_business_verification_live_attempt":
          return Response.json(reservation ?? [{
            attempt_id: attemptID, request_id: requestID, provider_reference: null, attempt_status: "creating",
          }], { status: reserveStatus });
        case "get_persona_production_brand_verification_creation_anchor": return Response.json(anchorResponse);
        case "bind_brand_business_verification_live_attempt": return Response.json(bind, { status: bindStatus });
        case "get_my_brand_business_verification_live_status":
          return Response.json(currentStatus === 200 ? [current] : current, { status: currentStatus });
      }
      if (address.href.startsWith(provider + "?") && init.method === "GET") {
        return Response.json({ data: list, links: { next: listLinks } });
      }
      if (address.href === provider && init.method === "POST") {
        return Response.json({ data: create, meta: { "one-time-link": hostedURL } });
      }
      if (address.href === provider + "/" + inquiryID + "/generate-one-time-link") {
        return Response.json({ meta: { "one-time-link": hostedURL } });
      }
      if (address.href === provider + "/" + inquiryID + "/resume") return Response.json({});
      throw new Error("Unexpected mock path");
    },
  });
  return {
    calls,
    invoke(body = { workspace_id: workspaceID, request_id: otherRequestID }, headers = {}) {
      return handler(new Request(endpoint, {
        method: "POST", headers: { "Content-Type": "application/json", Authorization: "Bearer fixture-user", ...headers },
        body: JSON.stringify(body),
      }));
    },
  };
}

test("requires separately enabled Production start and webhook, distinct template and secret, and genuine key prefix", async () => {
  for (const overrideEnv of [
    { COSIGN_PERSONA_BUSINESS_VERIFICATION_LIVE_ENABLED: undefined },
    { COSIGN_PERSONA_BUSINESS_VERIFICATION_LIVE_WEBHOOK_ENABLED: undefined },
    { COSIGN_PERSONA_BUSINESS_VERIFICATION_LIVE_MODE: "sandbox" },
    { COSIGN_BACKEND_ENV: "staging" },
    { SUPABASE_URL: "https://uezrfdruqotvwzlzglqi.supabase.co" },
    { SUPABASE_URL: backend + ".example.invalid" },
    { SUPABASE_URL: backend + "/rest" },
    { PERSONA_PRODUCTION_API_KEY: "persona_sandbox_fixtureKeyOnly0123456789" },
    { PERSONA_PRODUCTION_API_KEY: "persona_live_fixtureKeyOnly0123456789" },
    { PERSONA_PRODUCTION_BUSINESS_VERIFICATION_WEBHOOK_SECRET: undefined },
    { PERSONA_PRODUCTION_BUSINESS_VERIFICATION_WEBHOOK_SECRET: env.PERSONA_BUSINESS_VERIFICATION_WEBHOOK_SECRET },
    { PERSONA_PRODUCTION_BUSINESS_VERIFICATION_TEMPLATE_ID: env.PERSONA_BUSINESS_VERIFICATION_TEMPLATE_ID },
  ]) {
    const { calls, invoke } = fixture({ overrideEnv });
    assert.ok([404, 503].includes((await invoke()).status));
    assert.equal(calls.length, 0);
  }
  const sandbox = fixture({ mode: "sandbox" });
  assert.equal((await sandbox.invoke()).status, 404);
  assert.equal(sandbox.calls.length, 0);
});

test("verifies bearer, pins the reserved template, and creates only against the exact attempt UUID", async () => {
  const { calls, invoke } = fixture();
  const response = await invoke();
  assert.equal(response.status, 200);
  assert.deepEqual(await response.json(), { ok: true, status: "pending", hosted_url: hostedURL });
  assert.deepEqual(calls.map((call) => call.rpc ?? call.address.pathname), [
    "/auth/v1/user", "reserve_brand_business_verification_live_attempt",
    "get_persona_production_brand_verification_creation_anchor",
    "/api/v1/inquiries", "/api/v1/inquiries",
    "bind_brand_business_verification_live_attempt", "get_my_brand_business_verification_live_status",
  ]);
  assert.equal(calls[0].headers.Authorization, "Bearer fixture-user");
  assert.equal(calls[1].headers.apikey, "sb_secret_fixture");
  assert.deepEqual(JSON.parse(calls[1].body), {
    p_workspace_id: workspaceID, p_actor_user_id: actorID, p_request_id: otherRequestID, p_template_id: templateID,
  });
  assert.deepEqual(JSON.parse(calls[2].body), {
    p_workspace_id: workspaceID, p_actor_user_id: actorID, p_attempt_id: attemptID,
  });
  assert.equal(calls[3].address.searchParams.get("filter[reference-id]"), attemptID);
  assert.deepEqual(JSON.parse(calls[4].body), { data: { attributes: {
    "inquiry-template-id": templateID, "reference-id": attemptID,
  } } });
  assert.equal(calls[4].headers.Authorization, "Bearer " + env.PERSONA_PRODUCTION_API_KEY);
  assert.equal(calls[4].headers["Persona-Version"], "2026-09-29");
  assert.equal(calls[4].headers["Idempotency-Key"], "cosign_brand_verification_create_" + attemptID);
  assert.ok(calls.every(({ redirect }) => redirect === "error"));
  assert.deepEqual(JSON.parse(calls[5].body), {
    p_attempt_id: attemptID, p_actor_user_id: actorID, p_provider_reference: inquiryID, p_provider_created_at: anchor,
  });
  assert.equal(calls[6].headers.Authorization, "Bearer fixture-user");
  assert.equal(calls[6].headers.apikey, "sb_publishable_fixture");
});

test("a Production inquiry response with missing or mismatched attempt/template is never bound or leaked", async () => {
  for (const create of [
    inquiry({ referenceID: workspaceID }),
    inquiry({ template: "itmpl_Other" }),
    { ...inquiry(), type: "account" },
    { ...inquiry(), relationships: {} },
  ]) {
    const { calls, invoke } = fixture({ create });
    const response = await invoke();
    assert.equal(response.status, 502);
    assert.deepEqual(await response.json(), { error: "verification_link_unavailable" });
    assert.ok(!calls.some(({ rpc }) => rpc?.startsWith("bind_")));
  }
  const missingBind = fixture({ bind: null });
  assert.equal((await missingBind.invoke()).status, 502);
  assert.ok(!missingBind.calls.some(({ rpc }) => rpc?.startsWith("get_my_")));
});

test("only resumes one exact attempt after bounded read-only lookup, even after the creation key aged out", async () => {
  const oldAnchor = "2026-11-30T19:00:00Z";
  const matched = fixture({ anchorResponse: oldAnchor, list: [inquiry({ created: oldAnchor, status: "started" })] });
  const response = await matched.invoke();
  assert.deepEqual(await response.json(), { ok: true, status: "resumed", hosted_url: hostedURL });
  assert.ok(matched.calls.some(({ rpc }) => rpc === "bind_brand_business_verification_live_attempt"));
  assert.ok(!matched.calls.some(({ method, address }) => method === "POST" && address.href === provider));

  const unknownAfterCutoff = fixture({ anchorResponse: oldAnchor });
  assert.equal((await unknownAfterCutoff.invoke()).status, 503);
  assert.ok(!unknownAfterCutoff.calls.some(({ method, address }) => method === "POST" && address.href === provider));

  for (const list of [
    [inquiry({ referenceID: workspaceID })], [inquiry({ template: "itmpl_Other" })],
    [inquiry(), inquiry({ id: "inq_Duplicate" })],
  ]) {
    const ambiguous = fixture({ list });
    assert.equal((await ambiguous.invoke()).status, 502);
    assert.ok(!ambiguous.calls.some(({ method, address }) => method === "POST" && address.origin === "https://api.withpersona.com"));
  }
  const incomplete = fixture({ list: [inquiry()], listLinks: "https://unexpected.example.invalid/next" });
  assert.equal((await incomplete.invoke()).status, 502);
  assert.ok(!incomplete.calls.some(({ address }) => address.hostname === "unexpected.example.invalid"));
  assert.ok(!incomplete.calls.some(({ rpc }) => rpc?.startsWith("bind_")));
});

test("only returns already approved status from the scoped database and never treats a listing as approval", async () => {
  const recorded = fixture({
    list: [inquiry({ status: "approved" })],
    current: { status: "verified", can_start: true, provider_code: "persona_production" },
  });
  assert.deepEqual(await (await recorded.invoke()).json(), { ok: true, status: "verified" });
  assert.ok(recorded.calls.some(({ rpc }) => rpc === "get_my_brand_business_verification_live_status"));
  const notRecorded = fixture({ list: [inquiry({ status: "approved" })] });
  assert.equal((await notRecorded.invoke()).status, 502);
  const wrongMode = fixture({ current: { status: "verified", can_start: true, provider_code: "persona" } });
  assert.equal((await wrongMode.invoke()).status, 503);
});

test("rejects owner loss after provider work and scopes all terminal attempt responses", async () => {
  const expiredAuth = fixture({ authStatus: 401 });
  assert.equal((await expiredAuth.invoke()).status, 401);
  assert.equal(expiredAuth.calls.length, 1);
  for (const scenario of [
    { current: { status: "pending", can_start: false, provider_code: "persona_production" } },
    { currentStatus: 403, current: { code: "42501" } },
    { bindStatus: 403, bind: { code: "42501" } },
    { reserveStatus: 403, reservation: { code: "42501", message: "brand_workspace_owner_required" } },
  ]) {
    const denied = fixture(scenario);
    const response = await denied.invoke();
    assert.equal(response.status, 403);
    assert.deepEqual(await response.json(), { error: "brand_workspace_owner_required" });
  }
  const cases = [
    ["verified", 200, { ok: true, status: "verified" }],
    ["under_review", 200, { ok: true, status: "under_review" }],
    ["rejected", 409, { error: "verification_attempt_rejected" }],
  ];
  for (const [attempt_status, expectedStatus, body] of cases) {
    const scoped = fixture({ reservation: [{ attempt_id: attemptID, attempt_status }] });
    const response = await scoped.invoke();
    assert.equal(response.status, expectedStatus);
    assert.deepEqual(await response.json(), body);
    assert.ok(!scoped.calls.some(({ address }) => address.origin === "https://api.withpersona.com"));
  }
});
