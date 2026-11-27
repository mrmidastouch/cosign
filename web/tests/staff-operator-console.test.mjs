import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import path from "node:path";
import test from "node:test";
import { fileURLToPath } from "node:url";

const repoRoot = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "../..");
const route = readFileSync(path.join(repoRoot, "web/src/app/staff/page.tsx"), "utf8");
const screen = readFileSync(path.join(repoRoot, "web/src/components/staff/staff-operator-console.tsx"), "utf8");
const styles = readFileSync(path.join(repoRoot, "web/src/app/globals.css"), "utf8");
const moduleStyles = readFileSync(path.join(repoRoot, "web/src/components/staff/staff-workspace.module.css"), "utf8");

function cssVariables(rule) {
  return Object.fromEntries([...rule.matchAll(/--([\w-]+):\s*(#[0-9a-f]{3}(?:[0-9a-f]{3})?)/gi)]
    .map(([, name, value]) => [name, value.length === 4
      ? `#${[...value.slice(1)].map((channel) => channel.repeat(2)).join("")}`
      : value]));
}

function contrastRatio(foreground, background) {
  const luminance = (hex) => {
    const channels = [1, 3, 5].map((offset) => parseInt(hex.slice(offset, offset + 2), 16) / 255)
      .map((channel) => channel <= 0.04045 ? channel / 12.92 : ((channel + 0.055) / 1.055) ** 2.4);
    return channels[0] * 0.2126 + channels[1] * 0.7152 + channels[2] * 0.0722;
  };
  const first = luminance(foreground);
  const second = luminance(background);
  return (Math.max(first, second) + 0.05) / (Math.min(first, second) + 0.05);
}

function requiredRule(selector) {
  const escaped = selector.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
  const rule = styles.match(new RegExp(`${escaped}\\s*\\{([^}]*)\\}`));
  assert.ok(rule, `${selector} styles should exist`);
  return rule[1];
}

function requiredModuleRule(selector) {
  const escaped = selector.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
  const rule = moduleStyles.match(new RegExp(`${escaped}\\s*\\{([^}]*)\\}`));
  assert.ok(rule, `${selector} module styles should exist`);
  return rule[1];
}

test("Staff console is private, default-off, and fails closed for other roles", () => {
  assert.match(route, /robots:\s*\{\s*index:\s*false,\s*follow:\s*false\s*\}/);
  assert.match(route, /NEXT_PUBLIC_COSIGN_ENABLE_STAFF_WORKSPACE_SWITCH !== "true"\) notFound\(\)/);
  assert.match(route, /if \(error \|\| !data\.user\) await redirectToSignIn\(\)/);
  assert.match(route, /if \(identities\.role !== "staff"\) notFound\(\)/);
  assert.match(route, /loadAccountSignupIdentities\(client\)/);
});

test("Staff console only links to independently permission-checked queues", () => {
  assert.match(screen, /href="\/app\/creator\/desk"/);
  assert.match(screen, /href="\/app\/brand\/desk"/);
  assert.match(screen, /href="\/staff\/reports"/);
  assert.match(screen, /href="\/staff\/support"/);
  assert.match(screen, /Requires report-review access and MFA/);
  assert.match(screen, /Sensitive views check explicit access and MFA/);
  assert.doesNotMatch(screen, /listCreatorSafetyReports|listSupportTickets|transitionCreatorSafetyReport/);
});

test("Support queue link stays hidden while that operator surface is gated", () => {
  assert.match(route, /supportQueueEnabled=\{supportTicketsPreviewReady\(\)\}/);
  assert.match(screen, /supportQueueEnabled\s*\n\s*\? <article/);
  assert.match(screen, /supportQueueEnabled\s*\? <article[^>]*>[\s\S]*?href="\/staff\/support"[\s\S]*?: <article className="staff-console__card staff-console__card--disabled">\s*<h3>Support tickets<\/h3>\s*<p>Not available yet\.<\/p>\s*<\/article>/);
});

test("Staff console switch controls meet the 44px target and retain visible keyboard focus", () => {
  assert.match(styles, /\.staff-workspace__switch a \{[^}]*min-height: 44px/);
  assert.match(styles, /a:focus-visible \{ outline: 3px solid var\(--lilac\);/);
});

test("Staff switch and status labels keep AA contrast in light and dark themes", () => {
  const themes = [
    ["light", requiredModuleRule(".console")],
    ["dark", requiredModuleRule(".console:global(.role-desk--dark)")],
    ["system dark", moduleStyles.match(
      /@media \(prefers-color-scheme: dark\)\s*\{\s*\.console:global\(\.role-desk--system\)\s*\{([^}]*)\}/,
    )?.[1] ?? ""],
  ];
  for (const [appearance, rule] of themes) {
    const tokens = cssVariables(rule);
    assert.ok(tokens["ops-muted"] && tokens["ops-soft"], `${appearance} Staff palette is defined`);
    assert.ok(contrastRatio(tokens["ops-muted"], tokens["ops-soft"]) >= 4.5,
      `${appearance} workspace switch and status text should meet AA`);
  }
  assert.match(moduleStyles, /\.console :global\(\.staff-workspace__switch a\)\s*\{[^}]*color:\s*var\(--ops-muted\)/);
  assert.match(moduleStyles, /\.console :global\(\.staff-console__card p\)\s*\{[^}]*color:\s*var\(--ops-muted\)/);
});
