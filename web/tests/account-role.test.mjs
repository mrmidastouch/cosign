import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { accountRoleAllowsSection, resolveAccountRole } from "../src/lib/supabase/account-role.ts";

test("signup identity selects exactly one account section", () => {
  assert.equal(resolveAccountRole(true, false), "creator");
  assert.equal(resolveAccountRole(false, true), "brand");
  assert.equal(resolveAccountRole(false, false), "unassigned");
  assert.equal(resolveAccountRole(true, true), "conflict");
  assert.equal(resolveAccountRole(false, false, true), "staff");
  assert.equal(resolveAccountRole(true, false, true), "conflict");
  assert.equal(resolveAccountRole(false, true, true), "conflict");
});

test("regular account roles cannot enter the other section or a dual-role route", () => {
  assert.equal(accountRoleAllowsSection("creator", "creator"), true);
  assert.equal(accountRoleAllowsSection("creator", "brand"), false);
  assert.equal(accountRoleAllowsSection("brand", "creator"), false);
  assert.equal(accountRoleAllowsSection("brand", "brand"), true);
  assert.equal(accountRoleAllowsSection("conflict", "creator"), false);
  assert.equal(accountRoleAllowsSection("conflict", "brand"), false);
  assert.equal(accountRoleAllowsSection("staff", "creator"), true);
  assert.equal(accountRoleAllowsSection("staff", "brand"), true);
});

test("every private Creator and Brand route tree uses the server-side account-role gate", () => {
  const routes = [
    ["../src/app/app/creator/layout.tsx", 'requireAccountSection("creator")'],
    ["../src/app/board/layout.tsx", 'requireAccountSection("creator")'],
    ["../src/app/deals/layout.tsx", 'requireAccountSection("creator")'],
    ["../src/app/notifications/layout.tsx", 'requireAccountSection("creator")'],
    ["../src/app/app/brand/layout.tsx", 'requireAccountSection("brand")'],
    ["../src/app/brand/layout.tsx", 'requireAccountSection("brand")'],
    ["../src/app/settings/notifications/page.tsx", "requireAccountSection(role)"],
  ];
  for (const [route, guard] of routes) {
    const source = readFileSync(fileURLToPath(new URL(route, import.meta.url)), "utf8");
    assert.ok(source.includes(guard), `${route} must call ${guard}`);
  }
});
