import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

const css = readFileSync(new URL("../src/app/globals.css", import.meta.url), "utf8");
const demo = readFileSync(new URL("../src/components/demo/product-demo.tsx", import.meta.url), "utf8");

function tokens(rule) {
  return Object.fromEntries([...rule.matchAll(/--demo-([\w-]+):\s*(#[0-9a-f]{3}(?:[0-9a-f]{3})?)/gi)]
    .map(([, name, rawValue]) => [name, rawValue.length === 4
      ? `#${[...rawValue.slice(1)].map((channel) => channel + channel).join("")}`
      : rawValue.toLowerCase()]));
}

function luminance(hex) {
  const linear = hex.slice(1).match(/../g).map((part) => parseInt(part, 16) / 255)
    .map((channel) => channel <= 0.04045
      ? channel / 12.92
      : ((channel + 0.055) / 1.055) ** 2.4);
  return linear[0] * 0.2126 + linear[1] * 0.7152 + linear[2] * 0.0722;
}

function contrastRatio(first, second) {
  const [lighter, darker] = [luminance(first), luminance(second)].sort((a, b) => b - a);
  return (lighter + 0.05) / (darker + 0.05);
}

test("product demo text and workspace controls meet contrast targets in light and dark mode", () => {
  const lightRule = css.match(/\.product-demo\s*\{([^}]*)\}/)?.[1] ?? "";
  const darkRule = css.match(/@media \(prefers-color-scheme: dark\)\s*\{\s*\.product-demo\s*\{([^}]*)\}/)?.[1] ?? "";
  const rootFocus = css.match(/--lilac:\s*(#[0-9a-f]{6})/i)?.[1]?.toLowerCase();
  assert.ok(rootFocus, "global link focus color is defined");

  for (const [theme, color] of [["light", tokens(lightRule)], ["dark", tokens(darkRule)]]) {
    const { canvas, surface, ink, muted, accent, tint, "control-border": controlBorder } = color;
    for (const [name, value] of Object.entries({ canvas, surface, ink, muted, accent, tint, controlBorder })) {
      assert.ok(value, `${theme} demo ${name} color is defined`);
    }
    for (const foreground of [ink, muted, accent]) {
      for (const background of [canvas, surface, tint]) {
        assert.ok(contrastRatio(foreground, background) >= 4.5,
          `${theme} demo text ${foreground} on ${background} meets WCAG AA`);
      }
    }
    assert.ok(contrastRatio(controlBorder, tint) >= 3,
      `${theme} workspace selector boundary meets non-text contrast`);
    assert.ok(contrastRatio(rootFocus, canvas) >= 3,
      `${theme} keyboard focus remains visible on the page`);
  }
});

test("dark product demo colors the full viewport safe area", () => {
  assert.match(css,
    /@media \(prefers-color-scheme: dark\)\s*\{\s*\.product-demo\s*\{[^}]*\}\s*body:has\(\.product-demo\)\s*\{\s*background-color:\s*#0e0d12;/,
    "the browser safe area around the dark workspace does not expose the light page background");
});

test("Creator and Brand demo Desks both link to privacy-conscious Discord support", () => {
  assert.match(demo, /\{destination === "Desk" && <DiscordSupportCard \/>\}/,
    "both workspace variants render the same support card on Desk");
  assert.match(demo, /href="https:\/\/discord\.gg\/GXcPAjk84h"/,
    "the preview uses the founder-provided Discord destination");
  assert.match(demo, /Keep passwords, payment details, and private campaign information out of public channels\./,
    "the card warns users against posting private information in public channels");
});

test("workspace navigation focuses its new heading without announcing the entire preview twice", () => {
  assert.match(demo, /titleRef\.current\?\.focus\(\{\s*preventScroll:\s*true\s*\}\)/,
    "destination changes move keyboard and screen-reader focus to the new page heading");
  assert.match(demo, /<h1 id="product-demo-title" ref=\{titleRef\} tabIndex=\{-1\}>/,
    "the page heading can receive programmatic focus");
  assert.doesNotMatch(demo, /aria-live=/,
    "a second live announcement does not read the entire replacement page after heading focus");
});
