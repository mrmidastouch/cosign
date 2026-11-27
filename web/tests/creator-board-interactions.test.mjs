import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import { creatorAcceptedApplicationAction } from "../src/lib/creator-accepted-application-action.ts";

const board = readFileSync(new URL("../src/components/board/creator-board.tsx", import.meta.url), "utf8");
const styles = readFileSync(new URL("../src/components/board/creator-board.module.css", import.meta.url), "utf8");

test("search and category changes clear the old page and use the public server query", () => {
  assert.match(board, /Review the brief, scope, and compensation before applying\./);
  assert.match(board, /list: \(query\) => listPublicCampaignCards\(publicClient, query\)/);
  assert.match(board, /function applyQuery\(nextKind: CampaignType \| undefined, nextSearch: string, nextDraftSearch = nextSearch\)/);
  assert.match(board, /generation\.current\+\+/);
  assert.match(board, /setSearch\(nextSearch\)/);
  assert.match(board, /setKind\(nextKind\)/);
  assert.match(board, /setCards\(\[\]\)/);
  assert.match(board, /setCursor\(null\)/);
  assert.match(board, /const normalized = draftSearch\.trim\(\)/);
  assert.match(board, /if \(normalized === search\) setRetry/);
  assert.match(board, /maxLength=\{80\}/);
});

test("late media responses merge into current results instead of replacing a loaded next page", () => {
  assert.match(board, /if \(!\(active && current === generation\.current\)\) return/);
  assert.match(board, /setCards\(\(previous\) => previous\.map\(\(card\) => \{[\s\S]*page\.cards\.findIndex\(\(loaded\) => loaded\.campaign_id === card\.campaign_id[\s\S]*loaded\.published_version === card\.published_version[\s\S]*\.\.\.media\[index\]/);
  assert.match(board, /if \(current !== generation\.current\) return/);
  assert.match(board, /if \(!\(current === generation\.current\)\) return/);
});

test("empty results explain the applied filters and offer one direct reset action", () => {
  assert.match(board, /No published campaigns match “\{search\}” in \{categoryLabel\[kind\]\}/);
  assert.match(board, /No published campaigns match “\{search\}”\./);
  assert.match(board, /No published \{categoryLabel\[kind\]\} campaigns yet\./);
  assert.match(board, /search && kind\s+\? <button type="button" onClick=\{clearFilters\}>Clear filters/);
  assert.match(board, /: search\s+\? <button type="button" onClick=\{clearSearch\}>Clear search/);
  assert.match(board, /: <button type="button" onClick=\{clearCampaignType\}>Show all types/);
  assert.doesNotMatch(board, /search && <button type="button" onClick=\{clearSearch\}>/);
  assert.match(board, /searchInput\.current\?\.focus\(\)/);
  assert.match(styles, /\.emptyActions \{ display: flex; flex-wrap: wrap; gap: 8px; margin-top: 11px; \}/);
});

test("initial and pagination failures keep a retry path and announce result loading", () => {
  assert.match(board, /role="status" aria-live="polite"/);
  assert.match(board, /aria-busy=\{loading\}/);
  assert.match(board, /Campaigns could not load\. Check your connection and try again\./);
  assert.match(board, /setRetry\(\(value\) => value \+ 1\)/);
  assert.match(board, /Couldn’t load more campaigns\./);
  assert.match(board, /state === "more_error" \? "Try again"/);
});

test("published results use open editorial rows instead of repeated framed cards", () => {
  assert.match(styles, /\.board :global\(\.creator-board__card\)\.campaign \{[\s\S]*?border: 0;[\s\S]*?border-bottom: 1px solid var\(--desk-soft-line\);[\s\S]*?border-radius: 0;[\s\S]*?background: transparent;[\s\S]*?box-shadow: none;/);
  assert.match(styles, /\.resultsHeading \+ \.campaign \{ border-top: 1px solid var\(--desk-soft-line\); \}/);
  assert.match(styles, /\.board :global\(\.creator-board__type--tiktok_shop\) \{ --type-ink: var\(--desk-shop-ink\); \}/);
  assert.match(styles, /\.publicDirectory :global\(\.creator-board__card-footer\)\.timing \.intakeStatus \{[\s\S]*?border: 0;[\s\S]*?border-radius: 0;[\s\S]*?background: transparent;/);
  assert.match(styles, /\.board :global\(\.creator-board__card-footer\)\.timing \.intakeStatus\.isOpen \{[\s\S]*?padding: 0;[\s\S]*?border: 0;[\s\S]*?border-radius: 0;[\s\S]*?background: transparent;/);
  assert.match(styles, /\.board :global\(\.creator-board__card-footer\)\.timing \.intakeStatus\.isOpen::before \{[\s\S]*?border-radius: 50%;[\s\S]*?background: var\(--board-open-dot\);/);
  assert.match(styles, /\.publicDirectory :global\(\.creator-board__card-footer\)\.timing \.intakeStatus\.isOpen::before \{[\s\S]*?background: #4c9b6b;/);
  assert.doesNotMatch(styles, /transform: translateY\(-2px\)/);
});

test("search and type filters share a labeled row and align with published results", () => {
  assert.match(board, /<label className=\{styles\.controlLabel\} htmlFor="board-search">Search campaigns<\/label>/);
  assert.match(board, /className=\{styles\.resultsHeading\}[\s\S]*?Published briefs[\s\S]*?className=\{styles\.resultCount\}/);
  assert.match(styles, /\.controls \{[\s\S]*?align-items: start;/);
  assert.match(styles, /\.controlLabel \{\s+display: block;/);
  assert.match(styles, /\.board :global\(\.creator-board__filters button\) \{[\s\S]*?min-height: 50px;/);
  assert.match(styles, /\.resultsHeading h2 \{[\s\S]*?font-size: clamp\(18px, 1\.5vw, 20px\);/);
  assert.match(styles, /\.resultCount \{[\s\S]*?font-size: 12px;/);
  assert.match(styles, /\.board :global\(\.creator-board__card\)\.campaign \{[\s\S]*?padding: clamp\(20px, 1\.6vw, 24px\) 0;/);
});

test("campaign rows point creators to the next relevant step", () => {
  assert.deepEqual(creatorAcceptedApplicationAction, { href: "/deals", label: "View your deals" });
  assert.match(board, /card\.creatorApplicationState === "accepted" && dealsReady\s*\? creatorAcceptedApplicationAction/);
  assert.match(board, /\{ href: campaignHref, label: "View application" \}/);
  assert.match(board, /\{ href: campaignHref, label: "View brief" \}/);
  assert.match(board, /className=\{styles\.nextStep\} href=\{applicationAction\.href\}/);
  assert.match(styles, /\.nextStep \{[\s\S]*?min-height: 40px;[\s\S]*?text-decoration: none;/);
});
