import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

const css = readFileSync(new URL("../src/app/globals.css", import.meta.url), "utf8");

test("compact desktop signup keeps the policy links inside a short first viewport", () => {
  const compactDesktop = css.match(
    /@media \(min-width: 761px\) and \(max-height: 820px\) \{([\s\S]*?)\n\}/,
  )?.[1] ?? "";
  assert.match(compactDesktop,
    /\.email-auth--signup-gated \.email-auth__mark \{[^}]*margin-bottom:\s*16px/);
  assert.match(compactDesktop,
    /\.email-auth--signup-gated \.email-auth__intro \{[^}]*margin:\s*8px auto 10px/);
  assert.match(css,
    /\.email-auth__legal a \{[^}]*min-height:\s*44px/);
});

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

function declarations(rule, prefix) {
  return Object.fromEntries([...rule.matchAll(new RegExp(`--${prefix}-([\\w-]+):\\s*(#[0-9a-f]{3}(?:[0-9a-f]{3})?)`, "gi"))]
    .map(([, name, rawValue]) => [name, rawValue.length === 4
      ? `#${[...rawValue.slice(1)].map((channel) => channel + channel).join("")}`
      : rawValue.toLowerCase()]));
}

test("email auth text, fields, and controls meet contrast targets in both themes", () => {
  const lightRule = css.match(/\.email-auth\s*\{([^}]*)\}/)?.[1] ?? "";
  const darkRule = css.match(/@media \(prefers-color-scheme: dark\)\s*\{\s*\.email-auth\s*\{([^}]*)\}/)?.[1] ?? "";
  const themes = [
    ["light", declarations(lightRule, "auth")],
    ["dark", declarations(darkRule, "auth")],
  ];
  const authButtonFill = css.match(/--cosign-purple:\s*(#[0-9a-f]{6})/i)?.[1]?.toLowerCase();
  assert.ok(authButtonFill, "the auth primary color is defined");
  const lightFocus = css.match(/\.email-auth__form input:focus-visible\s*\{[^}]*outline:\s*3px solid (#[0-9a-f]{6})/i)?.[1];
  const darkFocus = css.match(/@media \(prefers-color-scheme: dark\)[\s\S]*?\.email-auth__form input:focus-visible\s*\{[^}]*outline-color:\s*(#[0-9a-f]{6})/i)?.[1];
  assert.ok(lightFocus, "email fields define a solid light-mode focus outline");
  assert.ok(darkFocus, "email fields define a contrasting dark-mode focus outline");

  for (const [theme, color] of themes) {
    const {
      canvas, surface, ink, muted, link, placeholder,
      "input-border": inputBorder, "control-border": controlBorder,
    } = color;
    for (const [name, value] of Object.entries({ canvas, surface, ink, muted, link, placeholder, inputBorder, controlBorder })) {
      assert.ok(value, `${theme} ${name} color is defined`);
    }
    for (const foreground of [ink, muted, link]) {
      assert.ok(contrastRatio(foreground, canvas) >= 4.5,
        `${theme} body and link text meets WCAG AA on the page`);
    }
    assert.ok(contrastRatio(placeholder, surface) >= 4.5,
      `${theme} placeholder text meets WCAG AA in fields`);
    assert.ok(contrastRatio(ink, surface) >= 4.5,
      `${theme} field text meets WCAG AA`);
    for (const border of [inputBorder, controlBorder]) {
      assert.ok(contrastRatio(border, surface) >= 3,
        `${theme} input and button boundaries meet the non-text contrast target`);
    }
    const focus = theme === "light" ? lightFocus : darkFocus;
    assert.ok(contrastRatio(focus, surface) >= 3,
      `${theme} keyboard focus is visible against controls`);
    assert.ok(contrastRatio("#ffffff", authButtonFill) >= 4.5,
      `${theme} primary button text meets WCAG AA`);
  }
});
