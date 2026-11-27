import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import { createAccountLifecycleRequestGuard } from "../src/lib/account-lifecycle-request-guard.mjs";

const component = readFileSync(new URL("../src/components/settings/account-data-controls.tsx", import.meta.url), "utf8");
const service = readFileSync(new URL("../src/lib/supabase/account-lifecycle.ts", import.meta.url), "utf8");

function deferred() {
  let resolve;
  const promise = new Promise((done) => { resolve = done; });
  return { promise, resolve };
}

test("an identity switch fences off late export and deletion action responses", async () => {
  for (const action of ["export", "request-deletion", "confirm-deletion", "cancel-deletion"]) {
    const guard = createAccountLifecycleRequestGuard();
    const response = deferred();
    const generation = guard.captureIdentity();
    let applied = false;
    const pending = response.promise.then(() => {
      if (guard.isCurrentIdentity(generation)) applied = true;
    });

    guard.invalidateIdentity();
    response.resolve();
    await pending;
    assert.equal(applied, false, `${action} response from the prior identity must be discarded`);
  }
});

test("unmount fences off late export, deletion, and status responses", async () => {
  const guard = createAccountLifecycleRequestGuard();
  const identity = guard.captureIdentity();
  const attempts = [
    ...["export", "request-deletion", "confirm-deletion", "cancel-deletion"].map((action) => {
      const response = deferred();
      let applied = false;
      const pending = response.promise.then(() => {
        if (guard.isCurrentIdentity(identity)) applied = true;
      });
      return { action, response, pending, applied: () => applied };
    }),
    (() => {
      const response = deferred();
      const statusRequest = guard.beginStatusRequest();
      let applied = false;
      const pending = response.promise.then(() => {
        if (guard.isCurrentIdentity(identity) && guard.isLatestStatusRequest(statusRequest)) applied = true;
      });
      return { action: "deletion-status", response, pending, applied: () => applied };
    })(),
  ];

  guard.invalidateIdentity();
  for (const attempt of attempts) attempt.response.resolve();
  await Promise.all(attempts.map((attempt) => attempt.pending));
  for (const attempt of attempts) assert.equal(attempt.applied(), false, `${attempt.action} must be discarded after unmount`);
});

test("only the newest account status lookup may update the controls", () => {
  const guard = createAccountLifecycleRequestGuard();
  const older = guard.beginStatusRequest();
  const newer = guard.beginStatusRequest();

  assert.equal(guard.isLatestStatusRequest(older), false);
  assert.equal(guard.isLatestStatusRequest(newer), true);
});

test("the account controls invalidate identity work on auth changes and effect cleanup", () => {
  assert.match(component, /const invalidateAccount = useCallback\(\(\) => \{\s*lifecycleGuard\.invalidateIdentity\(\)/);
  assert.match(component, /onAuthStateChange\([\s\S]*?invalidateAccount\(\)/);
  assert.match(component, /return \(\) => \{\s*lifecycleGuard\.invalidateIdentity\(\)/);
  assert.match(component, /lifecycleGuard\.isCurrentIdentity\(generation\)[\s\S]*?const blob =/);
});

test("account export and deletion RPCs dispatch through the verified owner's pinned token", () => {
  assert.match(service, /const accessToken = await verifyAccountLifecycleOwner\(client, expectedUserId\)/);
  assert.match(service, /const ownerClient = createOwnerAccessClient\(accessToken\)/);
  assert.match(service, /pendingClient = ownerClient as unknown as SupabaseClient<AccountLifecycleDatabase>/);
  assert.match(service, /const result = await rpc/);
  assert.match(service, /const result = await rpc;\s*await verifyAccountLifecycleOwner\(client, expectedUserId\)/);
  assert.doesNotMatch(service, /pendingClient = client as unknown as SupabaseClient<AccountLifecycleDatabase>/);
});

test("status responses are fenced by both identity and latest lookup", () => {
  assert.match(component, /const statusGeneration = lifecycleGuard\.beginStatusRequest\(\)/);
  assert.match(component, /isCurrentIdentity\(identityGeneration\)[\s\S]*?isLatestStatusRequest\(statusGeneration\)[\s\S]*?applyStatus\(data\)/);
});

test("all deletion actions discard responses after the account scope changes", () => {
  for (const [name, operation] of [
    ["requestDeletion", "request-deletion"], ["confirmDeletion", "confirm-deletion"], ["cancelDeletion", "cancel-deletion"],
  ]) {
    const action = component.match(new RegExp(`async function ${name}\\(\\) \\{([\\s\\S]*?)\\n  \\}`))?.[1] ?? "";
    assert.ok(action.includes(`beginAction("${operation}")`), `${name} captures its owner generation`);
    assert.match(action, /const \{ generation \} = action;/);
    assert.match(action, /if \(!lifecycleGuard\.isCurrentIdentity\(generation\)\) return;/, `${name} drops stale results`);
  }
});

test("confirmation and cancellation require the exact request and returned status", () => {
  const confirm = component.match(/async function confirmDeletion\(\) \{([\s\S]*?)\n  \}/)?.[1] ?? "";
  const cancel = component.match(/async function cancelDeletion\(\) \{([\s\S]*?)\n  \}/)?.[1] ?? "";

  assert.match(confirm, /isDeletionRequestStatus\(data, requestId, "confirmed_pending_review"\)/);
  assert.ok(confirm.indexOf("isDeletionRequestStatus(data") < confirm.indexOf("await announceDeletion(data"),
    "confirmation is shown only after the matching request is confirmed");
  assert.match(cancel, /isDeletionRequestStatus\(data, requestId, "cancelled"\)/);
  assert.ok(cancel.indexOf("isDeletionRequestStatus(data") < cancel.indexOf("await announceDeletion(data"),
    "cancellation is shown only after the matching request is cancelled");
});

test("a mutation retires a superseded status load and a successful receipt rechecks the current request", () => {
  const guard = createAccountLifecycleRequestGuard();
  const held = guard.beginStatusRequest();
  guard.invalidateStatusRequests();
  const readback = guard.beginStatusRequest();
  assert.equal(guard.isLatestStatusRequest(held), false);
  assert.equal(guard.isLatestStatusRequest(readback), true);
  assert.match(component, /actionInFlight\.current = token;\s*lifecycleGuard\.invalidateStatusRequests\(\);\s*statusInFlight\.current = null;\s*setLoading\(false\)/);
  assert.match(component, /const current = await refresh\("receipt"\);\s*if \(!lifecycleGuard\.isCurrentIdentity\(generation\)\) return;\s*if \(!current\) applyStatus\(data\);\s*if \(!current \|\| sameRequest\(current\.request, data\.request\)\)/);
});

test("foreground reconciliation resets typed confirmation only when the request changes", () => {
  assert.match(component, /window\.addEventListener\("focus", checkCurrentRequest\)/);
  assert.match(component, /if \(!sameRequest\(latestRequest\.current, data\.request\)\) \{\s*setConfirmation\(""\)/);
  assert.match(component, /left\?\.request_id === right\?\.request_id && left\?\.status === right\?\.status/);
  assert.match(component, /"request-deletion", data\.request\.request_id\)/);
});

test("foreground and reconnect checks survive an older read or action in progress", () => {
  assert.match(component, /window\.addEventListener\("online", checkCurrentRequest\)/);
  assert.match(component, /window\.removeEventListener\("online", checkCurrentRequest\)/);
  assert.match(component, /if \(mode === "foreground"\) \{\s*if \(document\.visibilityState !== "visible" \|\| navigator\.onLine === false\) return null;/);
  assert.match(component, /if \(actionInFlight\.current \|\| statusInFlight\.current !== null\) \{\s*foregroundRefreshPending\.current = true;\s*return null;/);
  assert.match(component, /isLatestStatusRequest\(statusGeneration\)\) \{\s*statusInFlight\.current = null;[\s\S]*?if \(foregroundRefreshPending\.current && !actionInFlight\.current\) void readStatus\("foreground"\)/);
  assert.match(component, /function finishAction[\s\S]*?if \(foregroundRefreshPending\.current\) void refresh\("foreground"\)/);
  assert.match(component, /accountCurrent\.current = false;[\s\S]*?foregroundRefreshPending\.current = false;/);
});

test("an account deletion hold replaces confirmation with current checks and a refresh action", () => {
  assert.match(component, /status\.preflight\?\.eligible === false[\s\S]*?confirmation !== CONFIRMATION_PHRASE\) return/);
  assert.match(component, /canConfirm = request\?\.status === "requested" && !confirmationBlocked/);
  assert.match(component, /confirmationBlocked && <button[\s\S]*?onClick=\{\(\) => void refresh\(\)\}[\s\S]*?Refresh deletion checks/);
  assert.match(service, /message === "account_deletion_preflight_blocked"[\s\S]*?Resolve the deletion checks before confirming this request/);
});
