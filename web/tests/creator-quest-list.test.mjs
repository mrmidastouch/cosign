import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

const route = readFileSync(new URL("../src/app/app/creator/office/quests/page.tsx", import.meta.url), "utf8");
const component = readFileSync(new URL("../src/components/desks/creator-quest-list.tsx", import.meta.url), "utf8");
const office = readFileSync(new URL("../src/components/desks/creator-office.tsx", import.meta.url), "utf8");
const css = readFileSync(new URL("../src/app/globals.css", import.meta.url), "utf8");
const nativeOffice = readFileSync(new URL("../../ios/Cosign/Sources/RoleDeskViews.swift", import.meta.url), "utf8");
const nativeQuests = readFileSync(new URL("../../ios/Cosign/Sources/CreatorQuestListView.swift", import.meta.url), "utf8");

test("Creator quest status is private, gated, and owner-role checked", () => {
  assert.match(route, /export const dynamic = "force-dynamic"/);
  assert.match(route, /robots: \{ index: false, follow: false \}/);
  assert.match(route, /if \(!creatorDeskPreviewReady\(\)\) notFound\(\);/);
  assert.match(route, /if \(authError \|\| !auth\.user\) redirect\("\/auth"\);/);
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
