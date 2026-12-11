import assert from "node:assert/strict";
import test from "node:test";
import { AuthSessionMissingError, AuthRetryableFetchError } from "@supabase/supabase-js";
import { getPublicAuthState, getRequestAuthResponse, memoizeRequestValue } from "../src/lib/supabase/request-scope.ts";

test("public auth distinguishes a signed-out visitor from an unavailable account check", async () => {
  const client = (response) => ({ auth: { getUser: async () => response } });
  assert.equal((await getPublicAuthState(client({ data: { user: null }, error: new AuthSessionMissingError() }))).status, "anonymous");
  assert.equal((await getPublicAuthState(client({ data: { user: null }, error: new AuthRetryableFetchError("unavailable", 503) }))).status, "unavailable");
  assert.equal((await getPublicAuthState({ auth: { getUser: async () => { throw new Error("network"); } } })).status, "unavailable");
  const state = await getPublicAuthState(client({ data: { user: { id: "creator" } }, error: null }));
  assert.equal(state.status, "authenticated");
  assert.equal(state.user.id, "creator");
});

test("a stalled public auth check becomes unavailable instead of blocking the page", async () => {
  const client = { auth: { getUser: () => new Promise(() => {}) } };
  const state = await getPublicAuthState(client, 5);
  assert.deepEqual(state, { status: "unavailable", user: null });
});

test("verified auth is shared for one server client and kept separate across clients", async () => {
  let firstCalls = 0;
  let secondCalls = 0;
  const firstClient = {
    auth: { getUser: async () => ({ data: { user: { id: "owner-a" } }, error: null }) },
  };
  const secondClient = {
    auth: { getUser: async () => ({ data: { user: { id: "owner-b" } }, error: null }) },
  };
  firstClient.auth.getUser = async () => {
    firstCalls += 1;
    return { data: { user: { id: "owner-a" } }, error: null };
  };
  secondClient.auth.getUser = async () => {
    secondCalls += 1;
    return { data: { user: { id: "owner-b" } }, error: null };
  };

  const [first, repeatedFirst, second] = await Promise.all([
    getRequestAuthResponse(firstClient),
    getRequestAuthResponse(firstClient),
    getRequestAuthResponse(secondClient),
  ]);

  assert.equal(firstCalls, 1);
  assert.equal(secondCalls, 1);
  assert.equal(first.data.user.id, "owner-a");
  assert.equal(repeatedFirst.data.user.id, "owner-a");
  assert.equal(second.data.user.id, "owner-b");
});

test("request-scoped reads coalesce in-flight work and retry after a failed read", async () => {
  const client = {};
  const cache = new WeakMap();
  let calls = 0;
  const load = async () => {
    calls += 1;
    if (calls === 1) throw new Error("temporary read failure");
    return "ready";
  };

  await assert.rejects(memoizeRequestValue(client, cache, load), /temporary read failure/);
  const [first, second] = await Promise.all([
    memoizeRequestValue(client, cache, load),
    memoizeRequestValue(client, cache, load),
  ]);

  assert.equal(first, "ready");
  assert.equal(second, "ready");
  assert.equal(calls, 2);
});

test("browser calls bypass request caches so account switches are not hidden", async () => {
  const descriptor = Object.getOwnPropertyDescriptor(globalThis, "window");
  Object.defineProperty(globalThis, "window", { configurable: true, value: {} });
  try {
    let calls = 0;
    const client = {
      auth: { getUser: async () => ({ data: { user: { id: `owner-${++calls}` } }, error: null }) },
    };

    const first = await getRequestAuthResponse(client);
    const second = await getRequestAuthResponse(client);

    assert.equal(calls, 2);
    assert.equal(first.data.user.id, "owner-1");
    assert.equal(second.data.user.id, "owner-2");
  } finally {
    if (descriptor) Object.defineProperty(globalThis, "window", descriptor);
    else delete globalThis.window;
  }
});
