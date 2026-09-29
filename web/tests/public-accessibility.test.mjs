import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

const css = readFileSync(new URL("../src/app/globals.css", import.meta.url), "utf8");
const publicNavigationRule = css.match(/\.site-nav a, \.site-footer nav a\s*\{([^}]*)\}/)?.[1] ?? "";

function luminance(hex) {
  const channels = hex.slice(1).match(/../g).map((part) => parseInt(part, 16) / 255);
  const linear = channels.map((channel) => channel <= 0.04045
    ? channel / 12.92
    : ((channel + 0.055) / 1.055) ** 2.4);
  return linear[0] * 0.2126 + linear[1] * 0.7152 + linear[2] * 0.0722;
}

test("public skip link stays readable and does not cover the wordmark when focused", () => {
  const baseRule = css.match(/\.skip-link\s*\{([^}]*)\}/)?.[1] ?? "";
  const focusRule = css.match(
    /body:has\(\.site-header\)\s+\.skip-link:focus\s*\{([^}]*)\}/,
  )?.[1] ?? "";

  assert.match(baseRule, /min-height:\s*44px/);
  assert.match(publicNavigationRule, /min-height:\s*44px/);
  assert.match(publicNavigationRule, /min-width:\s*44px/,
    "public navigation links have a 44px minimum target width");
  assert.match(baseRule, /background:\s*#17151c/i,
    "the shared skip link uses a fixed dark surface instead of a theme-dependent ink color");
  assert.match(baseRule, /color:\s*#fff/i);
  assert.match(focusRule, /position:\s*relative/,
    "the focused public skip link participates in layout instead of covering the header");
  assert.match(focusRule, /background:\s*#17151c/i);
  assert.match(focusRule, /color:\s*#fff/i);

  const [lighter, darker] = [luminance("#ffffff"), luminance("#17151c")]
    .sort((a, b) => b - a);
  assert.ok((lighter + 0.05) / (darker + 0.05) >= 4.5,
    "focused skip-link text meets WCAG AA contrast in both system themes");
});
