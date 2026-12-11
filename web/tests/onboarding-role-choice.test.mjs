import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

const component = readFileSync(new URL("../src/components/onboarding/role-choice.tsx", import.meta.url), "utf8");
const styles = readFileSync(new URL("../src/components/onboarding/role-choice.module.css", import.meta.url), "utf8");

test("role selection stays concise, native, and gated by an explicit choice", () => {
  assert.match(component, /<fieldset className=\{styles\.fieldset\} disabled=\{busy\}>/);
  assert.match(component, /<legend className=\{styles\.srOnly\}>Choose an account type<\/legend>/);
  assert.match(component, /type="radio"/);
  assert.match(component, /name="signup-role"/);
  assert.match(component, /required/);
  assert.match(component, /checked=\{isSelected\}/);
  assert.match(component, /disabled=\{!selected \|\| busy\}/);
  assert.match(component, /Continue as \$\{selected === "creator" \? "Creator" : "Brand"\}/);
  assert.match(component, /src="\/cosign-wordmark-aligned\.png"/);
  assert.match(component, /Find campaigns and manage your deals\./);
  assert.match(component, /Find creators and run campaigns\./);
  assert.equal((component.match(/<h1\b/g) ?? []).length, 1);
  assert.doesNotMatch(component, /Account setup|Choose the space you want to set up first\./);
  assert.doesNotMatch(component, /One shared workspace|Creators and brands work together here/);
});

test("role choices keep a clear selected state and compact responsive layout", () => {
  assert.match(styles, /\.roleArtwork\s*\{[\s\S]*?padding: 7px;[\s\S]*?border: 1px solid color-mix\(in srgb, var\(--accent\) 24%, var\(--border\)\);[\s\S]*?border-radius: 16px;[\s\S]*?background: color-mix\(in srgb, #d8caff 18%, transparent\);[\s\S]*?box-shadow: inset 0 0 0 1px rgba\(255, 255, 255, 0\.46\);/);
  assert.doesNotMatch(styles, /\.roleArtwork\s*\{[^}]*drop-shadow/s);
  assert.match(styles, /@media \(max-width: 700px\)[\s\S]*?\.roleArtwork \{ width: 100%; \}/);
  assert.match(styles, /\.optionSelected\s*\{[\s\S]*?inset 0 3px 0 var\(--accent\)/);
  assert.match(styles, /\.optionSelected \.selectionMark::after \{ background: var\(--accent\); \}/);
  assert.match(styles, /\.option:focus-within\s*\{[\s\S]*?outline: 3px solid var\(--focus\)/);
  assert.match(styles, /@media \(max-width: 700px\)[\s\S]*?\.options \{ grid-template-columns: 1fr; border-radius: 21px; \}/);
  assert.match(styles, /\.topbar \{[\s\S]*?margin-bottom: clamp\(24px, 4vh, 38px\);/);
  assert.match(styles, /\.title\s*\{[\s\S]*?margin: 0 0 clamp\(20px, 2\.8vw, 28px\)/);
  assert.match(styles, /min-height: 248px/);
  assert.match(styles, /min-height: 112px/);
  assert.match(styles, /prefers-reduced-motion: reduce/);
});
