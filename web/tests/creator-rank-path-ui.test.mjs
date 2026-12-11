import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const source = readFileSync(new URL("../src/components/desks/creator-rank-path.tsx", import.meta.url), "utf8");

test("the circular meter represents Credits toward the next live rank threshold", () => {
  assert.match(source, /const creditsToNextRank = currentSnapshot && nextRank[\s\S]*?nextRank\.credits_required - currentSnapshot\.credits_balance/);
  assert.match(source, /const progressRange = nextRank \? nextRank\.credits_required - progressStart : 0/);
  assert.match(source, /aria-valuemax=\{progressRange\} aria-valuenow=\{creditsInProgress\}/);
  assert.match(source, /Credits remain\. Current balance:/);
  assert.match(source, /Credits left/);
  assert.doesNotMatch(source, /progressPercent|>\s*100%\s*</i);
  assert.doesNotMatch(source, /milestones\.map\(\(milestone, index\) =>/);
});

test("the configured milestones remain readable as rank names, thresholds, and statuses", () => {
  assert.match(source, /<ol className=\{styles\.list\} aria-label="Configured rank path">/);
  assert.match(source, /currentSnapshot\.rank_path\.map\(\(rank, index\)/);
  assert.match(source, /<strong>\{rank\.display_name\}<\/strong>/);
  assert.match(source, /number\.format\(rank\.credits_required\)\} verified Credits/);
  assert.match(source, /aria-label=\{`\$\{rank\.display_name\}, \$\{number\.format\(rank\.credits_required\)\} verified Credits/);
});

test("empty configuration, server-load failure, and retry loading each have distinct states", () => {
  assert.match(source, /No rank thresholds are configured/);
  assert.match(source, /role="status" aria-live="polite"/);
  assert.match(source, /Rank progress couldn’t load/);
  assert.match(source, /Couldn’t fetch your verified balance and rank thresholds/);
  assert.match(source, /retrying \? "Loading…" : "Try again"/);
  assert.match(source, /Loading verified rank data/);
});
