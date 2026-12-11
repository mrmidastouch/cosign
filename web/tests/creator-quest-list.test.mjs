import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

const route = readFileSync(new URL("../src/app/app/creator/office/quests/page.tsx", import.meta.url), "utf8");
const component = readFileSync(new URL("../src/components/desks/creator-quest-list.tsx", import.meta.url), "utf8");
const office = readFileSync(new URL("../src/components/desks/creator-office.tsx", import.meta.url), "utf8");
const css = readFileSync(new URL("../src/app/globals.css", import.meta.url), "utf8");
const questStyles = readFileSync(new URL("../src/components/desks/creator-quest-list.module.css", import.meta.url), "utf8");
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
  assert.match(route, /if \(auth\.status === "anonymous"\) return redirectToSignIn\(\)/);
  assert.match(route, /if \(auth\.status !== "authenticated"\) return <QuestsLoadFailure \/>/);
  assert.match(route, /resume\.kind !== "creator_ready"\) notFound\(\);/);
  assert.match(route, /<CreatorQuestList userId=\{auth\.user\.id\}/);
  assert.match(component, /client\.auth\.onAuthStateChange\(/);
  assert.match(component, /if \(!sessionChecked \|\| sessionOwner\?\.toLowerCase\(\) !== userId\.toLowerCase\(\)\)/);
  assert.match(component, /setSessionOwner\(null\)/);
  assert.match(component, /router\.replace\(`\/auth\?mode=signin&next=/);
});

test("quest screens use account-owned verified activity and handle unavailable data", () => {
  assert.match(route, /loadMyCreatorQuests\(client\)/);
  assert.match(component, /quests\.map\(\(quest\) => <QuestCard/);
  assert.match(component, /verified \{quest\.completed_count === 1 \? "completion" : "completions"\}/);
  assert.match(component, /quest\.reward_credits > 0[\s\S]*?<strong>\{number\.format\(quest\.reward_credits\)\}<\/strong><small>Credits/);
  assert.match(component, /quests === null[\s\S]*?role="alert"[\s\S]*?Try again/);
  assert.match(component, /role="status"/);
  assert.match(component, /href="\/app\/creator\/office"/);
  assert.match(nativeQuests, /CreatorQuestService\.load\(expectedOwnerID: ownerID\)/,
    "native quest reads stay pinned to the Creator who opened the route");
  assert.match(nativeQuests, /questsUnavailable/);
  assert.doesNotMatch(component, /Open quest|Start quest|Demo|Sample/);
  assert.doesNotMatch(nativeQuests, /Open quest|Start quest|Demo|Sample/);
});

test("Creator Office provides the quest status entry on both clients", () => {
  assert.match(office, /href="\/app\/creator\/office\/quests"/);
  assert.match(office, /<strong>\{ready\.dailyQuests \? "Daily quests" : "Tasks and rewards"\}<\/strong>/);
  assert.match(nativeOffice, /Button\(action: onOpenQuests\)/);
  assert.match(nativeOffice, /onOpenQuests: \{ path\.append\(\.quests\) \}/);
  assert.match(nativeOffice, /case \.quests:\s*screenWithNavigationDock\(CreatorQuestListView\(/);
  assert.match(nativeOffice, /private func workspaceTab\(for destination: Destination\)[\s\S]*?case \.office,[^:]*\.quests[^:]*:\s*return \.office/);
  assert.doesNotMatch(nativeOffice, /showQuestList/);
});

test("web quest status is theme-aware and has visible keyboard focus", () => {
  assert.match(component, /appearance === "dark" \? styles\.dark : appearance === "system" \? styles\.system : styles\.light/);
  assert.match(questStyles, /\.shell\.dark\s*\{[^}]*--quest-canvas:/);
  assert.match(questStyles, /\.shell\.system\s*\{\s*color-scheme: light dark/);
  assert.match(questStyles, /@media \(prefers-color-scheme: dark\)\s*\{\s*\.shell\.system\s*\{[^}]*--quest-canvas:/);
  for (const control of ["back", "retry", "actionLink"]) {
    assert.match(questStyles, new RegExp("\\." + control + "\\s*\\{[^}]*min-height:\\s*44px"));
    assert.match(questStyles, new RegExp("\\." + control + ":focus-visible\\s*\\{[^}]*outline:\\s*3px solid"));
  }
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
