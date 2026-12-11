import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import test from "node:test";

const environment = new Map();
let handler;
const userID = "22222222-2222-4222-8222-222222222222";
const workspaceID = "11111111-1111-4111-8111-111111111111";
const invitationID = "44444444-4444-4444-8444-444444444444";
const requestID = "55555555-5555-4555-8555-555555555555";
const origin = "https://staging.example.test";
const supabaseURL = "https://staging-project.supabase.co";

globalThis.Deno = {
  env: { get: (name) => environment.get(name) },
  serve: (value) => { handler = value; },
};

await import("../index.ts");

function setStagingEnvironment() {
  environment.clear();
  for (const [name, value] of Object.entries({
    COSIGN_SITE_ORIGIN: origin,
    COSIGN_BACKEND_ENV: "staging",
    SUPABASE_URL: supabaseURL,
    SUPABASE_ANON_KEY: "public-test-key",
    SUPABASE_SERVICE_ROLE_KEY: "sb_secret_test-service-key",
    COSIGN_EMAIL_PROVIDER: "brevo",
    BREVO_API_KEY: "brevo-test-key",
    COSIGN_WORK_EMAIL_FROM: "team@example.test",
    COSIGN_WORK_EMAIL_SENDER_NAME: "Cosign",
  })) environment.set(name, value);
}

function makeRequest(action, payload, overrides = {}) {
  const { headers: headerOverrides, ...requestOverrides } = overrides;
  return new Request("https://edge.example.test/brand-team-invitations", {
    method: "POST",
    headers: {
      "Authorization": "Bearer user-access-token",
      "Content-Type": "application/json",
      "Origin": origin,
      ...headerOverrides,
    },
    body: JSON.stringify({ action, ...payload }),
    ...requestOverrides,
  });
}

function authResponse(url) {
  if (url === `${supabaseURL}/auth/v1/user`) {
    return Response.json({ id: userID });
  }
  return null;
}

test("Brand Team Edge Function handles authenticated invite delivery and acceptance", async (t) => {
  setStagingEnvironment();
  assert.equal(typeof handler, "function", "Deno.serve registered a request handler");

  const originalFetch = globalThis.fetch;
  try {
    await t.test("sends, hashes, and finalizes an owner-issued invitation", async () => {
      const calls = [];
      globalThis.fetch = async (url, options = {}) => {
        const auth = authResponse(url);
        if (auth) return auth;
        if (url === `${supabaseURL}/rest/v1/rpc/issue_brand_workspace_invitation`) {
          const args = JSON.parse(options.body);
          calls.push({ name: "issue", args });
          return Response.json([{
            invitation_id: invitationID,
            invited_email: "teammate@example.test",
            role: "member",
            status: "sending",
            expires_at: "2026-10-31T12:00:00.000Z",
            should_send: true,
          }]);
        }
        if (url === `${supabaseURL}/rest/v1/rpc/finish_brand_workspace_invitation_delivery`) {
          const args = JSON.parse(options.body);
          calls.push({ name: "finish", args });
          return Response.json(true);
        }
        if (url === "https://api.brevo.com/v3/smtp/email") {
          calls.push({ name: "email", body: JSON.parse(options.body) });
          return new Response(null, { status: 201 });
        }
        throw new Error(`Unexpected request: ${url}`);
      };

      const response = await handler(makeRequest("send", {
        workspace_id: workspaceID,
        email: "Teammate@Example.test",
        request_id: requestID,
      }));
      assert.equal(response.status, 200);
      assert.deepEqual(await response.json(), {
        status: "sent",
        invitation_id: invitationID,
        expires_at: "2026-10-31T12:00:00.000Z",
      });
      assert.equal(response.headers.get("access-control-allow-origin"), origin);
      assert.deepEqual(calls.map(({ name }) => name), ["issue", "email", "finish"]);
      assert.equal(calls[0].args.p_actor_user_id, userID);
      assert.equal(calls[0].args.p_email, "Teammate@Example.test");
      assert.match(calls[0].args.p_token_hash, /^[a-f0-9]{64}$/);
      assert.equal(calls[2].args.p_token_hash, calls[0].args.p_token_hash);
      assert.equal(calls[2].args.p_delivered, true);
      assert.equal(calls[1].body.to[0].email, "teammate@example.test");
      assert.match(calls[1].body.textContent, new RegExp(`workspace=${workspaceID}#token=[A-Za-z0-9_-]{43}`));
    });

    await t.test("returns a stable retry state without resending a pending invite", async () => {
      let emailRequests = 0;
      globalThis.fetch = async (url, options = {}) => {
        const auth = authResponse(url);
        if (auth) return auth;
        if (url === `${supabaseURL}/rest/v1/rpc/issue_brand_workspace_invitation`) {
          return Response.json({
            invitation_id: invitationID,
            invited_email: "teammate@example.test",
            status: "pending",
            expires_at: "2026-10-31T12:00:00.000Z",
            should_send: false,
          });
        }
        if (url === "https://api.brevo.com/v3/smtp/email") emailRequests += 1;
        throw new Error(`Unexpected request: ${url}`);
      };

      const response = await handler(makeRequest("send", {
        workspace_id: workspaceID, email: "teammate@example.test", request_id: requestID,
      }));
      assert.equal(response.status, 200);
      assert.equal((await response.json()).status, "already_sent");
      assert.equal(emailRequests, 0);
    });

    await t.test("marks provider rejection as a failed delivery", async () => {
      let finishArgs;
      globalThis.fetch = async (url, options = {}) => {
        const auth = authResponse(url);
        if (auth) return auth;
        if (url === `${supabaseURL}/rest/v1/rpc/issue_brand_workspace_invitation`) {
          return Response.json({
            invitation_id: invitationID,
            invited_email: "teammate@example.test",
            status: "sending",
            expires_at: "2026-10-31T12:00:00.000Z",
            should_send: true,
          });
        }
        if (url === "https://api.brevo.com/v3/smtp/email") return new Response("rejected", { status: 403 });
        if (url === `${supabaseURL}/rest/v1/rpc/finish_brand_workspace_invitation_delivery`) {
          finishArgs = JSON.parse(options.body);
          return Response.json(true);
        }
        throw new Error(`Unexpected request: ${url}`);
      };

      const response = await handler(makeRequest("send", {
        workspace_id: workspaceID, email: "teammate@example.test", request_id: requestID,
      }));
      assert.equal(response.status, 502);
      assert.deepEqual(await response.json(), { error: "delivery_failed", invitation_id: invitationID });
      assert.equal(finishArgs.p_delivered, false);
    });

    await t.test("accepts only the token hash and authenticated account identity", async () => {
      const token = "A".repeat(43);
      let argsSeen;
      globalThis.fetch = async (url, options = {}) => {
        const auth = authResponse(url);
        if (auth) return auth;
        if (url === `${supabaseURL}/rest/v1/rpc/accept_brand_workspace_invitation`) {
          argsSeen = JSON.parse(options.body);
          return Response.json([{
            invitation_id: invitationID,
            workspace_id: workspaceID,
            role: "member",
          }]);
        }
        throw new Error(`Unexpected request: ${url}`);
      };

      const response = await handler(makeRequest("accept", { token }));
      assert.equal(response.status, 200);
      assert.deepEqual(await response.json(), {
        status: "accepted", invitation_id: invitationID, workspace_id: workspaceID,
      });
      assert.deepEqual(argsSeen, {
        p_token_hash: createHash("sha256").update(token).digest("hex"),
        p_actor_user_id: userID,
      });
      assert.equal(JSON.stringify(argsSeen).includes(token), false);
    });

    await t.test("rejects unauthorized and production-project requests before service calls", async () => {
      let downstreamRequests = 0;
      globalThis.fetch = async (url) => {
        downstreamRequests += 1;
        return authResponse(url) ?? Response.json({ id: userID });
      };
      const unauthenticated = await handler(makeRequest("send", {
        workspace_id: workspaceID, email: "teammate@example.test", request_id: requestID,
      }, { headers: { Authorization: "" } }));
      assert.equal(unauthenticated.status, 401);
      assert.deepEqual(await unauthenticated.json(), { error: "auth_required" });

      environment.set("SUPABASE_URL", "https://hecmarjdbxnconcipnxp.supabase.co");
      const production = await handler(makeRequest("accept", { token: "A".repeat(43) }));
      assert.equal(production.status, 503);
      assert.deepEqual(await production.json(), { error: "provider_not_configured" });
      assert.equal(downstreamRequests, 0, "invalid auth and production are rejected before backend requests");
    });
  } finally {
    globalThis.fetch = originalFetch;
    delete globalThis.Deno;
  }
});
