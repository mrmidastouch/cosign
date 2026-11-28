import test from "node:test";
import assert from "node:assert/strict";
import { createServer } from "node:http";
import { once } from "node:events";
import { OwnerSessionMismatchError, runWithOwnerAccess } from "../src/lib/supabase/owner-access.ts";

test("an account switch cannot change the token on an in-flight owner request or expose its result", async () => {
  const owner = "11111111-1111-4111-8111-111111111111";
  const other = "22222222-2222-4222-8222-222222222222";
  let active = owner;
  let seenAuthorization;
  let received;
  const requestReceived = new Promise((resolve) => { received = resolve; });
  let release;
  const responseReady = new Promise((resolve) => { release = resolve; });
  const server = createServer(async (request, response) => {
    seenAuthorization = request.headers.authorization;
    received();
    await responseReady;
    response.writeHead(200, { "content-type": "application/json" });
    response.end(JSON.stringify({ ok: true }));
  });
  server.listen(0, "127.0.0.1");
  await once(server, "listening");
  const previous = {
    NEXT_PUBLIC_SUPABASE_URL: process.env.NEXT_PUBLIC_SUPABASE_URL,
    NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY: process.env.NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY,
    NEXT_PUBLIC_COSIGN_BACKEND_ENV: process.env.NEXT_PUBLIC_COSIGN_BACKEND_ENV,
  };
  process.env.NEXT_PUBLIC_SUPABASE_URL = `http://127.0.0.1:${server.address().port}`;
  process.env.NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY = "sb_publishable_test";
  process.env.NEXT_PUBLIC_COSIGN_BACKEND_ENV = "development";
  const browserClient = { auth: {
    getUser: async () => ({ data: { user: { id: active } }, error: null }),
    getSession: async () => ({ data: { session: { user: { id: active }, access_token: "owner-token" } }, error: null }),
  } };
  try {
    const pending = runWithOwnerAccess(browserClient, owner, async (client) => {
      const result = await client.functions.invoke("creator-performance", { body: { action: "refresh" } });
      if (result.error) throw result.error;
      return result.data;
    });
    await requestReceived;
    active = other;
    release();
    await assert.rejects(pending, OwnerSessionMismatchError);
    assert.equal(seenAuthorization, "Bearer owner-token");

    let invoked = false;
    await assert.rejects(runWithOwnerAccess(browserClient, owner, async () => { invoked = true; }), OwnerSessionMismatchError);
    assert.equal(invoked, false);
  } finally {
    release();
    await new Promise((resolve) => server.close(resolve));
    for (const [key, value] of Object.entries(previous)) {
      if (value === undefined) delete process.env[key];
      else process.env[key] = value;
    }
  }
});

test("owner-bound Auth verification uses the captured token without a persisted session", async () => {
  const owner = "11111111-1111-4111-8111-111111111111";
  let authorization;
  const server = createServer((request, response) => {
    authorization = request.headers.authorization;
    response.writeHead(200, { "content-type": "application/json" });
    response.end(JSON.stringify({ id: owner, aud: "authenticated" }));
  });
  server.listen(0, "127.0.0.1");
  await once(server, "listening");
  const keys = ["NEXT_PUBLIC_SUPABASE_URL", "NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY", "NEXT_PUBLIC_COSIGN_BACKEND_ENV"];
  const previous = Object.fromEntries(keys.map((key) => [key, process.env[key]]));
  process.env.NEXT_PUBLIC_SUPABASE_URL = `http://127.0.0.1:${server.address().port}`;
  process.env.NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY = "sb_publishable_test";
  process.env.NEXT_PUBLIC_COSIGN_BACKEND_ENV = "development";
  const browserClient = { auth: {
    getUser: async () => ({ data: { user: { id: owner } }, error: null }),
    getSession: async () => ({ data: { session: { user: { id: owner }, access_token: "owner-token" } }, error: null }),
  } };
  try {
    const result = await runWithOwnerAccess(browserClient, owner, (client, token) => client.auth.getUser(token));
    assert.equal(result.data.user.id, owner);
    assert.equal(authorization, "Bearer owner-token");
  } finally {
    await new Promise((resolve) => server.close(resolve));
    for (const [key, value] of Object.entries(previous)) {
      if (value === undefined) delete process.env[key]; else process.env[key] = value;
    }
  }
});
