import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

const css = readFileSync(new URL("../src/app/globals.css", import.meta.url), "utf8");
const component = readFileSync(new URL("../src/components/desks/creator-wallet.tsx", import.meta.url), "utf8");
const route = readFileSync(new URL("../src/app/app/creator/office/wallet/page.tsx", import.meta.url), "utf8");

function contrastRatio(first, second) {
  const luminance = (hex) => {
    const channels = hex.match(/[a-f0-9]{2}/gi).map((value) => parseInt(value, 16) / 255);
    const [red, green, blue] = channels.map((channel) => channel <= 0.04045
      ? channel / 12.92
      : ((channel + 0.055) / 1.055) ** 2.4);
    return red * 0.2126 + green * 0.7152 + blue * 0.0722;
  };
  const [lighter, darker] = [luminance(first), luminance(second)].sort((a, b) => b - a);
  return (lighter + 0.05) / (darker + 0.05);
}

test("Creator Wallet text and focus colors retain contrast in both themes", () => {
  const focusRule = css.match(/\.creator-wallet :focus-visible\s*\{([^}]*)\}/)?.[1] ?? "";
  const focus = focusRule.match(/outline:\s*3px solid (#[0-9a-f]{6})/i)?.[1];
  assert.ok(focus, "wallet has a visible, solid focus outline");
  assert.ok(contrastRatio(focus, "#f8f7fb") >= 3, "focus outline contrasts with the light canvas");
  assert.ok(contrastRatio(focus, "#17151d") >= 3, "focus outline contrasts with the dark canvas");

  const walletRule = css.match(/\.creator-wallet\s*\{([^}]*)\}/)?.[1] ?? "";
  const walletDarkRule = css.match(/\.creator-wallet--dark\s*\{([^}]*)\}/)?.[1] ?? "";
  const walletColor = (rule, name) => rule.match(new RegExp(`--wallet-${name}:\\s*(#[0-9a-f]{6})`, "i"))?.[1];
  for (const [theme, rule, canvas] of [
    ["light", walletRule, "#f8f7fb"],
    ["dark", walletDarkRule, "#17151d"],
  ]) {
    const muted = walletColor(rule, "muted");
    assert.ok(muted, `${theme} wallet defines a muted text color`);
    assert.ok(contrastRatio(muted, canvas) >= 4.5, `${theme} wallet supporting text meets WCAG AA`);
  }

  const heroText = contrastRatio("#e6dcf8", "#6949a4");
  const heroLabel = contrastRatio("#f1eaff", "#6949a4");
  const ctaText = contrastRatio("#403361", "#e4dcf7");
  assert.ok(heroText >= 4.5, "hero supporting text meets WCAG AA at the lightest gradient stop");
  assert.ok(heroLabel >= 4.5, "hero label meets WCAG AA at the lightest gradient stop");
  assert.ok(ctaText >= 4.5, "disabled withdrawal CTA text meets WCAG AA");
  assert.match(css, /\.creator-wallet__available button:focus-visible\s*\{[^}]*outline-color:\s*#fff/i);
  assert.ok(contrastRatio("#ffffff", "#6949a4") >= 3,
    "CTA focus outline contrasts with the lightest gradient stop");
});

test("unavailable withdrawals expose a disabled control and its reason", () => {
  assert.match(component, /<button type="button" disabled aria-describedby="creator-wallet-withdrawal-reason">/);
  assert.match(component, /id="creator-wallet-withdrawal-reason"/);
  assert.match(component, /No verified balance is available to show\./);
  assert.match(component, /No transaction or withdrawal records are shown until Cosign can verify them\./);
  assert.match(component, /The minimum withdrawal is \$15 once withdrawals become available\./);
});

test("Creator Wallet stays private and requires an authenticated, completed Creator Desk", () => {
  assert.match(route, /export const dynamic = "force-dynamic";/);
  assert.match(route, /robots: \{ index: false, follow: false \}/);
  assert.match(route, /if \(!creatorDeskPreviewReady\(\)\) notFound\(\);/);
  assert.match(route, /if \(authError \|\| !auth\.user\) await redirectToSignIn\(\)/);
  assert.match(route, /if \(!resume \|\| resume\.kind !== "creator_ready"\) notFound\(\);/);
});
