import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import test from "node:test";
import {
  metaAdsBudgetAmountIssue, metaAdsBudgetCurrencyIssue,
} from "../src/lib/campaign-draft-form.ts";

const editor = await readFile(new URL(
  "../src/components/brand/brand-campaign-editor.tsx", import.meta.url,
), "utf8");

test("Meta Ads readiness accepts an optional budget only with a supported ISO currency", () => {
  assert.equal(metaAdsBudgetCurrencyIssue(" usd "), null);
  assert.equal(metaAdsBudgetAmountIssue("", "USD"), null);
  assert.equal(metaAdsBudgetAmountIssue("1200.50", "USD"), null);
  assert.match(metaAdsBudgetCurrencyIssue("ZZZ"), /supported ISO/);
  assert.match(metaAdsBudgetCurrencyIssue(""), /supported ISO/);
  assert.equal(metaAdsBudgetAmountIssue("10.00", "ZZZ"), null,
    "currency readiness reports the invalid currency independently");
});

test("Meta Ads budget readiness checks precision, nonnegative amount, and safe storage range", () => {
  assert.match(metaAdsBudgetAmountIssue("1200.50", "JPY"), /0 decimal places/);
  assert.match(metaAdsBudgetAmountIssue("-10", "USD"), /decimal places/);
  assert.match(metaAdsBudgetAmountIssue("999999999999999999999999999999", "USD"), /too large/);
  assert.equal(metaAdsBudgetAmountIssue("12.345", "KWD"), null);
});

test("saved Meta Ads budget rules are publication checks and field-linked feedback", () => {
  const metaChecks = editor.match(/case "meta_ads":\s*checks\.push\(([\s\S]*?)\n\s*\);/)?.[1] ?? "";
  assert.match(metaChecks, /metaAdsBudgetCurrencyIssue\(form\.adBudgetCurrencyCode\)/);
  assert.match(metaChecks, /metaAdsBudgetAmountIssue\(\s*form\.plannedAdBudget, form\.adBudgetCurrencyCode/);
  assert.match(metaChecks, /target: "campaign-ad-budget-currency"/);
  assert.match(metaChecks, /target: "campaign-planned-ad-budget"/);
  assert.match(editor, /const incompletePublicationChecks = publicationChecks\(form\)\.filter\(\(\{ complete \}\) => !complete\)/);
  const publishGuard = editor.match(/const canPublish = ([^;]+);/)?.[1] ?? "";
  assert.match(publishGuard, /!dirty\s*&&\s*!staleVersion\s*&&\s*incompletePublicationChecks\.length === 0/,
    "new publication requires a current saved draft with every publication check complete");
  assert.match(editor, /\(!retry && !canPublish\)/);
  assert.match(editor, /id="campaign-planned-ad-budget"[^>]*aria-invalid=\{adBudgetAmountIssue \? true : undefined\}/);
  assert.match(editor, /aria-describedby=\{adBudgetAmountIssue \? "campaign-meta-ad-budget-amount-error" : undefined\}/);
  assert.match(editor, /id="campaign-ad-budget-currency" aria-invalid=\{adBudgetCurrencyIssue \? true : undefined\}/);
  assert.match(editor, /aria-describedby=\{adBudgetCurrencyIssue \? "campaign-meta-ad-budget-currency-error" : undefined\}/);
  assert.match(editor, /className=\{styles\.metaBudgetError\} role="status" aria-live="polite"/);
});

test("publication API rejection for a missing Meta Ads goal gives a direct repair step", () => {
  const errors = editor.match(/function publicationErrorMessage\(cause: unknown\): string \{([\s\S]*?)\n\}/)?.[1] ?? "";
  assert.match(errors, /case "meta_campaign_goal_missing":\s*return "Add a campaign goal in the overview, save the draft, and publish again\."/);
});
