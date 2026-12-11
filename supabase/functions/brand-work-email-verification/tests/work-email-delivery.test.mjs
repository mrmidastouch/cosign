import assert from "node:assert/strict";
import test from "node:test";

import {
  configuredWorkEmailProvider,
  sendBrandWorkEmail,
} from "../../_shared/work-email-delivery.mjs";

const validEmail = "creator@example.test";
const validToken = "A".repeat(43);

function env(values) {
  return { get: (name) => values[name] };
}

test("Brevo is selected by default when its key is configured", () => {
  assert.deepEqual(configuredWorkEmailProvider(env({
    BREVO_API_KEY: "brevo-test-key",
    RESEND_API_KEY: "resend-test-key",
  })), { name: "brevo", apiKey: "brevo-test-key" });
});

test("an explicit provider selection never falls back to another provider", () => {
  assert.equal(configuredWorkEmailProvider(env({
    COSIGN_EMAIL_PROVIDER: "brevo",
    RESEND_API_KEY: "resend-test-key",
  })), null);
  assert.equal(configuredWorkEmailProvider(env({
    COSIGN_EMAIL_PROVIDER: "smtp",
    BREVO_API_KEY: "brevo-test-key",
  })), null);
});

test("Brevo sends the existing one-time verification link with the API-key header", async () => {
  let captured;
  const delivered = await sendBrandWorkEmail({
    email: validEmail,
    token: validToken,
    siteOrigin: "https://staging.example.test",
    provider: "brevo",
    apiKey: "brevo-test-key",
    from: "verify@example.test",
    senderName: "Cosign",
    fetcher: async (url, options) => {
      captured = { url, options };
      return new Response(null, { status: 201 });
    },
  });

  assert.equal(delivered, true);
  assert.equal(captured.url, "https://api.brevo.com/v3/smtp/email");
  assert.equal(captured.options.headers["api-key"], "brevo-test-key");
  assert.equal(captured.options.headers.Authorization, undefined);
  const body = JSON.parse(captured.options.body);
  assert.deepEqual(body.sender, { email: "verify@example.test", name: "Cosign" });
  assert.deepEqual(body.to, [{ email: validEmail }]);
  assert.match(body.textContent, new RegExp(`#token=${validToken}`));
  assert.match(body.textContent, /Brand profile/);
  assert.doesNotMatch(body.textContent, /Brand workspace/);
  assert.match(body.htmlContent, /<!doctype html>/i);
  assert.match(body.htmlContent, /<html lang="en">/);
  assert.match(body.htmlContent, /Verify your work email/);
  assert.match(body.htmlContent, /Brand profile/);
  assert.match(body.htmlContent, /role="presentation"/);
  assert.match(body.htmlContent, /background-color:#ffffff/);
  assert.match(body.htmlContent, />Verify email</);
  assert.match(body.htmlContent, /This link expires in 30 minutes/);
  assert.match(body.htmlContent, /href="https:\/\/staging\.example\.test\/onboarding\/brand\/verify-email#token=/);
  assert.match(body.htmlContent, new RegExp(`#token=${validToken}`));
  assert.doesNotMatch(body.htmlContent, /<img\b|<svg\b|data:image/i);
  const link = new URL(body.textContent.match(/https:\/\/\S+/)?.[0] ?? "");
  assert.equal(link.origin, "https://staging.example.test");
  assert.equal(link.pathname, "/onboarding/brand/verify-email");
  assert.equal(link.search, "");
  assert.equal(link.hash, `#token=${validToken}`);
});

test("native verification mail opens only Cosign's registered iOS callback", async () => {
  let captured;
  const delivered = await sendBrandWorkEmail({
    email: validEmail,
    token: validToken,
    siteOrigin: "https://staging.example.test",
    nativeCallback: true,
    provider: "brevo",
    apiKey: "brevo-test-key",
    from: "verify@example.test",
    senderName: "Cosign",
    fetcher: async (url, options) => {
      captured = { url, options };
      return new Response(null, { status: 201 });
    },
  });

  assert.equal(delivered, true);
  const body = JSON.parse(captured.options.body);
  assert.match(body.textContent, new RegExp(
    `com\\.join-cosign\\.ios://auth/brand-work-email-verification#token=${validToken}`
  ));
  assert.match(body.htmlContent, new RegExp(
    `href="com\\.join-cosign\\.ios://auth/brand-work-email-verification#token=${validToken}"`
  ));
  assert.doesNotMatch(body.textContent, /127\.0\.0\.1|localhost/);
});

test("Resend remains available as a compatibility provider", async () => {
  let captured;
  const delivered = await sendBrandWorkEmail({
    email: validEmail,
    token: validToken,
    siteOrigin: "https://staging.example.test",
    provider: "resend",
    apiKey: "resend-test-key",
    from: "Cosign <verify@example.test>",
    senderName: "Cosign",
    fetcher: async (url, options) => {
      captured = { url, options };
      return new Response(null, { status: 200 });
    },
  });
  assert.equal(delivered, true);
  assert.equal(captured.url, "https://api.resend.com/emails");
  assert.equal(captured.options.headers.Authorization, "Bearer resend-test-key");
});

test("provider failures and invalid sender data fail closed", async () => {
  const failedResponse = await sendBrandWorkEmail({
    email: validEmail,
    token: validToken,
    siteOrigin: "https://staging.example.test",
    provider: "brevo",
    apiKey: "brevo-test-key",
    from: "verify@example.test",
    senderName: "Cosign",
    fetcher: async () => new Response("forbidden", { status: 403 }),
  });
  const invalidSender = await sendBrandWorkEmail({
    email: validEmail,
    token: validToken,
    siteOrigin: "https://staging.example.test",
    provider: "brevo",
    apiKey: "brevo-test-key",
    from: "Cosign <verify@example.test>",
    senderName: "Cosign",
    fetcher: async () => { throw new Error("should not send"); },
  });
  assert.equal(failedResponse, false);
  assert.equal(invalidSender, false);
});

test("malformed recipient or one-time token is rejected before contacting the provider", async () => {
  let requests = 0;
  const fetcher = async () => {
    requests += 1;
    return new Response(null, { status: 201 });
  };
  const base = {
    email: validEmail,
    token: validToken,
    siteOrigin: "https://staging.example.test",
    provider: "brevo",
    apiKey: "brevo-test-key",
    from: "verify@example.test",
    senderName: "Cosign",
    fetcher,
  };

  assert.equal(await sendBrandWorkEmail({ ...base, email: "not-an-email" }), false);
  assert.equal(await sendBrandWorkEmail({ ...base, token: "not-a-token" }), false);
  assert.equal(await sendBrandWorkEmail({ ...base, from: "verify@example.test\r\nBcc: attacker@example.test" }), false);
  assert.equal(await sendBrandWorkEmail({ ...base, senderName: "Cosign\nInjected" }), false);
  assert.equal(await sendBrandWorkEmail({ ...base, nativeCallback: "yes" }), false);
  assert.equal(requests, 0);
});
