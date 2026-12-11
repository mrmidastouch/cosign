import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import test from "node:test";

const values = new Map();
let handler;
const userID = "22222222-2222-4222-8222-222222222222";
const profileID = "33333333-3333-4333-8333-333333333333";
const productionURL = "https://hecmarjdbxnconcipnxp.supabase.co";
const stagingURL = "https://uezrfdruqotvwzlzglqi.supabase.co";
const productionOrigin = "https://join-cosign.com";
const stagingOrigin = "https://staging.join-cosign.com";

globalThis.Deno = {
  env: { get: (name) => values.get(name) },
  serve: (value) => { handler = value; },
};

await import("../index.ts");

function configure(environment, backendURL, siteOrigin, enabled = undefined) {
  values.clear();
  for (const [name, value] of Object.entries({
    COSIGN_BACKEND_ENV: environment,
    SUPABASE_URL: backendURL,
    COSIGN_SITE_ORIGIN: siteOrigin,
    SUPABASE_ANON_KEY: "public-test-key",
    SUPABASE_SERVICE_ROLE_KEY: "sb_secret_test-service-key",
    COSIGN_EMAIL_PROVIDER: "brevo",
    BREVO_API_KEY: "brevo-test-key",
    COSIGN_WORK_EMAIL_FROM: "verify@join-cosign.com",
  })) values.set(name, value);
  if (enabled !== undefined) values.set("COSIGN_ENABLE_BRAND_WORK_EMAIL_VERIFICATION", enabled);
}

function request(payload, { origin = productionOrigin, authorization = "Bearer user-access-token" } = {}) {
  return new Request("https://edge.example.test/brand-work-email-verification", {
    method: "POST",
    headers: {
      Authorization: authorization,
      "Content-Type": "application/json",
      Origin: origin,
    },
    body: JSON.stringify(payload),
  });
}

function authReply(url) {
  return url === `${productionURL}/auth/v1/user` || url === `${stagingURL}/auth/v1/user`
    ? Response.json({ id: userID })
    : null;
}

function assertNoCacheHeaders(response) {
  assert.equal(response.headers.get("cache-control"), "private, no-store");
  assert.equal(response.headers.get("referrer-policy"), "no-referrer");
}

test("Brand work-email Edge Function enforces environment and native verification boundaries", async (t) => {
  assert.equal(typeof handler, "function", "Deno.serve registered a request handler");
  const originalFetch = globalThis.fetch;
  try {
    await t.test("Production requires the exact opt-in switch before any downstream request", async () => {
      for (const switchValue of [undefined, "false", "TRUE", "1"]) {
        configure("production", productionURL, productionOrigin, switchValue);
        let downstream = 0;
        globalThis.fetch = async () => {
          downstream += 1;
          throw new Error("production gate must reject before fetch");
        };
        const response = await handler(request({ action: "send", profile_id: profileID, target: "ios" }));
        assert.equal(response.status, 503, `switch value ${String(switchValue)}`);
        assert.deepEqual(await response.json(), { error: "provider_not_configured" });
        assert.equal(downstream, 0);
        assertNoCacheHeaders(response);
      }
    });

    await t.test("rejects malformed, wrong-project, wrong-origin, and cross-target Production configuration", async () => {
      const invalidConfigurations = [
        [productionURL, "not a URL"],
        [productionURL, `${productionOrigin}/path`],
        ["https://auth.join-cosign.com.evil.test", productionOrigin],
        [stagingURL, productionOrigin],
        [productionURL, "http://join-cosign.com"],
      ];
      for (const [backendURL, siteOrigin] of invalidConfigurations) {
        configure("production", backendURL, siteOrigin, "true");
        let downstream = 0;
        globalThis.fetch = async () => {
          downstream += 1;
          throw new Error("invalid environment must reject before fetch");
        };
        const response = await handler(request({ action: "send", profile_id: profileID, target: "ios" }));
        assert.equal(response.status, 503, `${backendURL} / ${siteOrigin}`);
        assert.deepEqual(await response.json(), { error: "provider_not_configured" });
        assert.equal(downstream, 0);
      }

      configure("production", productionURL, productionOrigin, "true");
      let downstream = 0;
      globalThis.fetch = async () => {
        downstream += 1;
        throw new Error("wrong origin must reject before fetch");
      };
      const crossOrigin = await handler(request(
        { action: "send", profile_id: profileID, target: "ios" },
        { origin: "https://join-cosign.com.attacker.test" },
      ));
      assert.equal(crossOrigin.status, 403);
      assert.deepEqual(await crossOrigin.json(), { error: "verification_unavailable" });

      const webTarget = await handler(request({ action: "send", profile_id: profileID, target: "web" }));
      assert.equal(webTarget.status, 503);
      assert.deepEqual(await webTarget.json(), { error: "provider_not_configured" });
      assert.equal(downstream, 0);
    });

    await t.test("approved Production native send hashes the challenge and emits only the registered callback", async () => {
      configure("production", productionURL, productionOrigin, "true");
      const calls = [];
      let issuedHash;
      globalThis.fetch = async (url, options = {}) => {
        const auth = authReply(url);
        if (auth) {
          calls.push({ kind: "auth" });
          return auth;
        }
        if (url === `${productionURL}/rest/v1/rpc/issue_brand_work_email_challenge`) {
          const args = JSON.parse(options.body);
          calls.push({ kind: "issue", args });
          issuedHash = args.p_token_hash;
          assert.equal(args.p_owner_user_id, userID);
          assert.equal(args.p_profile_id, profileID);
          return Response.json("owner@example.test");
        }
        if (url === "https://api.brevo.com/v3/smtp/email") {
          calls.push({ kind: "mail", body: JSON.parse(options.body) });
          return new Response(null, { status: 201 });
        }
        if (url === `${productionURL}/rest/v1/rpc/consume_brand_work_email_challenge`) {
          const args = JSON.parse(options.body);
          calls.push({ kind: "consume", args });
          assert.equal(args.p_token_hash, issuedHash);
          assert.match(args.p_token_hash, /^[a-f0-9]{64}$/);
          return Response.json(profileID);
        }
        throw new Error(`Unexpected fake request: ${url}`);
      };

      const sent = await handler(request({ action: "send", profile_id: profileID, target: "ios" }));
      assert.equal(sent.status, 200);
      assert.deepEqual(await sent.json(), { status: "sent", expires_in_seconds: 1800 });
      assertNoCacheHeaders(sent);
      assert.equal(sent.headers.get("access-control-allow-origin"), productionOrigin);
      assert.deepEqual(calls.map(({ kind }) => kind), ["auth", "issue", "mail"]);
      assert.equal(calls[0].args, undefined);
      const mail = calls[2].body;
      assert.deepEqual(mail.to, [{ email: "owner@example.test" }]);
      const callback = mail.textContent.match(/(com\.join-cosign\.ios:\/\/auth\/brand-work-email-verification#token=[A-Za-z0-9_-]{43})/);
      assert.ok(callback, "mail contains the exact iOS callback and opaque token fragment");
      const token = callback[1].split("#token=")[1];
      assert.equal(issuedHash, createHash("sha256").update(token).digest("hex"));
      assert.doesNotMatch(JSON.stringify(calls[1].args), new RegExp(token));

      const verified = await handler(request({ action: "verify", token }));
      assert.equal(verified.status, 200);
      assert.deepEqual(await verified.json(), { status: "verified" });
      assert.deepEqual(calls.map(({ kind }) => kind), ["auth", "issue", "mail", "consume"]);
      assert.deepEqual(calls[3].args, { p_token_hash: issuedHash });
      assert.equal(JSON.stringify(calls[3].args).includes(token), false);
      assert.equal(calls[3].args.p_owner_user_id, undefined,
        "the consume RPC resolves the owner from the server-held challenge, never client input");
    });

    await t.test("Staging keeps both web and native destinations", async () => {
      configure("staging", stagingURL, stagingOrigin);
      for (const target of ["web", "ios"]) {
        const calls = [];
        globalThis.fetch = async (url, options = {}) => {
          const auth = authReply(url);
          if (auth) return auth;
          if (url === `${stagingURL}/rest/v1/rpc/issue_brand_work_email_challenge`) {
            const args = JSON.parse(options.body);
            calls.push({ kind: "issue", args });
            assert.equal(args.p_owner_user_id, userID);
            return Response.json("owner@example.test");
          }
          if (url === "https://api.brevo.com/v3/smtp/email") {
            calls.push({ kind: "mail", body: JSON.parse(options.body) });
            return new Response(null, { status: 201 });
          }
          throw new Error(`Unexpected fake request: ${url}`);
        };
        const response = await handler(request(
          { action: "send", profile_id: profileID, target },
          { origin: stagingOrigin },
        ));
        assert.equal(response.status, 200, `${target} Staging send`);
        assert.deepEqual(calls.map(({ kind }) => kind), ["issue", "mail"]);
        const text = calls[1].body.textContent;
        if (target === "ios") {
          assert.match(text, /com\.join-cosign\.ios:\/\/auth\/brand-work-email-verification#token=/);
        } else {
          assert.match(text, /https:\/\/staging\.join-cosign\.com\/onboarding\/brand\/verify-email#token=/);
          assert.doesNotMatch(text, /com\.join-cosign\.ios:/);
        }
      }
    });
  } finally {
    globalThis.fetch = originalFetch;
    delete globalThis.Deno;
  }
});
