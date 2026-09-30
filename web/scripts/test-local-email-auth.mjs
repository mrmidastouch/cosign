import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { randomBytes, randomUUID } from "node:crypto";
import { setTimeout as delay } from "node:timers/promises";
import { createClient } from "@supabase/supabase-js";

const repoRoot = new URL("../../", import.meta.url).pathname;
const webOrigin = "http://localhost:3000";
const email = `cosign-local-${randomUUID()}@example.test`;
const initialPassword = `Co-${randomBytes(24).toString("base64url")}!9`;
const replacementPassword = `Co-${randomBytes(24).toString("base64url")}!9`;
let testUserId = null;

function localUrl(value, label, expectedPort) {
  let parsed;
  try {
    parsed = new URL(value);
  } catch {
    throw new Error(`${label} is missing or invalid. Start the local Supabase stack first.`);
  }
  assert.equal(parsed.protocol, "http:", `${label} must use local HTTP`);
  assert.ok(["127.0.0.1", "localhost"].includes(parsed.hostname), `${label} must be loopback`);
  assert.equal(parsed.port, String(expectedPort), `${label} must use local port ${expectedPort}`);
  return parsed.origin;
}

function readLocalSupabaseEnvironment() {
  let dockerHost = "";
  try {
    dockerHost = execFileSync("docker", [
      "context", "inspect", "colima-cosign", "--format",
      '{{(index .Endpoints "docker").Host}}',
    ], { cwd: repoRoot, encoding: "utf8", stdio: ["ignore", "pipe", "ignore"] }).trim();
  } catch {
    // A default Docker socket is also supported when this profile is not present.
  }

  const env = { ...process.env };
  if (dockerHost) env.DOCKER_HOST = dockerHost;
  let output;
  try {
    output = execFileSync("supabase", ["status", "--output", "env"], {
      cwd: repoRoot,
      env,
      encoding: "utf8",
      stdio: ["ignore", "pipe", "pipe"],
    });
  } catch {
    throw new Error("Could not read local Supabase status. Start the local stack first.");
  }

  const values = new Map();
  for (const line of output.split(/\r?\n/)) {
    const match = line.match(/^(?:export\s+)?([A-Z][A-Z0-9_]*)=(.*)$/);
    if (!match) continue;
    let value = match[2].trim();
    if ((value.startsWith("'") && value.endsWith("'"))
        || (value.startsWith('"') && value.endsWith('"'))) {
      value = value.slice(1, -1);
    }
    values.set(match[1], value);
  }
  return values;
}

function authClient(url, key, storage) {
  return createClient(url, key, {
    auth: {
      flowType: "pkce",
      storage,
      autoRefreshToken: false,
      persistSession: true,
      detectSessionInUrl: false,
    },
  });
}

function makeMemoryStorage() {
  const entries = new Map();
  return {
    getItem: (key) => entries.get(key) ?? null,
    setItem: (key, value) => entries.set(key, value),
    removeItem: (key) => entries.delete(key),
  };
}

function messageContainsAction(message, expectedType) {
  const content = [message.Text, message.HTML, message.text, message.html]
    .filter((part) => typeof part === "string")
    .join("\n")
    .replaceAll("&amp;", "&");
  const candidates = content.match(/https?:\/\/[^\s<>"']+/g) ?? [];
  return candidates.some((candidate) => {
    try {
      const action = new URL(candidate.replace(/[),.;]+$/, ""));
      return action.pathname === "/auth/v1/verify"
        && action.searchParams.get("type") === expectedType;
    } catch {
      return false;
    }
  });
}

async function waitForMessage(mailpitOrigin, recipient, expectedType) {
  const endpoint = new URL("/api/v1/messages", mailpitOrigin);
  endpoint.searchParams.set("query", recipient);
  endpoint.searchParams.set("limit", "10");
  const deadline = Date.now() + 20_000;
  while (Date.now() < deadline) {
    const response = await fetch(endpoint);
    assert.equal(response.status, 200, "local Mailpit API must be available");
    const mailbox = await response.json();
    const candidates = (mailbox.messages ?? []).filter((item) => {
      const recipients = Array.isArray(item.To) ? item.To : [];
      return recipients.some((entry) => String(entry.Address ?? entry.address ?? entry).toLowerCase() === recipient);
    });
    for (const message of candidates) {
      const id = message.ID ?? message.id;
      assert.ok(id, "Mailpit message must include an ID");
      const detailResponse = await fetch(new URL(`/api/v1/message/${encodeURIComponent(id)}`, mailpitOrigin));
      assert.equal(detailResponse.status, 200, "local Mailpit message details must be available");
      const detail = await detailResponse.json();
      if (messageContainsAction(detail, expectedType)) return detail;
    }
    await delay(300);
  }
  throw new Error("Timed out waiting for the local confirmation or recovery email.");
}

function extractActionUrl(message, expectedType, expectedRedirect) {
  const content = [message.Text, message.HTML, message.text, message.html]
    .filter((part) => typeof part === "string")
    .join("\n")
    .replaceAll("&amp;", "&");
  const candidates = content.match(/https?:\/\/[^\s<>"']+/g) ?? [];
  const action = candidates.map((candidate) => {
    try {
      return new URL(candidate.replace(/[),.;]+$/, ""));
    } catch {
      return null;
    }
  }).find((candidate) => candidate
    && candidate.pathname === "/auth/v1/verify"
    && candidate.searchParams.get("type") === expectedType);

  assert.ok(action, `local email must contain an Auth ${expectedType} verification link`);
  assert.equal(action.searchParams.get("redirect_to"), expectedRedirect,
    "email link must return to the intended local Cosign callback");
  assert.ok(action.searchParams.get("token"), "email link must contain an Auth token");
  return action;
}

async function followAction(client, action, expectedFlow) {
  const response = await fetch(action, { redirect: "manual" });
  assert.ok([302, 303].includes(response.status),
    "local Auth verification must redirect after token validation");
  const location = response.headers.get("location");
  assert.ok(location, "local Auth verification must return a redirect target");
  const callback = new URL(location);
  assert.equal(callback.origin, webOrigin, "verification must return to the local web origin");
  assert.equal(callback.pathname, "/auth/callback", "verification must use the Cosign Auth callback");
  assert.equal(callback.searchParams.get("flow"), expectedFlow,
    "verification must preserve its signup or recovery flow");
  const code = callback.searchParams.get("code");
  assert.ok(code, "local Auth must issue a PKCE callback code");
  const { data, error } = await client.auth.exchangeCodeForSession(code);
  assert.ifError(error);
  assert.ok(data.session?.user, "the PKCE callback code must create an authenticated session");
  return data.session.user;
}

async function main() {
  const values = readLocalSupabaseEnvironment();
  const apiOrigin = localUrl(values.get("API_URL"), "Local Supabase API", 54321);
  const mailpitOrigin = localUrl(values.get("INBUCKET_URL"), "Local Mailpit", 54324);
  const publishableKey = values.get("PUBLISHABLE_KEY") ?? values.get("ANON_KEY");
  const serviceRoleKey = values.get("SERVICE_ROLE_KEY");
  assert.ok(publishableKey, "local Supabase publishable key is unavailable");
  assert.ok(serviceRoleKey, "local Supabase admin key is unavailable for cleanup");

  const health = await fetch(new URL("/auth/v1/health", apiOrigin));
  assert.equal(health.status, 200, "local Supabase Auth must be healthy");

  const storage = makeMemoryStorage();
  const client = authClient(apiOrigin, publishableKey, storage);
  const admin = createClient(apiOrigin, serviceRoleKey, {
    auth: { autoRefreshToken: false, persistSession: false, detectSessionInUrl: false },
  });

  try {
    const signupRedirect = `${webOrigin}/auth/callback`;
    const signup = await client.auth.signUp({
      email,
      password: initialPassword,
      options: { emailRedirectTo: signupRedirect },
    });
    assert.ifError(signup.error);
    assert.ok(signup.data.user, "local email signup must create a user");
    testUserId = signup.data.user.id;
    assert.equal(signup.data.session, null, "confirmation-required signup must not sign in early");
    console.log("PASS local signup creates a confirmation-pending user");

    const confirmation = extractActionUrl(await waitForMessage(mailpitOrigin, email, "signup"), "signup", signupRedirect);
    const confirmedUser = await followAction(client, confirmation, null);
    assert.equal(confirmedUser.id, testUserId, "signup callback must authenticate the created user");
    assert.ok(confirmedUser.email_confirmed_at ?? confirmedUser.confirmed_at,
      "signup callback must return a confirmed user");
    console.log("PASS local confirmation email returns a PKCE code to Cosign");

    await client.auth.signOut();
    const recoveryRedirect = `${webOrigin}/auth/callback?flow=recovery`;
    const recoveryRequest = await client.auth.resetPasswordForEmail(email, { redirectTo: recoveryRedirect });
    assert.ifError(recoveryRequest.error);
    console.log("PASS local password recovery request is accepted");

    const recovery = extractActionUrl(await waitForMessage(mailpitOrigin, email, "recovery"), "recovery", recoveryRedirect);
    const recoveredUser = await followAction(client, recovery, "recovery");
    assert.equal(recoveredUser.id, testUserId, "recovery callback must authenticate the same user");
    const passwordUpdate = await client.auth.updateUser({ password: replacementPassword });
    assert.ifError(passwordUpdate.error);
    await client.auth.signOut();

    const signIn = await client.auth.signInWithPassword({ email, password: replacementPassword });
    assert.ifError(signIn.error);
    assert.equal(signIn.data.user?.id, testUserId, "the recovered password must sign in as the same user");
    console.log("PASS local recovery callback and replacement password work end to end");
  } finally {
    await client.auth.signOut().catch(() => {});
    if (testUserId) {
      const { error } = await admin.auth.admin.deleteUser(testUserId);
      if (error) throw new Error("The synthetic local Auth user could not be removed after testing.");
    }
  }
  console.log("CLEANED local synthetic Auth user; no hosted account or data was used");
}

main().catch((error) => {
  console.error(error.message);
  process.exitCode = 1;
});
