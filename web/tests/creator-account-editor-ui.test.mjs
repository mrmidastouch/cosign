import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { test } from "node:test";

const editor = await readFile(new URL(
  "../src/components/profile/creator-accounts-editor.tsx", import.meta.url,
), "utf8");
const accountRow = editor.match(/function AccountRow\([\s\S]*?(?=\nexport function CreatorAccountsEditor)/)?.[0] ?? "";

test("account rows separate provider connection state from ownership verification", () => {
  for (const [state, label] of [
    ["authorization_pending", "Authorization pending"],
    ["connected", "Connected"],
    ["sync_pending", "Sync pending"],
    ["healthy", "Connected and synced"],
    ["permission_limited", "Limited provider permissions"],
    ["disconnected", "Disconnected"],
    ["revoked", "Provider access revoked"],
    ["provider_unavailable", "Provider unavailable"],
  ]) {
    assert.match(editor, new RegExp(`case "${state}": return "${label}"`));
  }
  assert.match(accountRow, /Ownership verified/);
  assert.match(accountRow, /Ownership not verified/);
  assert.match(editor, /Not shown publicly while authorization is pending/);
  assert.match(editor, /Not shown publicly while the account is disconnected or access is revoked\./);
  assert.match(accountRow, /aria-describedby=\{availability/);
});

test("only active verified accounts can be featured or counted as public", () => {
  assert.match(editor, /function featuredIds\(connections: CreatorSocialAccount\[\]\): string\[\] \{\s*return connections\.filter\(\(account\) => account\.is_featured && canFeatureCreatorAccount\(account\)\)/);
  assert.match(editor, /const verifiedCount = snapshot\.connections\.filter\(canFeatureCreatorAccount\)\.length/);
  assert.match(editor, /\{featuredCount\} of \{verifiedCount\} active, verified accounts shown\./);
  assert.match(accountRow, /disabled=\{disabled \|\| \(!selected && !eligible\)\}/);
  assert.match(accountRow, /selected \? "Shown on public profile" : "Show on public profile"/);
  assert.match(editor, /Continue with TikTok/);
  assert.match(editor, /TikTok linking is unavailable until provider access and the secure connection service are configured\./);
  assert.match(editor, /account\.provider_display_name[\s\S]*?display name/);
  assert.match(editor, /parseTikTokDisconnectResponse\(data, connectionID\)/);
});

test("account handles stay plain text and are not presented as performance data", () => {
  assert.match(accountRow, /Account identity:/);
  assert.match(accountRow, /provider_display_name[\s\S]*?display name/);
  assert.doesNotMatch(accountRow, /<a(?:\s|>)[\s\S]*?display_handle/);
  assert.doesNotMatch(accountRow, /followers|impressions|reach|engagement/i);
});

test("save and reload failures retain clear, keyboard-accessible recovery", () => {
  assert.match(editor, /role=\{feedback\.kind === "error" \? "alert" : "status"\}/);
  assert.match(editor, /pendingRef\.current \? "Retry same save" : "Save featured accounts"/);
  assert.match(editor, /error\.operation === "conflict"[\s\S]*?setConflict\(true\)/);
  assert.match(editor, /Reload latest settings/);
  assert.match(editor, /Account settings could not reload\. Try again\./);
  assert.match(editor, /disabled=\{busy \|\| conflict \|\| pendingRef\.current !== null \|\| !currentOwner\}/);
  assert.match(editor, /type="button" className="profile-editor__secondary" disabled=\{busy\}/);
});
