import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

const css = readFileSync(new URL("../src/app/globals.css", import.meta.url), "utf8");

test("reduced-motion preference suppresses motion across all UI and scrolling", () => {
  const block = css.match(/@media\s*\(prefers-reduced-motion:\s*reduce\)\s*\{([\s\S]*?)\n\}/)?.[1] ?? "";

  assert.match(block, /\*,\s*\*::before,\s*\*::after\s*\{/,
    "the preference covers every element and its pseudo-elements");
  assert.match(block, /animation-delay:\s*0ms\s*!important/i,
    "decorative animation delays do not continue after a user requests reduced motion");
  assert.match(block, /animation-duration:\s*0\.01ms\s*!important/i);
  assert.match(block, /animation-iteration-count:\s*1\s*!important/i,
    "infinite animations are reduced to one imperceptible iteration");
  assert.match(block, /transition-duration:\s*0\.01ms\s*!important/i,
    "controls and progress indicators update without animated movement");
  assert.match(block, /scroll-behavior:\s*auto\s*!important/i,
    "smooth scrolling is disabled for pages and nested scroll regions");
});
