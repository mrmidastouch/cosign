import assert from "node:assert/strict";
import test from "node:test";
import {
  RecoverySessionOwnerChangedError, requestCurrentUserPasswordRecovery, requestPasswordRecovery,
  resendSignupConfirmation, signInWithEmail, signUpWithEmail,
  emailAuthSignInHref, isAuthenticatedReturnPath, resolveEmailAuthReturnTo,
  signOut, updateRecoveredPassword,
} from "../src/lib/supabase/email-auth.ts";

test("auth return targets allow only approved same-site destinations", () => {
  assert.equal(resolveEmailAuthReturnTo("/app"), "/app");
  assert.equal(resolveEmailAuthReturnTo("/app/support"), "/app/support");
  assert.equal(resolveEmailAuthReturnTo("/app/support?mode=bug"), "/app/support?mode=bug");
  assert.equal(resolveEmailAuthReturnTo("/app/creator/community/friends/123/messages?tab=recent"),
    "/app/creator/community/friends/123/messages?tab=recent");
  assert.equal(resolveEmailAuthReturnTo("/brand/campaigns/123/edit?workspace=456"),
    "/brand/campaigns/123/edit?workspace=456");
  assert.equal(resolveEmailAuthReturnTo("/campaigns/22222222-2222-4222-8222-222222222222?version=3"),
    "/campaigns/22222222-2222-4222-8222-222222222222?version=3");
  assert.equal(resolveEmailAuthReturnTo("/campaigns/22222222-2222-4222-8222-222222222222?version=3&next=https://evil.example"),
    "/onboarding");
  assert.equal(resolveEmailAuthReturnTo("/onboarding"), "/onboarding");
  assert.equal(resolveEmailAuthReturnTo("/onboarding?role=creator"), "/onboarding?role=creator");
  assert.equal(resolveEmailAuthReturnTo("/onboarding?role=brand"), "/onboarding?role=brand");
  assert.equal(resolveEmailAuthReturnTo("/onboarding?role=admin"), "/onboarding");
  assert.equal(resolveEmailAuthReturnTo("/onboarding?role=creator&next=https://evil.example"), "/onboarding");
  assert.equal(resolveEmailAuthReturnTo("https://evil.example"), "/onboarding");
  assert.equal(resolveEmailAuthReturnTo("https://evil.example", "/app"), "/app");
  assert.equal(resolveEmailAuthReturnTo("//evil.example/app", "/app"), "/app");
  assert.equal(resolveEmailAuthReturnTo("/app/%2e%2e/auth", "/app"), "/app");
  assert.equal(resolveEmailAuthReturnTo("/app/creator/desk?next=https://evil.example", "/app"), "/app");
  assert.equal(resolveEmailAuthReturnTo("/settings/appearance?returnTo=//evil.example", "/app"), "/app");
  assert.equal(resolveEmailAuthReturnTo("/app/creator/desk?redirect_url=https://evil.example", "/app"), "/app");
  assert.equal(resolveEmailAuthReturnTo("/app/support?mode=bug&next=https://evil.example"), "/onboarding");
});

test("only authenticated product routes are eligible for deep-link resumption", () => {
  assert.equal(isAuthenticatedReturnPath("/app"), true);
  assert.equal(isAuthenticatedReturnPath("/app/creator/desk"), true);
  assert.equal(isAuthenticatedReturnPath("/brand/contracts"), true);
  assert.equal(isAuthenticatedReturnPath("/creator/profile"), true);
  assert.equal(isAuthenticatedReturnPath("/staff/reports"), true);
  assert.equal(isAuthenticatedReturnPath("/auth/callback"), false);
  assert.equal(isAuthenticatedReturnPath("/account-deletion"), false);
  assert.equal(isAuthenticatedReturnPath("/brands"), false);
});

test("protected-route sign-in links preserve only the safe internal return destination", () => {
  const approval = "/deals/22222222-2222-4222-8222-222222222222/messages?completionNotice=11111111-1111-4111-8111-111111111111&completionRequest=33333333-3333-4333-8333-333333333333";
  assert.equal(new URL(emailAuthSignInHref(approval), "https://cosign.invalid").searchParams.get("next"), approval);
  assert.equal(emailAuthSignInHref("/app/creator/community/friends/123/messages?tab=recent"),
    "/auth?mode=signin&next=%2Fapp%2Fcreator%2Fcommunity%2Ffriends%2F123%2Fmessages%3Ftab%3Drecent");
  assert.equal(emailAuthSignInHref("/app/support?mode=bug"),
    "/auth?mode=signin&next=%2Fapp%2Fsupport%3Fmode%3Dbug");
  assert.equal(emailAuthSignInHref("https://evil.example/path"),
    "/auth?mode=signin&next=%2Fapp");
});

test("email signup preserves callback and waits for required confirmation", async () => {
  let submitted;
  const client = { auth: { signUp: async (input) => {
    submitted = input;
    return { data: { user: { id: "created" }, session: null }, error: null };
  } } };
  assert.deepEqual(await signUpWithEmail(client, "  creator@example.com  ", "private-password", "https://example.test/auth/callback", "https://example.test"),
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
  assert.deepEqual(await signUpWithEmail(client, "creator@example.com", "private-password", "https://example.test/auth/callback", "https://example.test"),
    { kind: "authenticated", userId: "created" });
});

test("role page signup can resume its preference through the email confirmation callback", async () => {
  for (const role of ["creator", "brand"]) {
    let submitted;
    const client = { auth: { signUp: async (input) => {
      submitted = input;
      return { data: { user: { id: "created" }, session: null }, error: null };
    } } };
    const callback = `https://example.test/auth/callback?next=${encodeURIComponent(`/onboarding?role=${role}`)}`;
    assert.deepEqual(await signUpWithEmail(client, "owner@example.com", "private-password", callback, "https://example.test"),
      { kind: "confirmation_required" });
    assert.equal(submitted.options.emailRedirectTo, callback);
  }

  const invalid = "https://example.test/auth/callback?next=%2Fonboarding%3Frole%3Dadmin";
  await assert.rejects(signUpWithEmail({ auth: { signUp: async () => ({ data: {}, error: null }) } },
    "owner@example.com", "private-password", invalid, "https://example.test"), /Invalid signup confirmation/);
});

test("email signup rejects callbacks outside the configured Cosign origin before sending", async () => {
  let calls = 0;
  const client = { auth: { signUp: async () => {
    calls += 1;
    return { data: { user: null, session: null }, error: null };
  } } };
  await assert.rejects(signUpWithEmail(client, "creator@example.com", "private-password",
    "https://evil.example/auth/callback", "https://cosign.example"), /Invalid signup confirmation/);
  await assert.rejects(signUpWithEmail(client, "creator@example.com", "private-password",
    "https://cosign.example.evil/auth/callback", "https://cosign.example"), /Invalid signup confirmation/);
  await assert.rejects(signUpWithEmail(client, "creator@example.com", "private-password",
    "http://cosign.example/auth/callback", "https://cosign.example"), /Invalid signup confirmation/);
  assert.equal(calls, 0);
});

test("email auth accepts loopback callbacks only in configured local development", async () => {
  const previousEnvironment = process.env.NEXT_PUBLIC_COSIGN_BACKEND_ENV;
  process.env.NEXT_PUBLIC_COSIGN_BACKEND_ENV = "development";
  const client = { auth: { signUp: async () => ({
    data: { user: { id: "created" }, session: null }, error: null,
  }) } };
  try {
    assert.deepEqual(await signUpWithEmail(client, "creator@example.com", "private-password",
      "http://localhost:3000/auth/callback", "http://localhost:3000"),
    { kind: "confirmation_required" });
    await assert.rejects(signUpWithEmail(client, "creator@example.com", "private-password",
      "http://localhost:3000/auth/callback", "https://cosign.example"), /Invalid signup confirmation/);
    await assert.rejects(signUpWithEmail(client, "creator@example.com", "private-password",
      "http://127.0.0.1:3000/auth/callback", "http://localhost:3000"), /Invalid signup confirmation/);
  } finally {
    if (previousEnvironment === undefined) delete process.env.NEXT_PUBLIC_COSIGN_BACKEND_ENV;
    else process.env.NEXT_PUBLIC_COSIGN_BACKEND_ENV = previousEnvironment;
  }
});

test("signup confirmation resend uses the fixed signup callback and neutral request", async () => {
  let submitted;
  const client = { auth: { resend: async (input) => {
    submitted = input;
    return { error: null };
  } } };
  await resendSignupConfirmation(client, "  creator@example.com  ", "https://cosign.example/auth/callback", "https://cosign.example");
  assert.deepEqual(submitted, {
    type: "signup",
    email: "creator@example.com",
    options: { emailRedirectTo: "https://cosign.example/auth/callback" },
  });
});

test("signup confirmation resend rejects unsafe or mismatched callback URLs before sending", async () => {
  let calls = 0;
  const client = { auth: { resend: async () => {
    calls += 1;
    return { error: null };
  } } };
  await assert.rejects(resendSignupConfirmation(client, "bad", "https://cosign.example/auth/callback", "https://cosign.example"), /Invalid/);
  await assert.rejects(resendSignupConfirmation(client, "creator@example.com", "https://evil.example/auth/callback", "https://cosign.example"), /Invalid/);
  await assert.rejects(resendSignupConfirmation(client, "creator@example.com", "https://cosign.example/auth/callback?flow=recovery", "https://cosign.example"), /Invalid/);
  await assert.rejects(resendSignupConfirmation(client, "creator@example.com", "https://cosign.example/auth/callback?next=https%3A%2F%2Fevil.example", "https://cosign.example"), /Invalid/);
  await assert.rejects(resendSignupConfirmation(client, "creator@example.com", "https://cosign.example@evil.example/auth/callback", "https://cosign.example"), /Invalid/);
  assert.equal(calls, 0);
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
    "https://example.test/auth/callback?flow=recovery", "https://example.test");
  assert.deepEqual(submitted, ["creator@example.com", {
    redirectTo: "https://example.test/auth/callback?flow=recovery",
  }]);
  const callback = new URL("https://example.test/auth/callback?flow=recovery");
  callback.searchParams.set("next", "/settings/account");
  await requestPasswordRecovery(client, "creator@example.com", callback.href, "https://example.test");
  assert.deepEqual(submitted, ["creator@example.com", { redirectTo: callback.href }]);
  callback.searchParams.append("next", "/app");
  await assert.rejects(requestPasswordRecovery(client, "creator@example.com", callback.href, "https://example.test"), /Invalid/);
  callback.searchParams.set("next", "/settings/account?access_token=private");
  await assert.rejects(requestPasswordRecovery(client, "creator@example.com", callback.href, "https://example.test"), /Invalid/);
  await assert.rejects(requestPasswordRecovery(client, "creator@example.com",
    "https://evil.test/auth/callback?flow=recovery", "https://example.test"), /Invalid/);
  await assert.rejects(requestPasswordRecovery(client, "bad",
    "https://example.test/auth/callback?flow=recovery", "https://example.test"), /Invalid/);
  await assert.rejects(requestPasswordRecovery(client, "creator@example.com",
    "https://example.test/auth/callback?flow=recovery&next=https%3A%2F%2Fevil.test", "https://example.test"), /Invalid/);
  await assert.rejects(requestPasswordRecovery(client, "creator@example.com",
    "http://example.test/auth/callback?flow=recovery", "https://example.test"), /Invalid/);
});

test("account settings sends recovery only to the authenticated account email", async () => {
  let submitted;
  const client = { auth: {
    getUser: async () => ({ data: { user: { id: "creator", email: " owner@example.com " } }, error: null }),
    resetPasswordForEmail: async (...args) => { submitted = args; return { error: null }; },
  } };
  await requestCurrentUserPasswordRecovery(client,
    "https://example.test/auth/callback?flow=recovery", "https://example.test");
  assert.deepEqual(submitted, ["owner@example.com", {
    redirectTo: "https://example.test/auth/callback?flow=recovery",
  }]);

  const signedOut = { auth: {
    getUser: async () => ({ data: { user: null }, error: null }),
    resetPasswordForEmail: async () => { throw new Error("must not send"); },
  } };
  await assert.rejects(requestCurrentUserPasswordRecovery(signedOut,
    "https://example.test/auth/callback?flow=recovery", "https://example.test"), /signed-in/);
});

test("password update requires a confirmed recovery session and matching user", async () => {
  const recoverySession = {
    access_token: "captured-access", refresh_token: "captured-refresh",
    user: { id: "creator" },
  };
  let activeOwner = "creator";
  let capturedTokens;
  let updateCount = 0;
  let signOutScope;
  const client = { auth: {
    getSession: async () => ({ data: { session: recoverySession }, error: null }),
    getUser: async () => ({ data: { user: { id: activeOwner } }, error: null }),
  } };
  const operationClient = { auth: {
    setSession: async (tokens) => {
      capturedTokens = tokens;
      return { data: { user: { id: "creator" } }, error: null };
    },
    getUser: async () => ({ data: { user: { id: "creator" } }, error: null }),
    updateUser: async () => {
      updateCount += 1;
      return { data: { user: { id: "creator" } }, error: null };
    },
    signOut: async (options) => { signOutScope = options.scope; return { error: null }; },
  } };
  const makeOperationClient = (session) => {
    assert.equal(session, recoverySession);
    return operationClient;
  };

  assert.equal(await updateRecoveredPassword(client, "new-private-password", "creator", makeOperationClient), "creator");
  assert.deepEqual(capturedTokens, { access_token: "captured-access", refresh_token: "captured-refresh" });
  assert.equal(updateCount, 1);
  assert.equal(signOutScope, "local");
  await assert.rejects(updateRecoveredPassword(client, "short", "creator", makeOperationClient), /at least 8/);

  await assert.rejects(updateRecoveredPassword(client, "new-private-password", "other", () => {
    throw new Error("must not create an operation client for a mismatched route owner");
  }), RecoverySessionOwnerChangedError);

  activeOwner = "other";
  await assert.rejects(updateRecoveredPassword(client, "new-private-password", "creator", makeOperationClient),
    RecoverySessionOwnerChangedError);
  assert.equal(updateCount, 2, "the captured Creator session performed the change before the browser owner check");

  const expiredOperationClient = { auth: {
    setSession: async () => ({ data: { user: null }, error: new Error("expired") }),
    signOut: async () => ({ error: null }),
  } };
  activeOwner = "creator";
  await assert.rejects(updateRecoveredPassword(client, "new-private-password", "creator", () => expiredOperationClient),
    /recovery session has expired/);
});

test("sign out waits for the Auth service and surfaces failure", async () => {
  const client = { auth: { signOut: async () => ({ error: null }) } };
  await signOut(client);
  client.auth.signOut = async () => ({ error: new Error("network failed") });
  await assert.rejects(signOut(client), /network failed/);
});
