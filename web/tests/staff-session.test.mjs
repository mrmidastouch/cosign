import assert from "node:assert/strict";
import test from "node:test";
import { observeStaffSession, runWithStaffSession } from "../src/lib/supabase/staff-session.ts";
import { OwnerSessionMismatchError } from "../src/lib/supabase/owner-access.ts";

const staff = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa";
const other = "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb";

function observe() {
  const statuses = [];
  const confirmations = new Map();
  let listener;
  let unsubscribed = false;
  const watch = observeStaffSession({ auth: {
    onAuthStateChange(callback) {
      listener = callback;
      return { data: { subscription: { unsubscribe: () => { unsubscribed = true; } } } };
    },
    mfa: {
      getAuthenticatorAssuranceLevel(token) {
        return new Promise((resolve) => confirmations.set(token, resolve));
      },
    },
  } }, staff, (status) => statuses.push(status));
  return {
    statuses, watch,
    send(event, token, user = staff) {
      listener(event, token ? { user: { id: user }, access_token: token } : null);
    },
    async confirm(token, currentLevel) {
      const resolve = confirmations.get(token);
      assert.ok(resolve, `the exact token ${token} was checked`);
      resolve({ data: { currentLevel }, error: null });
      await Promise.resolve();
    },
    get unsubscribed() { return unsubscribed; },
  };
}

test("staff sign-in replacement checks assurance before revealing the queue", async () => {
  const session = observe();
  session.send("INITIAL_SESSION", "initial");
  assert.deepEqual(session.statuses, []);
  await session.confirm("initial", "aal2");
  assert.deepEqual(session.statuses, ["ready"]);
  session.send("SIGNED_IN", "password-only");
  assert.deepEqual(session.statuses, ["ready", "checking"]);
  await session.confirm("password-only", "aal1");
  assert.deepEqual(session.statuses, ["ready", "checking", "changed"]);
});

test("a regular verified refresh keeps the queue and a stale result cannot restore it after a user switch", async () => {
  const session = observe();
  session.send("INITIAL_SESSION", "original");
  await session.confirm("original", "aal2");
  session.send("TOKEN_REFRESHED", "renewal");
  assert.deepEqual(session.statuses, ["ready"]);
  await session.confirm("renewal", "aal2");
  assert.deepEqual(session.statuses, ["ready"]);
  session.send("TOKEN_REFRESHED", "late-renewal");
  session.send("SIGNED_IN", "another-user", other);
  assert.deepEqual(session.statuses, ["ready", "changed"]);
  await session.confirm("late-renewal", "aal2");
  assert.deepEqual(session.statuses, ["ready", "changed"]);
  session.watch();
  assert.equal(session.unsubscribed, true);
});

test("the same Staff user needs the original MFA session to reopen a server-provided result", async () => {
  const expected = { userId: staff, sessionId: "original-session" };
  const statuses = [];
  let listener;
  const claims = new Map([
    ["original", { sub: staff, aal: "aal2", session_id: expected.sessionId }],
    ["renewed", { sub: staff, aal: "aal2", session_id: expected.sessionId }],
    ["replaced", { sub: staff, aal: "aal2", session_id: "replacement-session" }],
  ]);
  const cleanup = observeStaffSession({ auth: {
    onAuthStateChange(callback) {
      listener = callback;
      return { data: { subscription: { unsubscribe() {} } } };
    },
    getClaims: async (token) => ({ data: { claims: claims.get(token) }, error: null }),
  } }, staff, (next) => statuses.push(next), expected);
  const send = async (event, access_token) => {
    listener(event, { user: { id: staff }, access_token });
    await new Promise((resolve) => setImmediate(resolve));
  };
  await send("INITIAL_SESSION", "original");
  await send("TOKEN_REFRESHED", "renewed");
  assert.deepEqual(statuses, ["ready"]);
  await send("SIGNED_IN", "replaced");
  assert.deepEqual(statuses, ["ready", "checking", "changed"]);
  cleanup();
});

test("staff mutations stop before dispatch with a different MFA session or a downgraded token", async () => {
  const expected = { userId: staff, sessionId: "original-session" };
  for (const claims of [
    { sub: staff, session_id: "replacement-session", aal: "aal2" },
    { sub: staff, session_id: expected.sessionId, aal: "aal1" },
  ]) {
    const client = { auth: {
      getSession: async () => ({ data: { session: { access_token: "browser-token" } }, error: null }),
      getClaims: async (token) => {
        assert.equal(token, "browser-token");
        return { data: { claims }, error: null };
      },
    } };
    await assert.rejects(runWithStaffSession(client, expected, () => {
      assert.fail("A replacement token reached the staff mutation");
    }), OwnerSessionMismatchError);
  }
});
