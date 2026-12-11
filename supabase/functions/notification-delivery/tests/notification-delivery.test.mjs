import test from "node:test";
import assert from "node:assert/strict";
import {
  buildGenericNotificationEmail,
  classifyProviderResponse,
  classifyProviderStatus,
  isNotificationDeliveryTargetAllowed,
  matchesWorkerSecret,
  notificationEmailIdempotencyKey,
  sendBrevoNotificationEmail,
} from "../../_shared/notification-delivery.mjs";

test("notification email contains generic copy and stable provider idempotency metadata", async () => {
  const jobID = "d5f839e1-a93e-4a39-9d92-98332d65a3c1";
  const idempotencyKey = await notificationEmailIdempotencyKey(jobID);
  const payload = buildGenericNotificationEmail({
    email: "qa@example.test",
    siteOrigin: "https://staging.cosign.example/",
    from: "updates@cosign.example",
    senderName: "Cosign",
    idempotencyKey,
  });
  assert.ok(payload);
  assert.deepEqual(payload.to, [{ email: "qa@example.test" }]);
  assert.match(payload.headers.idempotencyKey, /^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i);
  assert.equal(await notificationEmailIdempotencyKey(jobID), idempotencyKey);
  assert.notEqual(idempotencyKey, jobID);
  assert.equal(payload.subject, "You have a new Cosign update");
  assert.match(payload.textContent, /new update waiting in Cosign/);
  assert.match(payload.htmlContent, /https:\/\/staging\.cosign\.example\/app/);
  assert.doesNotMatch(payload.textContent, /d5f839e1-a93e-4a39-9d92-98332d65a3c1/i);
  assert.doesNotMatch(payload.htmlContent, /d5f839e1-a93e-4a39-9d92-98332d65a3c1/i);
  const rendered = JSON.stringify(payload);
  for (const privateValue of ["notification_id", "campaign_id", "deal_id", "message body", "secret"]) {
    assert.equal(rendered.toLowerCase().includes(privateValue), false);
  }
});

test("notification email rejects unsafe origins, malformed addresses, and invalid keys", async () => {
  const common = {
    email: "qa@example.test",
    siteOrigin: "https://staging.cosign.example/",
    from: "updates@cosign.example",
    senderName: "Cosign",
    idempotencyKey: await notificationEmailIdempotencyKey("d5f839e1-a93e-4a39-9d92-98332d65a3c1"),
  };
  assert.equal(buildGenericNotificationEmail({ ...common, siteOrigin: "http://staging.cosign.example/" }), null);
  assert.equal(buildGenericNotificationEmail({ ...common, email: "not-an-email" }), null);
  assert.equal(buildGenericNotificationEmail({ ...common, senderName: "Cosign\nBcc: attacker@example.test" }), null);
  assert.equal(buildGenericNotificationEmail({ ...common, idempotencyKey: "invalid" }), null);
  assert.equal(await notificationEmailIdempotencyKey("not-a-job-uuid"), null);
});

test("provider responses distinguish retryable from permanent failures", () => {
  assert.deepEqual(classifyProviderStatus(202), { outcome: "delivered", errorCode: null });
  assert.deepEqual(classifyProviderStatus(429), { outcome: "retry", errorCode: "rate_limited" });
  assert.deepEqual(classifyProviderStatus(503), { outcome: "retry", errorCode: "provider_unavailable" });
  assert.deepEqual(classifyProviderStatus(400), { outcome: "failed", errorCode: "provider_rejected" });
});

test("Brevo duplicate idempotency response confirms prior acceptance", () => {
  assert.deepEqual(classifyProviderResponse(400, { code: "duplicate_parameter" }), {
    outcome: "delivered",
    errorCode: null,
  });
  assert.deepEqual(classifyProviderResponse(400, { code: "invalid_parameter" }), {
    outcome: "failed",
    errorCode: "provider_rejected",
  });
  assert.deepEqual(classifyProviderResponse(503, { code: "provider_error" }), {
    outcome: "retry",
    errorCode: "provider_unavailable",
  });
});

test("Brevo request uses one recipient, the stable idempotency key, and no private event data", async () => {
  const idempotencyKey = await notificationEmailIdempotencyKey("d5f839e1-a93e-4a39-9d92-98332d65a3c1");
  const payload = buildGenericNotificationEmail({
    email: "qa@example.test",
    siteOrigin: "https://staging.cosign.example",
    from: "updates@cosign.example",
    senderName: "Cosign",
    idempotencyKey,
  });
  let request;
  const result = await sendBrevoNotificationEmail({
    payload,
    apiKey: "unit-test-api-key",
    fetcher: async (url, options) => {
      request = { url, options };
      return new Response(JSON.stringify({ messageId: "brevo-message-id" }), { status: 201 });
    },
  });

  assert.deepEqual(result, { outcome: "delivered", errorCode: null });
  assert.equal(request.url, "https://api.brevo.com/v3/smtp/email");
  assert.equal(request.options.method, "POST");
  assert.equal(request.options.headers["api-key"], "unit-test-api-key");
  const sent = JSON.parse(request.options.body);
  assert.deepEqual(sent.to, [{ email: "qa@example.test" }]);
  assert.deepEqual(sent.headers, { idempotencyKey });
  for (const privateValue of ["d5f839e1-a93e-4a39-9d92-98332d65a3c1", "deal_id", "campaign_id", "notification_id"]) {
    assert.equal(request.options.body.toLowerCase().includes(privateValue.toLowerCase()), false);
  }
});

test("Brevo duplicate replay is recorded as accepted; transient failures stay retryable", async () => {
  const requestOptions = {
    payload: { headers: { idempotencyKey: "d5f839e1-a93e-4a39-9d92-98332d65a3c1" } },
    apiKey: "unit-test-api-key",
  };
  const duplicate = await sendBrevoNotificationEmail({
    ...requestOptions,
    fetcher: async () => new Response(JSON.stringify({ code: "duplicate_parameter" }), { status: 400 }),
  });
  assert.deepEqual(duplicate, { outcome: "delivered", errorCode: null });

  const transient = await sendBrevoNotificationEmail({
    ...requestOptions,
    fetcher: async () => new Response("unavailable", { status: 503 }),
  });
  assert.deepEqual(transient, { outcome: "retry", errorCode: "provider_unavailable" });

  const network = await sendBrevoNotificationEmail({
    ...requestOptions,
    fetcher: async () => { throw new TypeError("network error"); },
  });
  assert.deepEqual(network, { outcome: "retry", errorCode: "network_error" });
});

test("delivery target gate requires explicit enablement and environment/project match", () => {
  const staging = "https://uezrfdruqotvwzlzglqi.supabase.co";
  const otherStaging = "https://other-qa-project.supabase.co";
  const production = "https://hecmarjdbxnconcipnxp.supabase.co";
  const isAllowed = (enabled, backendEnvironment, supabaseURL) =>
    isNotificationDeliveryTargetAllowed({ enabled, backendEnvironment, supabaseURL });

  assert.equal(isAllowed(false, "staging", staging), false);
  assert.equal(isAllowed(true, "staging", staging), true);
  assert.equal(isAllowed(true, "staging", production), false);
  assert.equal(isAllowed(true, "staging", otherStaging), false);
  assert.equal(isAllowed(true, "production", production), true);
  assert.equal(isAllowed(false, "production", production), false);
  assert.equal(isAllowed(true, "production", staging), false);
  assert.equal(isAllowed(true, "development", staging), false);
  assert.equal(isAllowed(true, "staging", "http://uezrfdruqotvwzlzglqi.supabase.co"), false);
  assert.equal(isAllowed(true, "staging", "https://user:pass@uezrfdruqotvwzlzglqi.supabase.co"), false);
  assert.equal(isAllowed(true, "staging", "https://uezrfdruqotvwzlzglqi.supabase.co:8443"), false);
  assert.equal(isAllowed(true, "staging", "https://uezrfdruqotvwzlzglqi.supabase.co/custom-path"), false);
});

test("worker authentication rejects short and incorrect secrets", async () => {
  assert.equal(await matchesWorkerSecret("short", "short"), false);
  assert.equal(await matchesWorkerSecret("wrong-secret-value-that-is-long-enough", "right-secret-value-that-is-long-enough"), false);
  assert.equal(await matchesWorkerSecret("a-secure-worker-secret-with-32-chars", "a-secure-worker-secret-with-32-chars"), true);
});
