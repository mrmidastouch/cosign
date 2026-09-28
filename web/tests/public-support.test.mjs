import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

const support = readFileSync(new URL("../src/app/support/page.tsx", import.meta.url), "utf8");
const contact = readFileSync(new URL("../src/app/contact/page.tsx", import.meta.url), "utf8");
const css = readFileSync(new URL("../src/app/globals.css", import.meta.url), "utf8");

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

test("public support opens the founder-selected Discord with clear privacy boundaries", () => {
  assert.match(support, /href="https:\/\/discord\.gg\/GXcPAjk84h"/);
  assert.match(support, /target="_blank"\s+rel="noopener noreferrer"/);
  assert.match(support, /public community space, not a private account-support inbox/i);
  assert.match(support, /Don’t post passwords, payment details, private messages, or confidential campaign information/i);
  assert.doesNotMatch(support, /staffed support|response time/i);
  assert.match(contact, /redirect\("\/support"\)/);
});

test("support primary action keeps readable contrast in explicit and device dark mode", () => {
  const light = css.match(/\.support-center, \.staff-support\s*\{([^}]*)\}/)?.[1] ?? "";
  const explicitDark = css.match(/\.support-center--dark, \.staff-support--dark\s*\{([^}]*)\}/)?.[1] ?? "";
  const deviceDark = css.match(
    /@media \(prefers-color-scheme: dark\)\s*\{\s*\.support-center--system, \.staff-support--system\s*\{([^}]*)\}/,
  )?.[1] ?? "";
  const primary = css.match(/\.support-primary\s*\{([^}]*)\}/)?.[1] ?? "";

  assert.match(support, /className="support-center support-center--system"/);
  assert.match(light, /--support-primary-bg:\s*#725ddf/i);
  assert.match(light, /--support-primary-ink:\s*#fff/i);
  assert.match(explicitDark, /--support-primary-bg:\s*#c8b9ff/i);
  assert.match(explicitDark, /--support-primary-ink:\s*#17151d/i);
  assert.match(deviceDark, /--support-primary-bg:\s*#c8b9ff/i);
  assert.match(deviceDark, /--support-primary-ink:\s*#17151d/i);
  assert.match(primary, /background:\s*var\(--support-primary-bg\)/);
  assert.match(primary, /color:\s*var\(--support-primary-ink\)/);
  assert.ok(contrastRatio("#ffffff", "#725ddf") >= 4.5, "light CTA text meets WCAG AA");
  assert.ok(contrastRatio("#17151d", "#c8b9ff") >= 4.5, "dark CTA text meets WCAG AA");
});
