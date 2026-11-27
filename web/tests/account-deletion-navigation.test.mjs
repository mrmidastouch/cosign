import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

const shell = readFileSync(new URL("../src/components/public-shell.tsx", import.meta.url), "utf8");
const accountSettings = readFileSync(new URL("../src/app/settings/account/page.tsx", import.meta.url), "utf8");
const deletionPage = readFileSync(new URL("../src/app/account-deletion/page.tsx", import.meta.url), "utf8");
const accountPage = readFileSync(new URL("../src/app/settings/account/page.tsx", import.meta.url), "utf8");
const accountControls = readFileSync(new URL("../src/components/settings/account-data-controls.tsx", import.meta.url), "utf8");
const reviewPage = readFileSync(new URL("../src/app/staff/account-deletion/page.tsx", import.meta.url), "utf8");
const reviewQueue = readFileSync(new URL("../src/components/staff/account-deletion-review-queue.tsx", import.meta.url), "utf8");

test("account deletion is linked from signed-in settings, not the public footer", () => {
  assert.doesNotMatch(shell, /<Link href="\/account-deletion">/);
  assert.match(shell, /<Link href="\/privacy">Privacy<\/Link>/, "privacy remains in the public footer");
  assert.match(shell, /<Link href="\/terms">Terms<\/Link>/, "terms remain in the public footer");
  assert.match(accountSettings, /<Link href="\/account-deletion">Account deletion information/);
});

test("account settings describe verified social connections and link Creator owners to management", () => {
  assert.doesNotMatch(accountSettings, /Cosign social authorization is not enabled/);
  assert.match(accountSettings, /only after provider sign-in verifies ownership/i);
  assert.match(accountSettings, /A handle in your profile alone does not verify an account/);
  assert.match(accountSettings, /canManageCreatorAccounts && <Link[^>]+href="\/app\/creator\/profile\/accounts"/);
});

test("public account information points to available settings options and Support", () => {
  assert.match(deletionPage, /"\/account-deletion"/);
  assert.match(deletionPage, /Check the available options in Account &amp; data settings\./);
  assert.match(deletionPage, /If account controls are unavailable, contact Support/);
  assert.match(deletionPage, /Signing out does not delete stored data\./);
  assert.match(deletionPage, /href="\/auth\?mode=signin&next=%2Fsettings%2Faccount"/);
  assert.match(deletionPage, /href="\/support">Contact Support/);
  assert.doesNotMatch(deletionPage, /Start a data export or deletion request/);
  assert.doesNotMatch(deletionPage, /submit (?:a )?request|request form|request deletion/i);
});

test("account data actions stay hidden until the lifecycle endpoint is configured", () => {
  assert.match(accountPage, /available=\{accountLifecycleAvailable\}/);
  assert.match(accountControls, /if \(available\) \{/);
  assert.match(accountControls, /void refresh\(\)/);
  assert.match(accountControls, /!available \? <p className=\{styles\.state\} role="status">/);
  assert.match(accountControls, /Account export and deletion requests aren’t enabled in this build/);
  assert.match(accountControls, /available && loading/);
});

test("unavailable account data controls do not promise actions that are disabled", () => {
  assert.match(accountPage, /const accountLifecycleAvailable = accountLifecyclePreviewReady\(\)/);
  assert.match(accountPage, /accountLifecycleAvailable \? "Export or request account deletion" : "Account data controls"/);
  assert.match(accountPage, /!accountLifecycleAvailable && <p>Review the current status of account export and deletion below\.<\/p>/);
  assert.match(accountControls, /!available \? <p className=\{styles\.state\} role="status">/);
  assert.match(accountControls, /Account export and deletion requests aren’t enabled in this build/);
  assert.match(accountControls, /\{available \? <div className=\{styles\.actions\}>/,
    "export and deletion actions only render when the lifecycle endpoint is enabled");
});

test("the Staff deletion queue hides its rows after an account or MFA session changes", () => {
  assert.match(reviewPage, /AccountDeletionReviewQueue key=\{data\.user\.id\} userId=\{data\.user\.id\}/);
  assert.match(reviewQueue, /observeStaffSession\(createBrowserSupabaseClient\(\), userId/);
  assert.match(reviewQueue, /setAccess\(\(current\) => current === "changed" \? current : next\)/);
  assert.match(reviewQueue, /access !== "ready"[\s\S]*?Refresh the queue to verify Staff access[\s\S]*?<tbody>/);
  assert.match(reviewQueue, /<a[^>]+href="\/staff\/account-deletion">Refresh queue<\/a>/);
});
