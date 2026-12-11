import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

const read = (path) => readFileSync(new URL(path, import.meta.url), "utf8");
const heading = read("../src/components/desks/workspace-page-heading.tsx");
const headingStyles = read("../src/components/desks/workspace-page-heading.module.css");
const globalStyles = read("../src/app/globals.css");
const appearanceStyles = read("../src/components/settings/appearance-settings.module.css");
const timeZone = read("../src/components/desks/creator-time-zone-setting.tsx");
const timeZoneStyles = read("../src/components/desks/creator-time-zone-setting.module.css");
const brandBilling = read("../src/components/brand/brand-billing.tsx");
const responsiveTitleStyles = [
  "../src/components/board/creator-board.module.css",
  "../src/components/brand/brand-campaign-editor.module.css",
  "../src/components/deals/creator-deal-workspace.module.css",
].map(read);

const signedInPageModules = [
  "../src/components/board/creator-board.tsx",
  "../src/components/brand/brand-applicants.tsx",
  "../src/components/brand/brand-billing.tsx",
  "../src/components/brand/brand-campaign-editor.tsx",
  "../src/components/brand/brand-campaigns.tsx",
  "../src/components/brand/brand-contracts.tsx",
  "../src/components/brand/brand-creator-discovery.tsx",
  "../src/components/brand/brand-private-inbox.tsx",
  "../src/components/brand/brand-team.tsx",
  "../src/components/community/creator-community.tsx",
  "../src/components/community/creator-friend-shared-analytics.tsx",
  "../src/components/deals/creator-deal-workspace.tsx",
  "../src/components/deals/creator-deals.tsx",
  "../src/components/desks/creator-office.tsx",
  "../src/components/desks/creator-quest-list.tsx",
  "../src/components/desks/creator-rank-path.tsx",
  "../src/components/desks/creator-time-zone-setting.tsx",
  "../src/components/desks/creator-training-locked.tsx",
  "../src/components/desks/creator-wallet.tsx",
  "../src/components/notification-feed.tsx",
  "../src/components/profile/creator-accounts-editor.tsx",
  "../src/components/profile/profile-editor.tsx",
  "../src/components/settings/appearance-settings.tsx",
  "../src/components/settings/notification-preferences.tsx",
  "../src/components/settings/product-analytics-settings.tsx",
  "../src/components/support/support-center.tsx",
  "../src/app/app/creator/community/friends/[profileId]/page.tsx",
  "../src/app/app/creator/community/page.tsx",
  "../src/app/app/brand/billing/page.tsx",
  "../src/app/app/brand/desk/page.tsx",
  "../src/app/app/brand/profile/edit/page.tsx",
  "../src/app/brand/campaigns/page.tsx",
  "../src/app/brand/contracts/page.tsx",
  "../src/app/brand/creators/page.tsx",
  "../src/app/brand/inbox/page.tsx",
].map((path) => [path, read(path)]);

test("Creator and Brand feature pages expose a top-level heading", () => {
  for (const [path, source] of signedInPageModules) {
    assert.match(source, /<WorkspacePageHeading\b|<h1\b/, `${path} should expose a top-level page heading`);
  }
  assert.match(heading, /data-workspace-page-heading/);
  assert.match(heading, /<h1 id=\{id\} className=\{styles\.title\}/);
});

test("shared headings keep consistent type scale and preserve optional actions", () => {
  assert.match(headingStyles, /font-size:\s*var\(--workspace-page-title-size, clamp\(32px, 4vw, 44px\)\)/);
  assert.match(headingStyles, /workspace-page-heading--flush/);
  assert.match(heading, /\{actions && <div className=\{styles\.actions\}>\{actions\}<\/div>\}/);
  assert.match(heading, /\{description && <p className=\{styles\.description\}>\{description\}<\/p>\}/);
  assert.match(headingStyles, /@media \(max-width: 640px\)[\s\S]*?flex-direction: column/);
  for (const source of responsiveTitleStyles) {
    assert.doesNotMatch(source, /(?:\.intro h1|\.hero h1|campaign-editor__heading h1)[^{}]*\{[^}]*font-size:/,
      "route styles should not override the shared page-title scale at phone widths");
  }
  assert.match(globalStyles, /--workspace-page-title-size:\s*clamp\(32px, 4vw, 44px\)/);
  assert.doesNotMatch(globalStyles, /\.notification-preferences__heading h1\s*\{[^}]*font-size:/s,
    "notification preferences should use the shared heading title scale");
  assert.doesNotMatch(globalStyles, /\.appearance-settings h1\s*\{[^}]*font-size:/s,
    "appearance settings should use the shared heading title scale");
  assert.doesNotMatch(appearanceStyles, /:global\(h1\)\s*\{[^}]*font-size:/s,
    "appearance settings should not introduce a route-specific title scale");
});

test("the shared workspace rail also aligns Creator and Brand dashboard headings", () => {
  assert.match(globalStyles,
    /main:has\([\s\S]*?:is\(\[data-workspace-page-heading\], \.role-desk__page-heading\)[\s\S]*?\)\s*\{\s*width: min\(100%, var\(--workspace-page-width\)\)/,
    "dashboard headings and shared page headings must use the same centered content rail");
  assert.match(globalStyles,
    /main:has\([\s\S]*?\)\s*\{[^}]*padding-block-start:\s*clamp\(26px, 3\.5vw, 42px\)/,
    "Creator workspace titles must start at the same responsive vertical position across route shells");
  assert.match(globalStyles,
    /:is\(\.role-desk--creator, \.role-desk--brand\):not\(\[data-public-directory\]\) main:has\(/,
    "the shared authenticated rail must leave the public campaign directory alone");
  assert.match(globalStyles, /--workspace-page-width:\s*1180px/);
  assert.match(globalStyles, /--workspace-page-gutter:\s*clamp\(18px, 4vw, 48px\)/);
});

test("Creator time-zone title sits on the shared page rail above its narrow form panel", () => {
  const mainIndex = timeZone.indexOf("<main className={\"role-desk__main \" + styles.main}");
  const headingIndex = timeZone.indexOf("<WorkspacePageHeading", mainIndex);
  const panelIndex = timeZone.indexOf("<section className={styles.panel}", mainIndex);
  assert.ok(mainIndex >= 0 && headingIndex > mainIndex && panelIndex > headingIndex,
    "the page heading must precede the settings panel as a direct main child");
  assert.doesNotMatch(timeZone.slice(panelIndex), /<WorkspacePageHeading/,
    "the title must not be nested inside the form card");
  assert.match(timeZoneStyles, /\.main\s*\{[^}]*justify-items:\s*stretch/s);
  assert.match(timeZoneStyles, /\.panel\s*\{[^}]*justify-self:\s*start/s);
});

test("Brand billing keeps its back action in the shared title row", () => {
  assert.match(brandBilling,
    /<WorkspacePageHeading id=\{`\$\{prefix\}-title`\}\s+title="Billing & plan"\s+actions=\{actions\}/,
    "the billing page should use the standard title and action hierarchy");
  assert.match(brandBilling,
    /<BillingInformation prefix=\{prefix\} headingLevel="h1"\s+actions=\{<Link className="brand-billing__back"/,
    "the back link should align beside the title instead of appearing above it");
  assert.doesNotMatch(brandBilling,
    /<main className="brand-billing__main"[\s\S]*?<Link className="brand-billing__back"[^>]*>Back to Brand settings<\/Link>\s*<BillingInformation/,
    "Brand billing should not place navigation before its page title");
});
