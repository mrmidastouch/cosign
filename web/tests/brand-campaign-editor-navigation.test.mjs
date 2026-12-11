import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { test } from "node:test";

const editor = await readFile(new URL(
  "../src/components/brand/brand-campaign-editor.tsx", import.meta.url,
), "utf8");
const styles = await readFile(new URL(
  "../src/components/brand/brand-campaign-editor.module.css", import.meta.url,
), "utf8");

test("published campaign editor links to the workspace-scoped follow-up for each visibility", () => {
  assert.match(editor, /publishedVersion !== null && !publishMessage[\s\S]*?<div className=\{styles\.publishedActions\}>/);
  assert.match(editor, /const publishedActionHref = inviteOnly[\s\S]*?`\/brand\/creators\?workspace=\$\{encodeURIComponent\(workspaceId\)\}`[\s\S]*?`\/brand\/campaigns\/\$\{encodeURIComponent\(snapshot\.campaign\.id\)\}\/applicants\?workspace=\$\{encodeURIComponent\(workspaceId\)\}`/);
  assert.match(editor, /const publishedActionLabel = inviteOnly \? "Find Creators" : "View applicants"/);
  assert.match(styles, /\.applicantLink\s*\{[\s\S]*?min-height: 42px[\s\S]*?text-decoration: none/);
});

test("publication success offers the matching next action and clears stale success on edits", () => {
  const feedback = editor.match(/function clearEditFeedback\(\) \{([\s\S]*?)\n  \}/)?.[1] ?? "";
  assert.match(feedback, /setPublishMessage\(null\)/);
  const success = editor.match(/\{publishMessage && <div className=\{`campaign-editor__notice \$\{styles\.publishSuccess\}`\} role="status">([\s\S]*?)<\/div>\}/)?.[1] ?? "";
  assert.match(success, /publishMessage/);
  assert.match(success, /href=\{publishedActionHref\}>\s*\{publishedActionLabel\}/);
  assert.match(styles, /\.publishSuccess\s*\{[\s\S]*?justify-content: space-between/);
});
