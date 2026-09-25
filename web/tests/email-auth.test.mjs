import assert from "node:assert/strict";
import test from "node:test";
import { signInWithEmail, signUpWithEmail } from "../src/lib/supabase/email-auth.ts";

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
