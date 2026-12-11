import assert from "node:assert/strict";
import test from "node:test";
import {
  createPersonaBusinessVerificationStartHandler,
  createPersonaBusinessVerificationWebhookHandler,
  personaBusinessVerificationTargetAllowed,
  verifyPersonaSignature,
} from "../../_shared/persona-business-verification.mjs";

const supabaseURL = "https://uezrfdruqotvwzlzglqi.supabase.co";
const workspaceID = "97000000-0000-0000-0000-000000000001";
const actorID = "97000000-0000-0000-0000-000000000002";
const attemptID = "97000000-0000-0000-0000-000000000003";
const requestID = "97000000-0000-0000-0000-000000000004";
const nextRequestID = "97000000-0000-0000-0000-000000000005";
const inquiryID = "inq_A1b2C3d4E5f6G7h8";
const earlierInquiryID = "inq_earlierA1b2C3d4";
const templateID = "itmpl_A1b2C3d4E5f6G7h8";
const webhookSecret = "persona_test_webhook_secret_with_sufficient_entropy";
const now = Date.parse("2026-11-04T19:00:00.000Z");
const inquiryCollectionURL = "https://api.withpersona.com/api/v1/inquiries";
const creationAnchorPath = "/rpc/get_persona_brand_verification_creation_anchor";
const creationAnchor = "2026-11-01T13:00:00.000Z";

function environment(overrides = {}) {
  return {
    COSIGN_PERSONA_BUSINESS_VERIFICATION_ENABLED: "true",
    COSIGN_PERSONA_BUSINESS_VERIFICATION_MODE: "sandbox",
    COSIGN_BACKEND_ENV: "staging",
    SUPABASE_URL: supabaseURL,
    SUPABASE_PUBLISHABLE_KEYS: JSON.stringify({ default: "sb_publishable_unit" }),
    SUPABASE_SECRET_KEYS: JSON.stringify({ default: "sb_secret_unit" }),
    PERSONA_SANDBOX_API_KEY: "persona_sandbox_0123456789abcdef0123456789",
    PERSONA_BUSINESS_VERIFICATION_TEMPLATE_ID: templateID,
    PERSONA_BUSINESS_VERIFICATION_WEBHOOK_SECRET: webhookSecret,
    ...overrides,
  };
}

function request(body = { workspace_id: workspaceID, request_id: requestID }, headers = {}) {
  return new Request(`${supabaseURL}/functions/v1/brand-business-verification`, {
    method: "POST",
    headers: {
      authorization: "Bearer user_access_token",
      "content-type": "application/json",
      ...headers,
    },
    body: JSON.stringify(body),
  });
}

function checkCreationAnchorRequest(options) {
  assert.equal(options.method, "POST");
  assert.equal(options.headers.apikey, "sb_secret_unit");
  assert.deepEqual(JSON.parse(options.body), {
    p_workspace_id: workspaceID, p_actor_user_id: actorID, p_attempt_id: attemptID,
  });
}

function checkInquiryCollectionRequest(address, options, after = null) {
  const url = new URL(address);
  assert.equal(`${url.origin}${url.pathname}`, inquiryCollectionURL);
  assert.equal(options.method, "GET");
  assert.equal(options.body, undefined);
  assert.equal(options.headers.Authorization, "Bearer persona_sandbox_0123456789abcdef0123456789");
  assert.equal(options.headers["Persona-Version"], "2026-09-29");
  assert.equal(url.searchParams.get("filter[reference-id]"), workspaceID);
  assert.equal(url.searchParams.get("page[size]"), "10");
  assert.equal(url.searchParams.get("page[after]"), after);
  assert.deepEqual(new Set(url.searchParams.get("fields[inquiry]").split(",")),
    new Set(["reference-id", "status", "created-at", "inquiry-template"]));
}

function personaInquiry({
  id = inquiryID, reference = workspaceID, template = templateID,
  status = "pending", createdAt = "2026-11-01T13:00:01.000Z",
} = {}) {
  return {
    type: "inquiry",
    id,
    attributes: { "reference-id": reference, status, "created-at": createdAt },
    relationships: { "inquiry-template": { data: { type: "inquiry-template", id: template } } },
  };
}

function inquiryPage(data = [], next = null) {
  return { data, links: { next } };
}

function reconciliationFixture(onFetch) {
  const calls = [];
  const handler = createPersonaBusinessVerificationStartHandler({
    env: environment(),
    fetcher: async (url, options = {}) => {
      const address = String(url);
      calls.push({ address, options });
      if (address.endsWith("/auth/v1/user")) return Response.json({ id: actorID });
      if (address.endsWith("/rpc/reserve_brand_business_verification_attempt")) {
        return Response.json([{
          attempt_id: attemptID, request_id: requestID,
          provider_reference: null, attempt_status: "creating",
        }]);
      }
      return onFetch(address, options);
    },
  });
  return { calls, handler };
}

test("only explicit Persona Sandbox Staging is an allowed target", () => {
  const target = {
    enabled: "true", mode: "sandbox", backendEnvironment: "staging", supabaseURL,
  };
  assert.equal(personaBusinessVerificationTargetAllowed(target), true);
  assert.equal(personaBusinessVerificationTargetAllowed({ ...target, enabled: "false" }), false);
  assert.equal(personaBusinessVerificationTargetAllowed({ ...target, mode: "production" }), false);
  assert.equal(personaBusinessVerificationTargetAllowed({ ...target, backendEnvironment: "production" }), false);
  assert.equal(personaBusinessVerificationTargetAllowed({ ...target, supabaseURL: "https://other.supabase.co" }), false);
  assert.equal(personaBusinessVerificationTargetAllowed({ ...target, supabaseURL: "http://uezrfdruqotvwzlzglqi.supabase.co" }), false);
});

test("the start flow is disabled by default and rejects malformed or unauthenticated calls", async () => {
  let calls = 0;
  const disabled = createPersonaBusinessVerificationStartHandler({
    env: environment({ COSIGN_PERSONA_BUSINESS_VERIFICATION_ENABLED: "false" }),
    fetcher: async () => { calls += 1; throw new Error("unexpected network"); },
  });
  assert.equal((await disabled(request())).status, 404);

  const handler = createPersonaBusinessVerificationStartHandler({
    env: environment(), fetcher: async () => { calls += 1; throw new Error("unexpected network"); },
  });
  assert.equal((await handler(request({ workspace_id: "not-a-uuid", request_id: requestID }))).status, 400);
  assert.equal((await handler(request(undefined, { authorization: "" }))).status, 401);
  assert.equal((await handler(request(undefined, { "content-type": "text/plain" }))).status, 415);
  assert.equal(calls, 0);
});

test("creates an idempotent inquiry without passing business data and returns only its hosted link", async () => {
  const calls = [];
  const handler = createPersonaBusinessVerificationStartHandler({
    env: environment(),
    fetcher: async (url, options = {}) => {
      const address = String(url);
      calls.push({ address, options });
      if (address.endsWith("/auth/v1/user")) return Response.json({ id: actorID });
      if (address.endsWith("/rpc/reserve_brand_business_verification_attempt")) {
        assert.equal(JSON.parse(options.body).p_request_id, nextRequestID);
        return Response.json([{
          attempt_id: attemptID, request_id: requestID,
          provider_reference: null, attempt_status: "creating",
        }]);
      }
      if (address.endsWith(creationAnchorPath)) {
        checkCreationAnchorRequest(options);
        return Response.json(creationAnchor);
      }
      if (address.startsWith(`${inquiryCollectionURL}?`)) {
        checkInquiryCollectionRequest(address, options);
        return Response.json(inquiryPage());
      }
      if (address === inquiryCollectionURL) {
        assert.equal(options.method, "POST");
        assert.equal(options.headers["Idempotency-Key"], `cosign_brand_verification_create_${attemptID}`);
        assert.equal(options.headers["Persona-Version"], "2026-09-29");
        const body = JSON.parse(options.body);
        assert.deepEqual(body, { data: { attributes: {
          "inquiry-template-id": templateID,
          "reference-id": workspaceID,
        } } });
        return Response.json({
          data: {
            id: inquiryID,
            attributes: {
              "created-at": new Date(now).toISOString(),
              fields: { "name-first": { value: "Private PII that must not leave Persona" } },
            },
          },
          meta: { "one-time-link": "https://withpersona.com/verify?code=one-time" },
        }, { status: 201 });
      }
      if (address.endsWith("/rpc/bind_brand_business_verification_attempt")) {
        assert.deepEqual(JSON.parse(options.body), {
          p_attempt_id: attemptID,
          p_actor_user_id: actorID,
          p_provider_reference: inquiryID,
          p_provider_created_at: new Date(now).toISOString(),
        });
        return Response.json(true);
      }
      if (address.endsWith("/rpc/get_my_brand_business_verification_status")) {
        assert.equal(options.headers.apikey, "sb_publishable_unit");
        assert.equal(options.headers.Authorization, "Bearer user_access_token");
        assert.deepEqual(JSON.parse(options.body), { p_workspace_id: workspaceID });
        return Response.json([{ status: "pending", provider_code: "persona", can_start: true }]);
      }
      throw new Error(`Unexpected request: ${address}`);
    },
  });

  const response = await handler(request({ workspace_id: workspaceID, request_id: nextRequestID }));
  assert.equal(response.status, 200);
  const body = await response.json();
  assert.deepEqual(body, {
    ok: true, status: "pending", hosted_url: "https://withpersona.com/verify?code=one-time",
  });
  assert.equal(JSON.stringify(body).includes("Private PII"), false);
  assert.equal(calls.length, 7);
  assert.equal(calls[2].address.endsWith(creationAnchorPath), true);
  assert.equal(calls[3].options.method, "GET");
  assert.equal(calls[4].options.method, "POST");
});

test("rejects Persona links with an unpinned origin shape before binding the inquiry", async () => {
  const invalidLinks = [
    "http://withpersona.com/verify?code=one-time",
    "https://withpersona.com:8443/verify?code=one-time",
    "https://withpersona.com:443/verify?code=one-time",
    "https://withpersona.com/verify?code=one-time#unexpected",
    "https://withpersona.com/verify?code=one-time#",
    "https://user@withpersona.com/verify?code=one-time",
    "https://withpersona.com.evil.test/verify?code=one-time",
    "https://inquiry.withpersona.com.evil.test/verify?code=one-time",
    "https://api.withpersona.com/verify?code=one-time",
    "https://withpersona.com/verify/extra?code=one-time",
    `https://withpersona.com/verify?code=${"a".repeat(2050)}`,
  ];

  for (const hostedURL of invalidLinks) {
    let bindCalled = false;
    const handler = createPersonaBusinessVerificationStartHandler({
      env: environment(),
      fetcher: async (url, options = {}) => {
        const address = String(url);
        if (address.endsWith("/auth/v1/user")) return Response.json({ id: actorID });
        if (address.endsWith("/rpc/reserve_brand_business_verification_attempt")) {
          return Response.json([{
            attempt_id: attemptID, request_id: requestID,
            provider_reference: null, attempt_status: "creating",
          }]);
        }
        if (address.endsWith(creationAnchorPath)) return Response.json(creationAnchor);
        if (address.startsWith(`${inquiryCollectionURL}?`)) {
          checkInquiryCollectionRequest(address, options);
          return Response.json(inquiryPage());
        }
        if (address === inquiryCollectionURL) {
          return Response.json({
            data: { id: inquiryID, attributes: { "created-at": new Date(now).toISOString() } },
            meta: { "one-time-link": hostedURL },
          }, { status: 201 });
        }
        if (address.endsWith("/rpc/bind_brand_business_verification_attempt")) {
          bindCalled = true;
          return Response.json(true);
        }
        throw new Error(`Unexpected request: ${address}`);
      },
    });

    const response = await handler(request());
    assert.equal(response.status, 502, `Rejected hosted URL: ${hostedURL.slice(0, 96)}`);
    assert.deepEqual(await response.json(), { error: "verification_link_unavailable" });
    assert.equal(bindCalled, false, "an invalid hosted URL must not bind an inquiry to the workspace");
  }
});

test("recovers a unique unbound inquiry after the provider create key has aged out", async () => {
  const otherTemplate = personaInquiry({
    id: "inq_otherTemplateA1b2", template: "itmpl_otherTemplateA1b2", createdAt: "2026-11-01T13:00:02.000Z",
  });
  const recovered = personaInquiry();
  const historical = personaInquiry({ id: earlierInquiryID, createdAt: "2026-11-01T12:59:59.000Z" });
  const { calls, handler } = reconciliationFixture((address, options) => {
    if (address.endsWith(creationAnchorPath)) {
      checkCreationAnchorRequest(options);
      return Response.json(creationAnchor);
    }
    if (address.startsWith(`${inquiryCollectionURL}?`)) {
      const after = new URL(address).searchParams.get("page[after]");
      if (after == null) {
        checkInquiryCollectionRequest(address, options);
        return Response.json(inquiryPage([otherTemplate], `${inquiryCollectionURL}?page[after]=providerCursor`));
      }
      checkInquiryCollectionRequest(address, options, otherTemplate.id);
      return Response.json(inquiryPage([recovered, historical]));
    }
    if (address.endsWith("/rpc/bind_brand_business_verification_attempt")) {
      assert.deepEqual(JSON.parse(options.body), {
        p_attempt_id: attemptID, p_actor_user_id: actorID, p_provider_reference: recovered.id,
        p_provider_created_at: recovered.attributes["created-at"],
      });
      return Response.json(true);
    }
    if (address.endsWith(`/inquiries/${recovered.id}/generate-one-time-link`)) {
      assert.equal(options.headers["Idempotency-Key"], `cosign_brand_verification_resume_${attemptID}_${nextRequestID}`);
      return Response.json({ meta: { "one-time-link": "https://inquiry.withpersona.com/verify?code=recovered" } });
    }
    if (address.endsWith("/rpc/get_my_brand_business_verification_status")) {
      return Response.json([{ status: "pending", provider_code: "persona", can_start: true }]);
    }
    assert.fail(`Unexpected recovery request: ${address}`);
  });

  const response = await handler(request({ workspace_id: workspaceID, request_id: nextRequestID }));
  assert.equal(response.status, 200);
  assert.deepEqual(await response.json(), {
    ok: true, status: "resumed", hosted_url: "https://inquiry.withpersona.com/verify?code=recovered",
  });
  assert.equal(calls.some(({ address }) => address === inquiryCollectionURL), false);
  assert.deepEqual(calls.slice(2).map(({ address }) => new URL(address).pathname.split("/").at(-1)), [
    "get_persona_brand_verification_creation_anchor", "inquiries", "inquiries",
    "bind_brand_business_verification_attempt", "generate-one-time-link", "get_my_brand_business_verification_status",
  ]);
});

test("does not create an inquiry on a missing, unavailable, or malformed reservation anchor", async (t) => {
  for (const [name, body, status, expectedStatus = 503, error = "verification_temporarily_unavailable"] of [
    ["missing", null, 200],
    ["array instead of scalar", [creationAnchor], 200],
    ["malformed", "not a timestamp", 200],
    ["service access denied", { code: "42501" }, 403, 403, "brand_workspace_owner_required"],
  ]) {
    await t.test(name, async () => {
      const { calls, handler } = reconciliationFixture((address, options) => {
        assert.equal(address.endsWith(creationAnchorPath), true);
        checkCreationAnchorRequest(options);
        return Response.json(body, { status });
      });
      const response = await handler(request());
      assert.equal(response.status, expectedStatus);
      assert.deepEqual(await response.json(), { error });
      assert.equal(calls.length, 3);
      assert.equal(calls[2].address.endsWith(creationAnchorPath), true);
      checkCreationAnchorRequest(calls[2].options);
    });
  }
});

test("reactivates an expired recovered inquiry before binding or requesting a hosted link", async (t) => {
  for (const [name, reactivated] of [["confirmed", true], ["unconfirmed", false]]) {
    await t.test(name, async () => {
      const { calls, handler } = reconciliationFixture((address, options) => {
        if (address.endsWith(creationAnchorPath)) return Response.json(creationAnchor);
        if (address.startsWith(`${inquiryCollectionURL}?`)) {
          return Response.json(inquiryPage([personaInquiry({ status: "expired" })]));
        }
        if (address.endsWith(`/inquiries/${inquiryID}/resume`)) {
          assert.equal(options.headers["Idempotency-Key"], `cosign_brand_verification_reactivate_${attemptID}_${requestID}`);
          return Response.json({}, { status: reactivated ? 200 : 503 });
        }
        if (address.endsWith("/rpc/bind_brand_business_verification_attempt")) return Response.json(true);
        if (address.endsWith(`/inquiries/${inquiryID}/generate-one-time-link`)) {
          return Response.json({ meta: { "one-time-link": "https://withpersona.com/verify?code=reactivated" } });
        }
        assert.equal(address.endsWith("/rpc/get_my_brand_business_verification_status"), true);
        return Response.json([{ status: "pending", provider_code: "persona", can_start: true }]);
      });
      const response = await handler(request());
      const steps = calls.slice(2).map(({ address }) => new URL(address).pathname.split("/").at(-1));
      if (reactivated) {
        assert.equal(response.status, 200);
        assert.deepEqual(await response.json(), {
          ok: true, status: "resumed", hosted_url: "https://withpersona.com/verify?code=reactivated",
        });
        assert.deepEqual(steps, ["get_persona_brand_verification_creation_anchor", "inquiries", "resume",
          "bind_brand_business_verification_attempt", "generate-one-time-link", "get_my_brand_business_verification_status"]);
      } else {
        assert.equal(response.status, 502);
        assert.deepEqual(await response.json(), { error: "verification_link_unavailable" });
        assert.deepEqual(steps, ["get_persona_brand_verification_creation_anchor", "inquiries", "resume"]);
      }
    });
  }
});

test("does not create or bind if the provider inquiry listing cannot establish one safe result", async (t) => {
  const candidate = personaInquiry();
  const next = `${inquiryCollectionURL}?page[after]=${candidate.id}`;
  for (const [name, page, status = 200] of [
    ["wrong workspace", inquiryPage([personaInquiry({ reference: actorID })])],
    ["multiple candidates", inquiryPage([candidate, personaInquiry({ id: "inq_anotherA1b2" })])],
    ["duplicate id", inquiryPage([candidate, candidate])],
    ["malformed timestamp", inquiryPage([personaInquiry({ createdAt: "not a timestamp" })])],
    ["out-of-order timestamps", inquiryPage([
      personaInquiry({ id: earlierInquiryID, createdAt: "2026-11-01T12:59:59.000Z" }), candidate,
    ])],
    ["malformed template", inquiryPage([personaInquiry({ template: "bad-template" })])],
    ["unknown pagination state", { data: [] }],
    ["more pages without a cursor", inquiryPage([], next)],
    ["provider unavailable", { error: "temporarily_unavailable" }, 503],
  ]) {
    await t.test(name, async () => {
      const { calls, handler } = reconciliationFixture((address) => {
        if (address.endsWith(creationAnchorPath)) return Response.json(creationAnchor);
        assert.equal(address.startsWith(`${inquiryCollectionURL}?`), true);
        return Response.json(page, { status });
      });
      const response = await handler(request());
      assert.equal(response.status, 502);
      assert.deepEqual(await response.json(), { error: "verification_link_unavailable" });
      assert.equal(calls.length, 4);
      checkInquiryCollectionRequest(calls[3].address, calls[3].options);
    });
  }
});

test("never binds a candidate while the bounded inquiry listing remains incomplete", async () => {
  const records = [personaInquiry(), ...[1, 2, 3].map((index) => personaInquiry({
    id: `inq_unrelated${index}`, template: "itmpl_unrelated", createdAt: creationAnchor,
  }))];
  let pageIndex = 0;
  const { calls, handler } = reconciliationFixture((address) => {
    if (address.endsWith(creationAnchorPath)) return Response.json(creationAnchor);
    assert.equal(address.startsWith(`${inquiryCollectionURL}?`), true);
    return Response.json(inquiryPage([records[pageIndex++]], `${inquiryCollectionURL}?page[after]=providerCursor`));
  });
  const response = await handler(request());
  assert.equal(response.status, 502);
  assert.deepEqual(await response.json(), { error: "verification_link_unavailable" });
  const pages = calls.slice(3);
  assert.equal(pages.length, records.length);
  for (const [index, page] of pages.entries()) {
    checkInquiryCollectionRequest(page.address, page.options, records[index - 1]?.id ?? null);
  }
});

test("binds an already decided inquiry without using its listing status to grant verification", async (t) => {
  for (const [serverStatus, expectedStatus, expectedBody] of [
    ["pending", 502, { error: "verification_link_unavailable" }],
    ["under_review", 200, { ok: true, status: "under_review" }],
    ["verified", 200, { ok: true, status: "verified" }],
  ]) {
    await t.test(serverStatus, async () => {
      const { calls, handler } = reconciliationFixture((address, options) => {
        if (address.endsWith(creationAnchorPath)) return Response.json(creationAnchor);
        if (address.startsWith(`${inquiryCollectionURL}?`)) {
          return Response.json(inquiryPage([personaInquiry({ status: "approved" })]));
        }
        if (address.endsWith("/rpc/bind_brand_business_verification_attempt")) {
          assert.equal(JSON.parse(options.body).p_provider_reference, inquiryID);
          return Response.json(true);
        }
        assert.equal(address.endsWith("/rpc/get_my_brand_business_verification_status"), true);
        return Response.json([{ status: serverStatus, provider_code: "persona", can_start: serverStatus === "pending" }]);
      });
      const response = await handler(request());
      assert.equal(response.status, expectedStatus);
      assert.deepEqual(await response.json(), expectedBody);
      assert.deepEqual(calls.slice(2).map(({ address }) => new URL(address).pathname.split("/").at(-1)), [
        "get_persona_brand_verification_creation_anchor", "inquiries", "bind_brand_business_verification_attempt",
        "get_my_brand_business_verification_status",
      ]);
    });
  }
});

test("resumes the existing inquiry with a fresh idempotent one-time link", async () => {
  let generated = false;
  const handler = createPersonaBusinessVerificationStartHandler({
    env: environment(),
    fetcher: async (url, options = {}) => {
      const address = String(url);
      if (address.endsWith("/auth/v1/user")) return Response.json({ id: actorID });
      if (address.endsWith("/rpc/reserve_brand_business_verification_attempt")) {
        return Response.json([{
          attempt_id: attemptID, request_id: requestID,
          provider_reference: inquiryID, attempt_status: "pending",
        }]);
      }
      if (address.endsWith(`/inquiries/${inquiryID}/generate-one-time-link`)) {
        generated = true;
        assert.equal(options.headers["Idempotency-Key"],
          `cosign_brand_verification_resume_${attemptID}_${nextRequestID}`);
        return Response.json({ meta: { "one-time-link": "https://inquiry.withpersona.com/verify?code=resume" } });
      }
      if (address.endsWith("/rpc/get_my_brand_business_verification_status")) {
        assert.equal(generated, true);
        return Response.json([{ status: "pending", provider_code: "persona", can_start: true }]);
      }
      throw new Error(`Unexpected request: ${address}`);
    },
  });
  const response = await handler(request({ workspace_id: workspaceID, request_id: nextRequestID }));
  assert.equal(response.status, 200);
  assert.deepEqual(await response.json(), {
    ok: true, status: "resumed", hosted_url: "https://inquiry.withpersona.com/verify?code=resume",
  });
  assert.equal(generated, true);
});

test("returns a terminal outcome for an exact closed attempt without calling Persona", async () => {
  for (const [attemptStatus, error] of [
    ["action_required", "verification_attempt_restart_required"],
    ["rejected", "verification_attempt_rejected"],
    ["superseded", "verification_attempt_superseded"],
  ]) {
    let calls = 0;
    const handler = createPersonaBusinessVerificationStartHandler({
      env: environment(),
      fetcher: async (url) => {
        calls += 1;
        if (url === `${supabaseURL}/auth/v1/user`) return Response.json({ id: actorID });
        if (url === `${supabaseURL}/rest/v1/rpc/reserve_brand_business_verification_attempt`) {
          return Response.json([{
            attempt_id: attemptID, request_id: requestID,
            provider_reference: inquiryID, attempt_status: attemptStatus,
          }]);
        }
        throw new Error("A terminal retry must not call Persona or bind an inquiry");
      },
    });
    const response = await handler(request());
    assert.equal(response.status, 409);
    assert.deepEqual(await response.json(), { error });
    assert.equal(calls, 2);
  }
});

test("rechecks workspace owner and pending status with the caller before returning a link", async () => {
  for (const [readBody, readStatus, expectedStatus, expectedBody] of [
    [[{ status: "pending", provider_code: "persona", can_start: false }], 200, 403,
      { error: "brand_workspace_owner_required" }],
    [{ code: "42501" }, 403, 403, { error: "brand_workspace_owner_required" }],
    [[{ status: "pending", provider_code: "stripe_test", can_start: true }], 200, 503,
      { error: "verification_temporarily_unavailable" }],
    [[{ status: "action_required", provider_code: "persona", can_start: true }], 200, 503,
      { error: "verification_temporarily_unavailable" }],
    [[{ status: "verified", provider_code: "persona", can_start: false }], 200, 200,
      { ok: true, status: "verified" }],
    [[{ status: "under_review", provider_code: "persona", can_start: false }], 200, 200,
      { ok: true, status: "under_review" }],
  ]) {
    const handler = createPersonaBusinessVerificationStartHandler({
      env: environment(),
      fetcher: async (url, options = {}) => {
        if (url.endsWith("/auth/v1/user")) return Response.json({ id: actorID });
        if (url.endsWith("/rpc/reserve_brand_business_verification_attempt")) {
          return Response.json([{
            attempt_id: attemptID, request_id: requestID,
            provider_reference: inquiryID, attempt_status: "pending",
          }]);
        }
        if (url.endsWith(`/inquiries/${inquiryID}/generate-one-time-link`)) {
          return Response.json({ meta: { "one-time-link": "https://withpersona.com/verify?code=resume" } });
        }
        assert.equal(url, `${supabaseURL}/rest/v1/rpc/get_my_brand_business_verification_status`);
        assert.equal(options.headers.apikey, "sb_publishable_unit");
        assert.equal(options.headers.Authorization, "Bearer user_access_token");
        return Response.json(readBody, { status: readStatus });
      },
    });
    const response = await handler(request());
    assert.equal(response.status, expectedStatus);
    assert.deepEqual(await response.json(), expectedBody);
  }
});

async function sign(secret, timestamp, body) {
  const key = await crypto.subtle.importKey(
    "raw", new TextEncoder().encode(secret), { name: "HMAC", hash: "SHA-256" }, false, ["sign"],
  );
  const bytes = await crypto.subtle.sign(
    "HMAC", key, new TextEncoder().encode(`${timestamp}.${body}`),
  );
  return Array.from(new Uint8Array(bytes), (byte) => byte.toString(16).padStart(2, "0")).join("");
}

function webhookBody({ eventName = "inquiry.approved", providerTemplate = templateID } = {}) {
  return JSON.stringify({ data: {
    id: "evt_123456789",
    attributes: {
      name: eventName,
      "created-at": new Date(now).toISOString(),
      payload: { data: {
        id: inquiryID,
        attributes: {
          status: eventName === "inquiry.approved" ? "approved" : "marked-for-review",
          "reference-id": workspaceID,
          fields: { "business-name": { value: "Private business data" } },
        },
        relationships: { "inquiry-template": { data: { id: providerTemplate } } },
      } },
    },
  } });
}

async function signedWebhookRequest(body, overrides = {}) {
  const timestamp = Math.floor(now / 1000).toString();
  const signature = await sign(webhookSecret, timestamp, body);
  return new Request(`${supabaseURL}/functions/v1/persona-business-verification-webhook`, {
    method: "POST",
    headers: {
      "content-type": "application/json",
      "persona-signature": `t=${timestamp},v1=${signature}`,
      ...overrides,
    },
    body,
  });
}

test("valid signed provider events record only normalized status and payload hash", async () => {
  const rawBody = webhookBody();
  let recorded;
  const handler = createPersonaBusinessVerificationWebhookHandler({
    env: environment(), now: () => now,
    fetcher: async (url, options = {}) => {
      const address = String(url);
      assert.equal(address, `${supabaseURL}/rest/v1/rpc/record_persona_brand_business_verification_event`);
      recorded = JSON.parse(options.body);
      assert.equal(options.headers.apikey, "sb_secret_unit");
      return new Response(null, { status: 204 });
    },
  });
  const response = await handler(await signedWebhookRequest(rawBody));
  assert.equal(response.status, 200);
  assert.deepEqual(await response.json(), { ok: true });
  assert.equal(recorded.p_provider_event_id, "evt_123456789");
  assert.equal(recorded.p_workspace_id, workspaceID);
  assert.equal(recorded.p_provider_reference, inquiryID);
  assert.equal(recorded.p_status, "verified");
  assert.match(recorded.p_payload_sha256, /^[0-9a-f]{64}$/);
  assert.equal(JSON.stringify(recorded).includes("Private business data"), false);
});

test("webhook signature rotation, replay window, invalid signature, and template binding fail closed", async () => {
  const timestamp = Math.floor(now / 1000).toString();
  const rawBody = webhookBody({ eventName: "inquiry.marked-for-review" });
  const oldSecret = "persona_previous_secret_with_enough_entropy";
  const currentSig = await sign(webhookSecret, timestamp, rawBody);
  const oldSig = await sign(oldSecret, timestamp, rawBody);
  assert.equal(await verifyPersonaSignature(
    rawBody, `t=${timestamp},v1=${oldSig} t=${timestamp},v1=${currentSig}`,
    [webhookSecret], now,
  ), true);
  assert.equal(await verifyPersonaSignature(
    rawBody, `t=${timestamp - 600},v1=${currentSig}`, [webhookSecret], now,
  ), false);

  let calls = 0;
  const handler = createPersonaBusinessVerificationWebhookHandler({
    env: environment(), now: () => now,
    fetcher: async () => { calls += 1; return new Response(null, { status: 204 }); },
  });
  const invalid = await handler(new Request("https://hook.test", {
    method: "POST", headers: { "persona-signature": `t=${timestamp},v1=${"0".repeat(64)}` },
    body: rawBody,
  }));
  assert.equal(invalid.status, 401);

  const mismatch = webhookBody({ providerTemplate: "itmpl_wrong" });
  const mismatchResponse = await handler(await signedWebhookRequest(mismatch));
  assert.equal(mismatchResponse.status, 400);
  assert.equal(calls, 0);
});

test("unneeded signed event types are acknowledged without database mutation", async () => {
  let calls = 0;
  const handler = createPersonaBusinessVerificationWebhookHandler({
    env: environment(), now: () => now,
    fetcher: async () => { calls += 1; throw new Error("unexpected RPC"); },
  });
  const response = await handler(await signedWebhookRequest(webhookBody({ eventName: "inquiry.started" })));
  assert.equal(response.status, 200);
  assert.deepEqual(await response.json(), { ok: true, ignored: true });
  assert.equal(calls, 0);
});
