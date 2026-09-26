import assert from "node:assert/strict";
import test from "node:test";
import {
  requestPasswordRecovery, signInWithEmail, signUpWithEmail,
  resolveEmailAuthReturnTo, signOut, updateRecoveredPassword,
} from "../src/lib/supabase/email-auth.ts";

test("auth return targets allow only approved same-site destinations", () => {
  assert.equal(resolveEmailAuthReturnTo("/app"), "/app");
  assert.equal(resolveEmailAuthReturnTo("/app/support"), "/app/support");
  assert.equal(resolveEmailAuthReturnTo("/app/support?mode=bug"), "/app/support?mode=bug");
  assert.equal(resolveEmailAuthReturnTo("https://evil.example"), "/onboarding");
  assert.equal(resolveEmailAuthReturnTo("https://evil.example", "/app"), "/app");
  assert.equal(resolveEmailAuthReturnTo("/app/support?mode=bug&next=https://evil.example"), "/onboarding");
});

test("email signup preserves callback and waits for required confirmation", async () => {
  let submitted;
  const client = { auth: { signUp: async (input) => {
    submitted = input;
    return { data: { user: { id: "created" }, session: null }, error: null };
  } } };
  assert.deepEqual(await signUpWithEmail(client, "  creator@example.com  ", "private-password", "https://example.test/auth/callback"),
    { kind: "confirmation_required" });
  assert.deepEqual(submitted, {
    email: "creator@example.com", password: "private-password",
    options: { emailRedirectTo: "https://example.test/auth/callback" },
  });
});

test("email signup recognizes an actual authenticated session", async () => {
  const client = { auth: { signUp: async () => ({
    data: { user: { id: "created" }, session: { user: { id: "created" } } }, error: null,
  }) } };
  assert.deepEqual(await signUpWithEmail(client, "creator@example.com", "private-password", "https://example.test/auth/callback"),
    { kind: "authenticated", userId: "created" });
});

test("email sign in requires a matching server session", async () => {
  const noSession = { auth: { signInWithPassword: async () => ({ data: { user: { id: "creator" }, session: null }, error: null }) } };
  await assert.rejects(signInWithEmail(noSession, "creator@example.com", "private-password"), /not confirmed/);

  let submitted;
  const client = { auth: { signInWithPassword: async (input) => {
    submitted = input;
    return { data: { user: { id: "creator" }, session: { user: { id: "creator" } } }, error: null };
  } } };
  assert.equal(await signInWithEmail(client, "  creator@example.com  ", "private-password"), "creator");
  assert.deepEqual(submitted, { email: "creator@example.com", password: "private-password" });
});

test("recovery requests use a fixed callback and never claim account existence", async () => {
  let submitted;
  const client = { auth: { resetPasswordForEmail: async (...args) => {
    submitted = args;
    return { data: {}, error: null };
  } } };
  await requestPasswordRecovery(client, "  creator@example.com  ",
    "https://example.test/auth/callback?flow=recovery");
  assert.deepEqual(submitted, ["creator@example.com", {
    redirectTo: "https://example.test/auth/callback?flow=recovery",
  }]);
  await assert.rejects(requestPasswordRecovery(client, "creator@example.com",
    "https://evil.test/redirect?flow=recovery"), /Invalid/);
  await assert.rejects(requestPasswordRecovery(client, "bad",
    "https://example.test/auth/callback?flow=recovery"), /Invalid/);
});

test("password update requires a confirmed recovery session and matching user", async () => {
  const client = { auth: {
    getUser: async () => ({ data: { user: { id: "creator" } }, error: null }),
    updateUser: async () => ({ data: { user: { id: "creator" } }, error: null }),
  } };
  assert.equal(await updateRecoveredPassword(client, "new-private-password"), "creator");
  await assert.rejects(updateRecoveredPassword(client, "short"), /at least 8/);
  client.auth.updateUser = async () => ({ data: { user: { id: "other" } }, error: null });
  await assert.rejects(updateRecoveredPassword(client, "new-private-password"), /not confirmed/);
  client.auth.getUser = async () => ({ data: { user: null }, error: null });
  await assert.rejects(updateRecoveredPassword(client, "new-private-password"), /expired/);
});

test("sign out waits for the Auth service and surfaces failure", async () => {
  const client = { auth: { signOut: async () => ({ error: null }) } };
  await signOut(client);
  client.auth.signOut = async () => ({ error: new Error("network failed") });
  await assert.rejects(signOut(client), /network failed/);
});
