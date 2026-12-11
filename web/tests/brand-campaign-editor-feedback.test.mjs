import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import path from "node:path";
import { fileURLToPath } from "node:url";

const repoRoot = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "../..");
const editor = readFileSync(path.join(repoRoot,
  "web/src/components/brand/brand-campaign-editor.tsx"), "utf8");

test("unexpected campaign editor failures use concise recovery copy", () => {
  assert.match(editor, /return "Couldn’t save these changes\. They’re still on this page; try again\.";/);
  assert.match(editor, /return "Couldn’t publish this version\. The saved draft is unchanged; try again\.";/);
  assert.doesNotMatch(editor, /return cause\.message/);
});

test("repeated deliverable actions identify which item they affect", () => {
  assert.match(editor, /aria-label=\{`Move item \$\{index \+ 1\} up`\}/);
  assert.match(editor, /aria-label=\{`Move item \$\{index \+ 1\} down`\}/);
  assert.match(editor, /aria-label=\{`Remove item \$\{index \+ 1\}`\}/);
});

test("a two-account selection mismatch is visible and explained beside the checkboxes", () => {
  assert.match(editor, /aria-describedby=\{incompatibleAccountPlatforms\.length > 0\s+\? "campaign-two-account-warning"/);
  assert.match(editor, /id="campaign-two-account-warning"[\s\S]*?Uncheck/);
  assert.match(editor, /multiAccountPlatformOptions\(form\)\.map/);
});

test("local validation is shown directly before a versioned save attempt", () => {
  const send = editor.match(/async function send\(retry: boolean\) \{([\s\S]*?)\n  \}/)?.[1] ?? "";
  assert.match(send, /const payload = saveInputFromForm\(snapshot\.campaign\.id,[\s\S]*?submit = \(\) => saveSession\.save\(\{ form, payload \}, payload\.requestId\);/);
  assert.match(send, /catch \(cause\) \{\s*setError\(cause instanceof Error\s*\? cause\.message[^;]*;\s*return;/);
  assert.ok(send.indexOf("saveInputFromForm") < send.indexOf("setBusy(true)"));
  assert.ok(send.indexOf("setBusy(true)") < send.indexOf("await submit()"));
  assert.match(editor, /\{error && <div className=\{`\$\{styles\.topFeedback\} \$\{styles\.topFeedbackError\}`\} role="alert"/);
});
