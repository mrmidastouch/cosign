import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { test } from "node:test";

const editor = await readFile(new URL(
  "../src/components/profile/profile-editor.tsx", import.meta.url,
), "utf8");
const styles = await readFile(new URL(
  "../src/components/profile/profile-editor.module.css", import.meta.url,
), "utf8");
const recovery = await readFile(new URL(
  "../src/components/profile/password-recovery-control.tsx", import.meta.url,
), "utf8");
const creatorEditor = editor.match(/export function CreatorProfileEditor[\s\S]*?\n}\n\nfunction ChoicePicker/)?.[0] ?? "";

test("Creator editor states public fields and account verification separately", () => {
  assert.match(creatorEditor, /role="group" aria-label="Public profile and verification"/);
  assert.match(creatorEditor, /<strong>Public profile<\/strong>\s*<p>Your saved details appear to Brands\.<\/p>/);
  assert.match(creatorEditor, /<strong>Verified accounts<\/strong>\s*<p>Only active, verified accounts appear publicly\.<\/p>/);
  assert.match(creatorEditor, /href="\/app\/creator\/profile\/accounts">\s*Connected accounts/);
  assert.doesNotMatch(creatorEditor, /verification status: verified/i);
});

test("Creator save state makes pending edits and the saved public profile clear", () => {
  assert.match(creatorEditor, /text: current\.profile_revision > confirmedRevision\s*\? "Save confirmed\. A newer profile edit is shown\." : "Your profile is up to date\."/);
  assert.match(creatorEditor, /nextLabel="View saved public profile"/);
  assert.match(creatorEditor, /copyProfileHref=\{savedFields\.handle\.trim\(\)[\s\S]*?: undefined\}/);
  assert.match(editor, /!feedback && dirty && phase === "ready" && <p className=\{layout\.unsaved\}>Unsaved changes/);
  assert.match(editor, /nextHref && phase === "ready" && !dirty && !avatarUploading/);
});

test("Creator can copy the saved public URL with a manual-copy fallback", () => {
  assert.match(editor, /<CopyProfileLink href=\{copyProfileHref\}\/>/);
  assert.match(editor, /new URL\(href, window\.location\.origin\)\.href/);
  assert.match(editor, /await navigator\.clipboard\.writeText\(url\)/);
  assert.match(editor, /setMessage\("Profile link copied\."\)/);
  assert.match(editor, /setMessage\("Copy is unavailable here\. Select the link to copy it\."\)/);
  assert.match(editor, /aria-label="Public profile link" readOnly value=\{manualUrl\}/);
  assert.match(editor, /inputRef\.current\.select\(\)/);
  assert.match(styles, /\.publicActions \{[\s\S]*?grid-column: 1;/);
  assert.match(styles, /\.profileShareInput:focus-visible/);
});

test("avatar uploads expose progress and ignore results for an old or unmounted profile", () => {
  const upload = editor.match(/async function uploadPending\(\) \{([\s\S]*?)\n  \}/)?.[1] ?? "";
  assert.match(editor, /role="img"\s+aria-label=\{path \? "Current profile image" : "No profile image selected"\}/);
  assert.match(editor, /role=\{uploading \? "status" : undefined\}[\s\S]*?Uploading image…/);
  assert.match(upload, /const requestScope = uploadScope/);
  assert.match(upload, /!mountedRef\.current \|\| uploadScopeRef\.current !== requestScope/);
  assert.match(upload, /onUploadingChange\(true\)/);
  assert.match(upload, /onUploadingChange\(false\)/);
  assert.match(editor, /pendingRef\.current = null;\s+setUploading\(false\);\s+setError\(null\);\s+onUploadingChange\(false\)/);
});

test("profile save waits for an avatar upload and announces busy state", () => {
  assert.equal((editor.match(/aria-busy=\{phase === "saving" \|\| avatarUploading\}/g) ?? []).length, 3);
  assert.equal((editor.match(/if \(avatarUploading\) return;/g) ?? []).length, 2);
  assert.match(editor, /disabled=\{avatarUploading \|\| phase === "saving" \|\| phase === "conflict"/);
  assert.match(editor, /phase === "saving" \? "Saving…" : avatarUploading \? "Uploading image…"/);
  assert.match(styles, /\.saveArea :global\(\.profile-editor__save\[aria-busy="true"\]\) \{ cursor: progress; \}/);
});

test("reloading a conflicting profile asks before discarding edited details", () => {
  assert.match(editor, /window\.confirm\("Reload the latest profile\? Unsaved changes will be lost\."\)/);
  assert.match(editor, /\(phase === "conflict" \|\| phase === "readback"\) && <button type="button" className="profile-editor__secondary"/);
  assert.match(editor, /if \(phase === "readback" \|\| !dirty \|\| window\.confirm/);
});

test("profile form remains single-column on narrow screens", () => {
  assert.match(styles, /@media \(max-width: 460px\)[\s\S]*?\.saveArea \{ grid-template-columns: minmax\(0, 1fr\);/);
  assert.match(styles, /@media \(max-width: 600px\)[\s\S]*?\.main > \.visibilitySummary \{ grid-template-columns: minmax\(0, 1fr\);/);
  assert.match(styles, /\.visibilityLink:focus-visible \{/);
});

test("profile save controls stay after editable sections instead of covering them", () => {
  assert.match(styles, /\.saveArea\s*\{[^}]*grid-column:\s*1\s*\/\s*-1;[^}]*position:\s*static;/);
  assert.doesNotMatch(styles, /\.saveArea\s*\{[^}]*position:\s*sticky;/);
});

test("disabled password recovery gives a useful contact path without exposing setup jargon", () => {
  assert.match(recovery, /Need help signing in\? <a href="mailto:support@join-cosign\.com">Email support<\/a>\./);
  assert.doesNotMatch(recovery, /email callbacks are configured/i);
});
