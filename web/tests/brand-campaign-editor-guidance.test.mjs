import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { test } from "node:test";

const editor = await readFile(new URL(
  "../src/components/brand/brand-campaign-editor.tsx", import.meta.url,
), "utf8");
const styles = await readFile(new URL(
  "../src/components/brand/brand-campaign-editor.module.css", import.meta.url,
), "utf8");

test("the editor card points to the next incomplete field or publication review", () => {
  const summary = editor.match(/aria-label="Publication readiness">([\s\S]*?)<\/section>/)?.[1] ?? "";
  assert.match(summary, /!pausedCampaign && !staleVersion && incompletePublicationChecks\[0\] && <a\s+href=\{`#\$\{incompletePublicationChecks\[0\]\.target\}`\}/);
  assert.match(summary, /className=\{styles\.publicationReviewButton\}[\s\S]*?onClick=\{openPublicationReview\}/);
  assert.match(editor, /const canPublish = publicationActionAvailable &&\s+!dirty && !staleVersion && incompletePublicationChecks\.length === 0/);
  assert.match(editor, /function openPublicationReview\(\)[\s\S]*?setConfirmPublish\(true\)[\s\S]*?getElementById\("campaign-publish-confirm"\)/);
  assert.match(styles, /\.publicationSummaryCopy a\s*\{[^}]*min-height: 44px/);
});

test("deliverables navigation starts at the overview and incomplete item titles are explicit", () => {
  const deliverablesGroup = editor.match(/<div id="campaign-deliverables" className=\{styles\.editorGroup\}>[\s\S]*?<\/div>\s*<div id="campaign-creator-requirements"/)?.[0] ?? "";
  assert.match(editor, /<a href="#campaign-deliverables">Deliverables<\/a>/);
  assert.match(deliverablesGroup, /area\("deliverablesSummary", "Deliverables overview"/);
  assert.match(deliverablesGroup, /<section className="campaign-editor__deliverables"/);
  assert.match(editor, /label: "Checklist item titles",\s+complete: form\.deliverableItems\.every/);
  assert.match(editor, /Required before saving this item\./);
  assert.match(editor, /required pattern="\.\*\\S\.\*"/);
});
