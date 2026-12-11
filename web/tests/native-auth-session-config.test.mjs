import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

const backend = readFileSync(new URL("../../ios/Cosign/Sources/CosignBackend.swift", import.meta.url), "utf8");
const app = readFileSync(new URL("../../ios/Cosign/Sources/CosignApp.swift", import.meta.url), "utf8");

test("native Supabase clients emit stored sessions before refresh", () => {
  const accountClient = backend.match(/private static let configuredClient:[\s\S]*?\n    \}\(\)/)?.[0];
  const publicClient = backend.match(/private static let configuredPublicClient:[\s\S]*?\n    \}\(\)/)?.[0];

  assert.ok(accountClient, "the account Supabase client is present");
  assert.ok(publicClient, "the sessionless public-read client is present");
  assert.match(accountClient, /emitLocalSessionAsInitialSession:\s*true/);
  assert.match(publicClient, /emitLocalSessionAsInitialSession:\s*true/);
  assert.match(publicClient, /storage:\s*PublicReadAuthStorage\(\)/);
  assert.match(publicClient, /autoRefreshToken:\s*false/);
});

test("native workspace routing validates a restored session with Auth", () => {
  const accountCheck = app.match(/private func checkAccount\(\) async \{[\s\S]*?\n    \}/)?.[0];
  assert.ok(accountCheck, "the startup account check is present");
  assert.match(accountCheck, /guard let localSession = client\.auth\.currentSession else/);
  assert.match(accountCheck, /try await client\.auth\.user\(\)/);
  assert.match(accountCheck, /guard user\.id == localIdentity\.ownerID, currentIdentity == localIdentity else/,
    "a validated user must still match the session that started the check");
  assert.match(accountCheck, /accountCheckFailed = true/,
    "a failed refresh or user check must preserve a recoverable account-check state");
});
