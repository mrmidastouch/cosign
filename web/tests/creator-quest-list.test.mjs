import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

const route = readFileSync(new URL("../src/app/app/creator/office/quests/page.tsx", import.meta.url), "utf8");
const component = readFileSync(new URL("../src/components/desks/creator-quest-list.tsx", import.meta.url), "utf8");
const office = readFileSync(new URL("../src/components/desks/creator-office.tsx", import.meta.url), "utf8");
const css = readFileSync(new URL("../src/app/globals.css", import.meta.url), "utf8");
const nativeOffice = readFileSync(new URL("../../ios/Cosign/Sources/RoleDeskViews.swift", import.meta.url), "utf8");
const nativeQuests = readFileSync(new URL("../../ios/Cosign/Sources/CreatorQuestListView.swift", import.meta.url), "utf8");

function cssRule(selector) {
  const escaped = selector.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
  return css.match(new RegExp(`${escaped}\\s*\\{([^}]*)\\}`))?.[1] ?? "";
}

function cssToken(rule, name) {
  const color = rule.match(new RegExp(`${name}:\\s*(#[0-9a-f]{3}(?:[0-9a-f]{3})?)`, "i"))?.[1]?.toLowerCase();
  return color?.length === 4
    ? `#${[...color.slice(1)].map((channel) => channel + channel).join("")}`
    : color;
}

function luminance(hex) {
  const channels = [1, 3, 5].map((offset) => parseInt(hex.slice(offset, offset + 2), 16) / 255);
  const linear = channels.map((channel) => channel <= 0.04045
    ? channel / 12.92
    : ((channel + 0.055) / 1.055) ** 2.4);
  return linear[0] * 0.2126 + linear[1] * 0.7152 + linear[2] * 0.0722;
}

function contrastRatio(first, second) {
  const [lighter, darker] = [luminance(first), luminance(second)].sort((a, b) => b - a);
  return (lighter + 0.05) / (darker + 0.05);
}

test("Creator quest status is private, gated, and owner-role checked", () => {
  assert.match(route, /export const dynamic = "force-dynamic"/);
  assert.match(route, /robots: \{ index: false, follow: false \}/);
  assert.match(route, /if \(!creatorDeskPreviewReady\(\)\) notFound\(\);/);
  assert.match(route, /if \(authError \|\| !auth\.user\) await redirectToSignIn\(\)/);
  assert.match(route, /resume\.kind !== "creator_ready"\) notFound\(\);/);
});

test("web and iOS communicate the not-live state without fictional assignments or awards", () => {
  for (const source of [component, nativeQuests]) {
    assert.match(source, /Quest assignments aren.t live yet\./);
    assert.match(source, /no active targets or quest awards/);
    assert.match(source, /verified progress/);
    assert.match(source, /single award/);
  }
  assert.match(component, /role="status"/);
  assert.match(component, /href="\/app\/creator\/office"/);
  assert.doesNotMatch(component, /Open quest|Start quest|Earn \d+ Credits/);
  assert.doesNotMatch(nativeQuests, /Open quest|Start quest|Earn \d+ Credits/);
});

test("Creator Office provides the quest status entry on both clients", () => {
  assert.match(office, /href="\/app\/creator\/office\/quests"/);
  assert.match(office, /<strong>Quest status<\/strong>/);
  assert.match(nativeOffice, /@State private var showQuestList = false/);
  assert.match(nativeOffice, /CreatorQuestListView\(appearance: appearance\)/);
});

test("web quest status is theme-aware and has visible keyboard focus", () => {
  assert.match(css, /\.creator-quests--dark\s*\{[^}]*--office-canvas: #17151d/);
  assert.match(css, /\.creator-quests--system\s*\{\s*color-scheme: light dark/);
  assert.match(css, /\.creator-quests__back\s*\{[^}]*min-height: 44px/);
  assert.match(css, /\.creator-quests a:focus-visible\s*\{\s*outline: 3px solid #9c80e9/);
  assert.match(css, /\.creator-office__quest-link\s*\{[^}]*min-height: 62px/);
});

test("Creator Office accent links and navigation glyphs remain readable in dark mode", () => {
  const light = cssRule(".creator-office");
  const dark = cssRule(".creator-office--dark");
  const systemDark = css.match(/@media \(prefers-color-scheme: dark\)\s*\{\s*\.creator-office--system\s*\{([^}]*)\}/)?.[1] ?? "";
  const textLink = cssRule(".creator-office__text-link");
  const officeArrow = cssRule(".creator-office__links > a > span:last-child");
  const rankArrow = cssRule(".creator-office__rank-path-link > span:last-child");
  const questArrow = cssRule(".creator-office__quest-link > span:last-child");

  assert.match(textLink, /color:\s*var\(--office-accent-ink\)/);
  assert.match(officeArrow, /color:\s*var\(--office-accent-ink\)/);
  assert.match(rankArrow, /color:\s*var\(--office-accent-ink\)/);
  assert.match(questArrow, /color:\s*var\(--office-accent-ink\)/);
  assert.equal(cssToken(systemDark, "--office-accent-ink"), cssToken(dark, "--office-accent-ink"));
  assert.ok(contrastRatio(cssToken(dark, "--office-accent-ink"), cssToken(dark, "--office-surface")) >= 4.5);
  assert.ok(contrastRatio(cssToken(systemDark, "--office-accent-ink"), cssToken(systemDark, "--office-surface")) >= 4.5);
  assert.ok(contrastRatio(cssToken(light, "--office-accent-ink"), cssToken(light, "--office-surface")) >= 4.5);
});
