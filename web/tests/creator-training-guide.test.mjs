import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

const component = readFileSync(new URL("../src/components/desks/creator-training-locked.tsx", import.meta.url), "utf8");
const route = readFileSync(new URL("../src/app/app/creator/training/page.tsx", import.meta.url), "utf8");
const navigation = readFileSync(new URL("../src/lib/role-navigation.ts", import.meta.url), "utf8");
const deskNavigation = readFileSync(new URL("../src/components/desks/desk-navigation.tsx", import.meta.url), "utf8");
const creatorOffice = readFileSync(new URL("../src/components/desks/creator-office.tsx", import.meta.url), "utf8");
const styles = readFileSync(new URL("../src/components/desks/creator-training-locked.module.css", import.meta.url), "utf8");

test("Creator Training remains locked while the video program is being planned", () => {
  assert.match(component, /<main[^>]*aria-labelledby="creator-training-title"[\s\S]*?<h1 id="creator-training-title">Training<\/h1>/);
  assert.match(component, /Video lessons and quizzes are being planned\. Training is locked for now\./);
  assert.match(deskNavigation, /locked: role === "creator" && label === "Training"/);
  assert.match(deskNavigation, /aria-label="Training, locked for now\. Open for details\."/);
  assert.match(deskNavigation, /title="Video lessons and quizzes are being planned"/);
  assert.match(creatorOffice, /creator-office__training-locked/);
  assert.doesNotMatch(creatorOffice, /<Link href="\/app\/creator\/training"/);
  assert.doesNotMatch(component, /Review the campaign|Apply to the campaign|Confirm the agreement|Submit your work/);
  assert.doesNotMatch(component, /<video|lesson catalogue|published lessons/i);
});

test("Training route keeps the normal Creator authentication and setup gates", () => {
  assert.match(route, /Community: creatorCommunityPreviewReady\(\), Deals: creatorDealsPreviewReady\(\),/);
  assert.match(navigation, /creator: \["Desk", "Board", "Community", "Deals", "Training", "Office"\]/);
  assert.match(route, /if \(error \|\| !data\.user\) await redirectToSignIn\(\)/);
  assert.match(route, /resume\.kind !== "creator_ready"\) notFound\(\)/);
});

test("locked Training page retains light, dark, and device appearance", () => {
  assert.match(styles, /creator-training-shell--dark/);
  assert.match(styles, /prefers-color-scheme: dark/);
  assert.match(styles, /a:focus-visible/);
  assert.doesNotMatch(component, /creator-training__steps|creator-training__orb|creator-training__tracks/);
});
