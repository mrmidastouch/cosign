import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import { roleNavigationDestinations } from "../src/lib/role-navigation.ts";

const styles = readFileSync(new URL("../src/app/globals.css", import.meta.url), "utf8");

test("role navigation follows the approved Creator and Brand destination order", () => {
  assert.deepEqual(roleNavigationDestinations.creator,
    ["Desk", "Board", "Community", "Deals", "Training", "Office"]);
  assert.deepEqual(roleNavigationDestinations.brand,
    ["Desk", "Campaigns", "Creators", "Contracts", "Inbox"]);
});

test("authenticated web workspaces switch from phone tabs to a desktop rail", () => {
  assert.match(styles, /\.desk-nav\s*\{[^}]*bottom:\s*max\(10px, env\(safe-area-inset-bottom\)\)[^}]*transform:\s*translateX\(50%\)/,
    "compact screens keep the floating bottom navigation");
  assert.match(styles, /\.desk-nav\s*\{[^}]*background:\s*var\(--desk-card-surface, var\(--surface\)\)/,
    "navigation remains opaque on routes that do not define workspace card tokens");
  assert.match(styles, /\.desk-nav__item\.is-current\s*\{[^}]*background:\s*var\(--desk-active-surface, var\(--surface-soft\)\)/,
    "the selected destination retains a visible surface on every role route");
  const desktopRules = [...styles.matchAll(/@media \(min-width: 1024px\) \{([\s\S]*?)\n\}/g)]
    .map(([, rules]) => rules)
    .find((rules) => rules.includes("body:has(.desk-nav)")) ?? "";
  assert.match(desktopRules, /body:has\(\.desk-nav\)\s*\{\s*padding-left:\s*240px/,
    "desktop workspace content reserves room beside its navigation rail");
  assert.match(desktopRules, /\.desk-nav\s*\{[^}]*inset:\s*0 auto 0 0[^}]*width:\s*240px[^}]*transform:\s*none/s,
    "the shared navigation becomes a full-height left rail");
  assert.match(desktopRules, /\.creator-board__results,[\s\S]*?grid-template-columns:\s*repeat\(2, minmax\(0, 1fr\)\)/,
    "campaign and workspace lists use desktop width");
});
