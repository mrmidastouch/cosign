import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import { roleNavigationDestinations } from "../src/lib/role-navigation.ts";

const styles = readFileSync(new URL("../src/app/globals.css", import.meta.url), "utf8");
const navigation = readFileSync(new URL("../src/components/desks/desk-navigation.tsx", import.meta.url), "utf8");

test("role navigation follows the approved Creator and Brand destination order", () => {
  assert.deepEqual(roleNavigationDestinations.creator,
    ["Desk", "Board", "Community", "Deals", "Training", "Office"]);
  assert.deepEqual(roleNavigationDestinations.brand,
    ["Desk", "Campaigns", "Creators", "Contracts", "Inbox", "Team"]);
  assert.match(navigation, /roleNavigationDestinations\[role\]\.map/);
  assert.match(navigation, /const workspaceQuery = workspaceId \? `\?workspace=\$\{encodeURIComponent\(workspaceId\)\}` : ""/);
  assert.match(navigation, /Team: `\/app\/brand\/team\$\{workspaceQuery\}`/);
  assert.match(navigation, /available: ready\[label\] !== false/,
    "omitting an explicit availability flag keeps the destination usable on sibling routes");
});

test("authenticated web workspaces switch from phone tabs to a desktop rail", () => {
  assert.match(styles, /\.desk-nav\s*\{[^}]*bottom:\s*max\(10px, env\(safe-area-inset-bottom\)\)[^}]*transform:\s*translateX\(50%\)/,
    "compact screens keep the floating bottom navigation");
  assert.match(styles, /\.desk-nav\s*\{[^}]*grid-template-columns:\s*repeat\(var\(--desk-nav-columns\), minmax\(0, 1fr\)\)/);
  assert.match(styles, /\.desk-nav\s*\{[^}]*background:\s*var\(--desk-card-surface, var\(--surface\)\)/,
    "navigation remains opaque on routes that do not define workspace card tokens");
  assert.match(styles, /\.desk-nav__item\.is-current\s*\{[^}]*background:\s*var\(--desk-active-surface, var\(--surface-soft\)\)/,
    "the selected destination retains a visible surface on every role route");
  const desktopRules = [...styles.matchAll(/@media \(min-width: 1024px\) \{([\s\S]*?)\n\}/g)]
    .map(([, rules]) => rules)
    .find((rules) => rules.includes("body:has(.role-desk--creator .desk-nav)")) ?? "";
  const content = desktopRules.match(/body:has\(\.role-desk--creator \.desk-nav\),\s*body:has\(\.role-desk--brand \.desk-nav\)\s*\{([^}]*)\}/)?.[1] ?? "";
  const rail = desktopRules.match(/\.role-desk--creator \.desk-nav,\s*\.role-desk--brand \.desk-nav\s*\{([^}]*)\}/)?.[1] ?? "";
  const width = rail.match(/(?:^|\s)width:\s*(\d+px)/)?.[1];
  assert.ok(width, "both workspaces use one fixed desktop rail width");
  assert.equal(content.match(/padding-left:\s*(\d+px)/)?.[1], width,
    "main content starts where the desktop rail ends");
  assert.match(rail, /inset:\s*0 auto 0 0/);
  assert.match(rail, /min-height:\s*100svh/);
  assert.match(rail, /overflow-y:\s*auto/);
  assert.match(rail, /transform:\s*none/);
  assert.match(rail, /border-radius:\s*0/);
  assert.match(rail, /background:\s*var\(--surface\)/,
    "the rail uses the same theme canvas as its workspace");
});
