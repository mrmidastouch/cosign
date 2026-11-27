import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

const css = readFileSync(new URL("../src/app/globals.css", import.meta.url), "utf8");
const component = readFileSync(new URL("../src/components/desks/creator-wallet.tsx", import.meta.url), "utf8");
const activity = readFileSync(new URL("../src/components/desks/creator-wallet-activity.tsx", import.meta.url), "utf8");
const moduleCss = readFileSync(new URL("../src/components/desks/creator-wallet.module.css", import.meta.url), "utf8");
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
  assert.ok(heroText >= 4.5, "hero supporting text meets WCAG AA at the lightest gradient stop");
  assert.ok(heroLabel >= 4.5, "hero label meets WCAG AA at the lightest gradient stop");
  assert.match(moduleCss, /\.shell :is\(\.refreshButton, \.loadMore, \.recordLink, \.errorState button\):focus-visible\s*\{[^}]*outline: 3px solid/i);
});

test("Creator Wallet distinguishes owned ledger balances, historical payouts, and private obligations", () => {
  assert.match(component, /listCreatorDealPage\(client, \{ before, limit: 20 \}\)/);
  assert.match(component, /getDealPaymentPreflight\(client, deal\.deal_id\)/);
  assert.match(component, /payment\.obligation_id !== null/);
  assert.match(component, /<h2 id="creator-wallet-records-title">Payment obligations<\/h2>/);
  assert.match(component, /ownerMatches && <CreatorWalletActivity/);
  assert.match(activity, /Available balance/);
  assert.match(activity, /Reserved for withdrawals/);
  assert.match(activity, /Lifetime campaign earnings/);
  assert.match(activity, /New withdrawals are currently unavailable on the website/);
  assert.match(activity, /listCreatorWalletActivity\(owner, history, before\)/);
  assert.match(component, /The Brand reported sending payment\. Cosign has not confirmed receipt\./);
  assert.match(component, /A Brand’s transfer report doesn’t confirm receipt\. Only verified provider updates do/);
  assert.match(component, /Load earlier records/);
  assert.match(component, /No payment obligations yet/);
  assert.doesNotMatch(activity, /Funds are ready to withdraw|Withdraw now/i);
});

test("Creator Wallet renders a localized, accessible status update time when one is recorded", () => {
  assert.match(component, /function formatStatusDate\(statusAt: string \| null \| undefined\)/);
  assert.match(component, /new Intl\.DateTimeFormat\(undefined, \{ dateStyle: "medium", timeStyle: "short" \}\)/);
  assert.match(component, /const statusDate = formatStatusDate\(payment\.status_at\)/);
  assert.match(component, /<time dateTime=\{statusDate\.iso\} aria-label=\{`Payment status updated \$\{statusDate\.label\}`\}>/);
  assert.match(component, /Updated \{statusDate\.label\}/);
  assert.match(moduleCss, /\.statusDate\s*\{[^}]*font-variant-numeric: tabular-nums/);
});

test("Creator Wallet stays private and requires an authenticated, completed Creator Desk", () => {
  assert.match(route, /export const dynamic = "force-dynamic";/);
  assert.match(route, /robots: \{ index: false, follow: false \}/);
  assert.match(route, /if \(!creatorDeskPreviewReady\(\)\) notFound\(\);/);
  assert.match(route, /if \(authError \|\| !auth\.user\) return redirectToSignIn\(\)/);
  assert.match(route, /if \(!resume \|\| resume\.kind !== "creator_ready"\) notFound\(\);/);
});
