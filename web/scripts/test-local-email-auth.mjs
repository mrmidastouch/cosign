import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { randomBytes, randomUUID } from "node:crypto";
import { setTimeout as delay } from "node:timers/promises";
import { createBrowserClient } from "@supabase/ssr";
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
  const { COSIGN_LOCAL_AUTH_API_URL, COSIGN_LOCAL_AUTH_MAILPIT_URL,
    COSIGN_LOCAL_AUTH_PUBLISHABLE_KEY, COSIGN_LOCAL_AUTH_SERVICE_ROLE_KEY } = process.env;
  if ([COSIGN_LOCAL_AUTH_API_URL, COSIGN_LOCAL_AUTH_MAILPIT_URL,
    COSIGN_LOCAL_AUTH_PUBLISHABLE_KEY, COSIGN_LOCAL_AUTH_SERVICE_ROLE_KEY].some(Boolean)) {
    return new Map([
      ["API_URL", COSIGN_LOCAL_AUTH_API_URL],
      ["INBUCKET_URL", COSIGN_LOCAL_AUTH_MAILPIT_URL],
      ["PUBLISHABLE_KEY", COSIGN_LOCAL_AUTH_PUBLISHABLE_KEY],
      ["SERVICE_ROLE_KEY", COSIGN_LOCAL_AUTH_SERVICE_ROLE_KEY],
    ]);
  }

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

function authClient(url, key, cookies) {
  return createBrowserClient(url, key, {
    isSingleton: false,
    cookies: {
      getAll: () => [...cookies].map(([name, value]) => ({ name, value })),
      setAll: (values) => values.forEach(({ name, value }) => {
        if (value) cookies.set(name, value);
        else cookies.delete(name);
      }),
    },
    auth: {
      autoRefreshToken: false,
      detectSessionInUrl: false,
    },
  });
}

function cookieHeaders(cookies) {
  return {
    cookie: [...cookies].map(([name, value]) => `${name}=${encodeURIComponent(value)}`).join("; "),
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

function extractActionUrl(message, expectedType, expectedRedirect, apiOrigin) {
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
  }).find((candidate) => candidate?.origin === apiOrigin
    && candidate.pathname === "/auth/v1/verify"
    && candidate.searchParams.get("type") === expectedType);

  assert.ok(action, `local email must contain an Auth ${expectedType} verification link`);
  assert.equal(action.searchParams.get("redirect_to"), expectedRedirect,
    "email link must return to the intended local Cosign callback");
  assert.ok(action.searchParams.get("token"), "email link must contain an Auth token");
  return action;
}

async function followAction(client, cookies, action, expectedFlow, destination) {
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
  assert.ok(callback.searchParams.get("code"), "local Auth must issue a PKCE callback code");
  const websiteResponse = await fetch(callback, {
    redirect: "manual",
    headers: cookieHeaders(cookies),
  });
  assert.equal(websiteResponse.status, 303, "Cosign must process the local PKCE callback");
  assert.equal(websiteResponse.headers.get("location"), new URL(destination, webOrigin).href,
    "Cosign must preserve the intended local return route");
  assert.match(websiteResponse.headers.get("cache-control") ?? "", /\bno-store\b/);
  for (const header of websiteResponse.headers.getSetCookie()) {
    const [pair] = header.split(";", 1);
    const delimiter = pair.indexOf("=");
    const name = pair.slice(0, delimiter);
    const value = decodeURIComponent(pair.slice(delimiter + 1));
    if (value) cookies.set(name, value);
    else cookies.delete(name);
  }
  const { data, error } = await client.auth.getUser();
  assert.ifError(error);
  assert.ok(data.user, "the website must establish an authenticated session");
  return data.user;
}

async function main() {
  const values = readLocalSupabaseEnvironment();
  const apiOrigin = localUrl(values.get("API_URL"), "Local Supabase API", 54321);
  const mailpitOrigin = localUrl(values.get("INBUCKET_URL"), "Local Mailpit", 54324);
  const publishableKey = values.get("PUBLISHABLE_KEY");
  const serviceRoleKey = values.get("SERVICE_ROLE_KEY");
  assert.ok(publishableKey, "local Supabase publishable key is unavailable");
  assert.ok(serviceRoleKey, "local Supabase admin key is unavailable for cleanup");

  const health = await fetch(new URL("/auth/v1/health", apiOrigin));
  assert.equal(health.status, 200, "local Supabase Auth must be healthy");

  const cookies = new Map();
  const client = authClient(apiOrigin, publishableKey, cookies);
  const admin = createClient(apiOrigin, serviceRoleKey, {
    auth: { autoRefreshToken: false, persistSession: false, detectSessionInUrl: false },
  });

  try {
    const signupDestination = "/onboarding?role=creator";
    const signupCallback = new URL("/auth/callback", webOrigin);
    signupCallback.searchParams.set("next", signupDestination);
    const signupRedirect = signupCallback.href;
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

    const confirmation = extractActionUrl(await waitForMessage(mailpitOrigin, email, "signup"),
      "signup", signupRedirect, apiOrigin);
    const confirmedUser = await followAction(client, cookies, confirmation, null, signupDestination);
    assert.equal(confirmedUser.id, testUserId, "signup callback must authenticate the created user");
    assert.ok(confirmedUser.email_confirmed_at ?? confirmedUser.confirmed_at,
      "signup callback must return a confirmed user");
    console.log("PASS website confirmation callback sets the session and preserves the Creator return");

    await client.auth.signOut();
    const recoveryRedirect = `${webOrigin}/auth/callback?flow=recovery`;
    const recoveryRequest = await client.auth.resetPasswordForEmail(email, { redirectTo: recoveryRedirect });
    assert.ifError(recoveryRequest.error);
    console.log("PASS local password recovery request is accepted");

    const recovery = extractActionUrl(await waitForMessage(mailpitOrigin, email, "recovery"),
      "recovery", recoveryRedirect, apiOrigin);
    const passwordPage = "/auth/recovery/new-password";
    const recoveredUser = await followAction(client, cookies, recovery, "recovery", passwordPage);
    assert.equal(recoveredUser.id, testUserId, "recovery callback must authenticate the same user");
    const passwordScreen = await fetch(new URL(passwordPage, webOrigin), {
      redirect: "manual", headers: cookieHeaders(cookies),
    });
    assert.equal(passwordScreen.status, 200, "the recovery session can open the password form");
    assert.ok((await passwordScreen.text()).includes("Choose a new password"));
    const passwordUpdate = await client.auth.updateUser({ password: replacementPassword });
    assert.ifError(passwordUpdate.error);
    await client.auth.signOut();

    const oldSignIn = await client.auth.signInWithPassword({ email, password: initialPassword });
    assert.ok(oldSignIn.error && !oldSignIn.data.session, "the original password must stop working");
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
