import assert from "node:assert/strict";
import test from "node:test";
import { resolveEmailAuthFocusTarget } from "../src/lib/email-auth-focus.ts";

const state = (overrides = {}) => ({
  mode: "intro",
  confirmation: false,
  recoveryRequested: false,
  requested: null,
  ...overrides,
});

test("direct Auth routes focus the active screen heading", () => {
  assert.equal(resolveEmailAuthFocusTarget(state()), "intro");
  assert.equal(resolveEmailAuthFocusTarget(state({ mode: "welcome" })), "welcome");
  assert.equal(resolveEmailAuthFocusTarget(state({ mode: "signup" })), "signup");
  assert.equal(resolveEmailAuthFocusTarget(state({ mode: "signin" })), "signin");
});

test("Auth transitions focus the requested heading or confirmation status", () => {
  assert.equal(resolveEmailAuthFocusTarget(state({ mode: "signin", requested: "recovery" })), "recovery");
  assert.equal(resolveEmailAuthFocusTarget(state({ confirmation: true })), "status");
  assert.equal(resolveEmailAuthFocusTarget(state({ recoveryRequested: true })), "status");
  assert.equal(resolveEmailAuthFocusTarget(state({ mode: "signin", requested: "signup" })), "signup");
});
