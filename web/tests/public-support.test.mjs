import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

const support = readFileSync(new URL("../src/app/support/page.tsx", import.meta.url), "utf8");
const contact = readFileSync(new URL("../src/app/contact/page.tsx", import.meta.url), "utf8");
const css = readFileSync(new URL("../src/app/support/page.module.css", import.meta.url), "utf8");
const globals = readFileSync(new URL("../src/app/globals.css", import.meta.url), "utf8");

function luminance(hex) {
  const channels = hex.slice(1).match(/../g).map((part) => parseInt(part, 16) / 255);
  const linear = channels.map((channel) => channel <= 0.04045
    ? channel / 12.92
    : ((channel + 0.055) / 1.055) ** 2.4);
  return linear[0] * 0.2126 + linear[1] * 0.7152 + linear[2] * 0.0722;
}

function contrastRatio(first, second) {
  const [lighter, darker] = [luminance(first), luminance(second)].sort((a, b) => b - a);
  return (lighter + 0.05) / (darker + 0.05);
}

test("public support opens the selected Discord with clear privacy boundaries", () => {
  assert.match(support, /href="https:\/\/discord\.gg\/GXcPAjk84h"/);
  assert.match(support, /target="_blank"\s+rel="noopener noreferrer"/);
  assert.match(support, /Discord posts are public/i);
  assert.match(support, /mailto:support@join-cosign\.com/);
  assert.match(support, /For account questions, email Cosign Support directly/i);
  assert.match(support.replace(/\s+/g, " "), /Never include passwords, payment details, private messages, or campaign details/i);
  assert.doesNotMatch(support, /staffed support|response time/i);
  assert.match(contact, /redirect\("\/support"\)/);
});

test("support primary action matches the shared dark public palette", () => {
  const site = css.match(/\.site\s*\{([^}]*)\}/)?.[1] ?? "";
  const primary = css.match(/\.discord\s*\{([^}]*)\}/)?.[1] ?? "";

  assert.match(site, /--page-bg:\s*var\(--cosign-public-canvas\)/);
  assert.match(site, /--page-ink:\s*var\(--cosign-public-ink\)/);
  assert.match(site, /--page-accent:\s*var\(--cosign-public-accent\)/);
  assert.match(site, /--page-accent-strong:\s*var\(--cosign-public-accent-strong\)/);
  assert.match(primary, /background:\s*var\(--page-accent\)/);
  assert.match(css, /\.discord:focus-visible\s*\{[^}]*background:\s*var\(--page-accent-strong\)/);
  const foreground = primary.match(/color:\s*(#[\da-f]{6})/i)?.[1];
  for (const name of ["cosign-public-accent", "cosign-public-accent-strong"]) {
    const fill = globals.match(new RegExp(`--${name}:\\s*(#[\\da-f]{6});`, "i"))?.[1];
    assert.ok(foreground && fill && contrastRatio(foreground, fill) >= 4.5,
      `CTA text meets WCAG AA against ${name}`);
  }
});
