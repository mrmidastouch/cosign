import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import { appearanceSettingsBackHref } from "../src/lib/appearance-settings-route.ts";
import { loadAppearance, saveAppearance } from "../src/lib/supabase/appearance.ts";

const userId = "10000000-0000-0000-0000-000000000001";
const appearanceCss = readFileSync(new URL("../src/app/globals.css", import.meta.url), "utf8");
const source = (path) => readFileSync(new URL(path, import.meta.url), "utf8");

function cssRule(selector) {
  const escaped = selector.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
  return appearanceCss.match(new RegExp(`${escaped}\\s*\\{([^}]*)\\}`))?.[1] ?? "";
}

function cssColor(rule, property) {
  const color = rule.match(new RegExp(`--settings-${property}:\\s*(#[0-9a-f]{3}(?:[0-9a-f]{3})?)`, "i"))?.[1];
  return color?.length === 4
    ? `#${[...color.slice(1)].map((channel) => channel + channel).join("")}`
    : color;
}

function declaredColor(rule, property) {
  const value = rule.match(new RegExp(`(?<![\\w-])${property}:\\s*(#[0-9a-f]{3}(?:[0-9a-f]{3})?)`, "i"))?.[1];
  return value?.length === 4
    ? `#${[...value.slice(1)].map((channel) => channel + channel).join("")}`
    : value?.toLowerCase();
}

function declaredToken(rule, name) {
  const value = rule.match(new RegExp(`${name}:\\s*(#[0-9a-f]{3}(?:[0-9a-f]{3})?)`, "i"))?.[1];
  return value?.length === 4
    ? `#${[...value.slice(1)].map((channel) => channel + channel).join("")}`
    : value?.toLowerCase();
}

function luminance(hex) {
  const channels = [1, 3, 5].map((offset) => parseInt(hex.slice(offset, offset + 2), 16) / 255);
  const linear = channels.map((channel) => channel <= 0.04045
    ? channel / 12.92
    : ((channel + 0.055) / 1.055) ** 2.4);
  return linear[0] * 0.2126 + linear[1] * 0.7152 + linear[2] * 0.0722;
}

function contrastRatio(first, second) {
  const [lighter, darker] = [luminance(first), luminance(second)].sort((a, b) => b - a);
  return (lighter + 0.05) / (darker + 0.05);
}

test("appearance reads only the signed-in owner's preference", async () => {
  let query;
  const client = {
    auth: { getUser: async () => ({ data: { user: { id: userId } }, error: null }) },
    from: (table) => ({ select: (columns) => ({ eq: (key, value) => {
      query = { table, columns, key, value };
      return { maybeSingle: async () => ({ data: { appearance: "dark" }, error: null }) };
    } }) }),
  };
  assert.equal(await loadAppearance(client), "dark");
  assert.deepEqual(query, {
    table: "user_preferences", columns: "appearance", key: "user_id", value: userId,
  });
});

test("appearance save requires a confirmed matching server value", async () => {
  let write;
  let returned = "light";
  const client = {
    auth: { getUser: async () => ({ data: { user: { id: userId } }, error: null }) },
    from: (table) => ({ upsert: (payload, options) => {
      write = { table, payload, options };
      return { select: () => ({ single: async () => ({
        data: { appearance: returned }, error: null,
      }) }) };
    } }),
  };
  assert.equal(await saveAppearance(client, "light"), "light");
  assert.deepEqual(write, {
    table: "user_preferences",
    payload: { user_id: userId, appearance: "light" },
    options: { onConflict: "user_id" },
  });
  returned = "dark";
  await assert.rejects(saveAppearance(client, "light"), /not confirmed/);
  await assert.rejects(saveAppearance(client, "unknown"), /Invalid/);
});

test("device appearance can be saved and restored as the account preference", async () => {
  let storedAppearance = null;
  const client = {
    auth: { getUser: async () => ({ data: { user: { id: userId } }, error: null }) },
    from: () => ({
      upsert: (payload) => {
        storedAppearance = payload.appearance;
        return { select: () => ({ single: async () => ({
          data: { appearance: storedAppearance }, error: null,
        }) }) };
      },
      select: () => ({ eq: () => ({ maybeSingle: async () => ({
        data: { appearance: storedAppearance }, error: null,
      }) }) }),
    }),
  };
  assert.equal(await saveAppearance(client, "system"), "system");
  assert.equal(await loadAppearance(client), "system");
});

test("appearance load rejects an unknown persisted value", async () => {
  const client = {
    auth: { getUser: async () => ({ data: { user: { id: userId } }, error: null }) },
    from: () => ({ select: () => ({ eq: () => ({ maybeSingle: async () => ({
      data: { appearance: "unexpected" }, error: null,
    }) }) }) }),
  };
  await assert.rejects(loadAppearance(client), /not confirmed/);
});

test("appearance reads and writes stop without a signed-in user", async () => {
  let called = false;
  const client = {
    auth: { getUser: async () => ({ data: { user: null }, error: null }) },
    from: () => { called = true; throw new Error("Unexpected table access"); },
  };
  await assert.rejects(loadAppearance(client), /Authentication is required/);
  await assert.rejects(saveAppearance(client, "dark"), /Authentication is required/);
  assert.equal(called, false);
});

test("appearance settings returns Creator to the Office", () => {
  assert.equal(appearanceSettingsBackHref("creator"), "/app/creator/office");
});

test("appearance settings preserves a validated Brand workspace on return", () => {
  const workspaceId = "10000000-0000-0000-0000-000000000001";
  assert.equal(
    appearanceSettingsBackHref("brand", workspaceId),
    `/app/brand/desk?workspace=${workspaceId}`,
  );
});

test("appearance returns to profile settings only from a known profile entry", () => {
  const workspaceId = "10000000-0000-0000-0000-000000000001";
  assert.equal(appearanceSettingsBackHref("creator", undefined, "profile"),
    "/app/creator/profile/edit");
  assert.equal(appearanceSettingsBackHref("brand", workspaceId, "profile"),
    `/app/brand/profile/edit?workspace=${workspaceId}`);
  assert.equal(appearanceSettingsBackHref("creator", undefined, "unknown"),
    "/app/creator/office");
  assert.equal(appearanceSettingsBackHref("brand", "/attacker.example", "profile"),
    "/app/brand/desk");
});

test("appearance settings never reflects an untrusted return path", () => {
  assert.equal(appearanceSettingsBackHref("brand", "/attacker.example"), "/app/brand/desk");
  assert.equal(appearanceSettingsBackHref("other", "/attacker.example"), "/app");
});

test("authenticated Board, Deals, and Brand work routes load the saved account appearance", () => {
  const routes = [
    ["../src/app/board/page.tsx", "ConnectedCreatorBoard", "board/creator-board.tsx", "role-desk--creator"],
    ["../src/app/deals/page.tsx", "CreatorDeals", "deals/creator-deals.tsx", "role-desk--creator"],
    ["../src/app/brand/campaigns/page.tsx", "ConnectedBrandCampaigns", "brand/brand-campaigns.tsx", "role-desk--brand"],
    ["../src/app/brand/creators/page.tsx", "ConnectedBrandCreatorDiscovery", "brand/brand-creator-discovery.tsx", "role-desk--brand"],
    ["../src/app/brand/contracts/page.tsx", "BrandContracts", "brand/brand-contracts.tsx", "role-desk--brand"],
    ["../src/app/brand/inbox/page.tsx", "BrandPrivateInbox", "brand/brand-private-inbox.tsx", "role-desk--brand"],
  ];

  for (const [routePath, component, componentPath, roleClass] of routes) {
    const route = source(routePath);
    const screen = source(`../src/components/${componentPath}`);
    assert.match(route, /loadAppearance\(client\)/, `${routePath} reads the owner preference`);
    assert.match(route, new RegExp(`<${component}[\\s\\S]*?appearance=\\{appearance\\}`),
      `${routePath} passes the saved preference to ${component}`);
    assert.match(screen, new RegExp(`role-desk[^\\n]*${roleClass}[^\\n]*role-desk--\\$\\{appearance\\}`),
      `${component} applies role and appearance tokens on the first render`);
  }
});

test("Creator Training applies the signed-in appearance, including an explicit dark palette", () => {
  const route = source("../src/app/app/creator/training/page.tsx");
  const screen = source("../src/components/desks/creator-training-locked.tsx");
  assert.match(route, /loadAppearance\(client\)/, "Training reads the owner's saved preference");
  assert.match(route, /<CreatorTrainingLocked appearance=\{appearance\}/,
    "Training passes the preference to its screen");
  assert.match(screen, /role-desk--\$\{appearance\} creator-training-shell creator-training-shell--\$\{appearance\}/,
    "Training applies the matching palette on its first render");

  const darkPalette = cssRule(".creator-training-shell--dark");
  const systemPalette = cssRule(".creator-training-shell--system");
  for (const palette of [darkPalette, systemPalette]) {
    for (const token of ["--training-muted", "--training-heading", "--training-body", "--training-track-bg"]) {
      assert.match(palette, new RegExp(`${token}:\\s*#[0-9a-f]{6}`, "i"),
        `Training defines ${token} in both saved-dark and device-dark modes`);
    }
  }
  const foreground = declaredToken(darkPalette, "--training-muted");
  const surface = declaredToken(darkPalette, "--training-track-bg");
  assert.ok(foreground && surface && contrastRatio(foreground, surface) >= 4.5,
    "dark Training track descriptions meet WCAG AA");
});

test("Brand applicant review uses account appearance and the Brand workspace navigation", () => {
  const route = source("../src/app/brand/campaigns/[id]/applicants/page.tsx");
  const screen = source("../src/components/brand/brand-applicants.tsx");
  assert.match(route, /loadAppearance\(client\)/, "applicant review reads the account preference");
  assert.match(route, /<BrandApplicants[\s\S]*?appearance=\{appearance\}/,
    "applicant review passes the saved theme");
  assert.match(screen, /role-desk role-desk--brand role-desk--\$\{appearance\} brand-applicants/,
    "applicant review applies Brand theme tokens on first render");
  assert.match(screen, /<DeskNavigation role="brand" current="Campaigns"[^\n]*workspaceId=\{workspaceId\}/,
    "applicant review keeps Brand navigation and selected workspace context");
  const desktopApplicantMain = appearanceCss.match(
    /@media \(min-width: 1024px\)\s*\{[\s\S]*?\.brand-applicants__main\s*\{([^}]*)\}/,
  )?.[1] ?? "";
  assert.match(desktopApplicantMain, /width:\s*min\(100%, 1180px\)/,
    "desktop applicant review uses the wide workspace content shell");

  const darkTheme = cssRule(".brand-applicants--dark");
  const surface = declaredToken(darkTheme, "--applicant-surface");
  const ink = declaredToken(darkTheme, "--applicant-ink");
  const muted = declaredToken(darkTheme, "--applicant-muted");
  const buttonFill = declaredToken(darkTheme, "--applicant-control-bg");
  const buttonInk = declaredToken(darkTheme, "--applicant-control-ink");
  assert.ok(surface && ink && muted && buttonFill && buttonInk);
  assert.ok(contrastRatio(ink, surface) >= 4.5, "applicant body text meets WCAG AA");
  assert.ok(contrastRatio(muted, surface) >= 4.5, "applicant secondary text meets WCAG AA");
  assert.ok(contrastRatio(buttonInk, buttonFill) >= 4.5, "applicant buttons meet WCAG AA");
  assert.match(cssRule(".brand-applicants__decision button:disabled, .brand-applicants__more:disabled"), /opacity:\s*1\b/,
    "disabled decision buttons preserve text contrast");
});

test("appearance controls stay in Settings while the public demo follows the device", () => {
  const demo = source("../src/components/demo/product-demo.tsx");
  const settings = source("../src/components/settings/appearance-settings.tsx");
  assert.match(settings, /Light/);
  assert.match(settings, /Dark/);
  assert.match(settings, /Device/);
  assert.doesNotMatch(demo, /Appearance|\bLight\b|\bDark\b|\bDevice\b/);
  assert.match(appearanceCss, /@media \(prefers-color-scheme: dark\)\s*\{\s*\.product-demo\s*\{/,
    "the preview resolves dark mode from the current device setting");
  const headingFocus = cssRule(".product-demo__content > h1:focus-visible");
  assert.match(headingFocus, /outline:\s*3px solid var\(--demo-accent\)/,
    "the focused destination heading uses the Cosign accent instead of a browser-default ring");
  assert.match(headingFocus, /outline-offset:\s*5px/);
  assert.match(cssRule(".product-demo__content > h1"), /width:\s*fit-content/,
    "the focus ring follows the title instead of a full empty content row");

  const lightTheme = cssRule(".product-demo");
  const darkTheme = appearanceCss.match(
    /@media \(prefers-color-scheme: dark\)\s*\{\s*\.product-demo\s*\{([^}]*)\}/,
  )?.[1] ?? "";
  for (const [theme, rule] of [["light", lightTheme], ["dark", darkTheme]]) {
    const accent = declaredToken(rule, "--demo-accent");
    const canvas = declaredToken(rule, "--demo-canvas");
    assert.ok(accent && canvas, `${theme} demo accent and canvas colors are defined`);
    assert.ok(contrastRatio(accent, canvas) >= 3,
      `${theme} destination heading focus ring meets 3:1 non-text contrast`);
  }
});

test("onboarding inherits the saved or device appearance without a theme picker", () => {
  const webOnboarding = source("../src/components/onboarding/onboarding-start.tsx");
  const iosOnboarding = source("../../ios/Cosign/Sources/OnboardingStartView.swift");
  const iosSettings = source("../../ios/Cosign/Sources/AppearanceSettingsView.swift");
  const xcodeProject = source("../../ios/Cosign.xcodeproj/project.pbxproj");
  const routeRegister = source("../../docs/24_ROUTE_SCREEN_REGISTER.md");
  const roleFlow = source("../../docs/08_ONBOARDING_AUTH_ROLES.md");
  const screenContracts = source("../../docs/25_SCREEN_STATE_CONTRACTS.md");

  assert.match(webOnboarding, /services\.loadAppearance\(\)/);
  assert.match(webOnboarding, /matchMedia\("\(prefers-color-scheme: dark\)"\)/);
  assert.doesNotMatch(webOnboarding, /AppearanceChoice|appearance-choice|saveAppearance/);
  assert.match(iosOnboarding, /AppearancePreferenceService\.load\(\)/);
  assert.doesNotMatch(iosOnboarding, /OnboardingAppearanceChoiceView/);
  assert.match(iosSettings, /Text\("Appearance"\)/);
  assert.doesNotMatch(xcodeProject, /OnboardingAppearanceChoiceView\.swift/);
  assert.doesNotMatch(routeRegister, /^\| ONB-004 \| Shared \| Appearance choice/m);
  assert.match(routeRegister, /`ONB-004` is a retired prototype screen ID under `APP-052`/);
  assert.match(roleFlow, /saved appearance or the device setting; Light, Dark, and Device controls are available later in signed-in Settings only/);
  assert.match(screenContracts, /# ONB-004 — Retired by APP-052/);
});

test("saved dark appearance gives workspace cards, controls, and categories dark surfaces", () => {
  const darkTokens = cssRule(".role-desk--dark");
  for (const property of ["--desk-card-surface", "--desk-subtle-surface", "--desk-muted-ink", "--desk-active-ink"]) {
    assert.match(darkTokens, new RegExp(`${property}:\\s*#[0-9a-f]{6}`, "i"),
      `dark workspaces define ${property}`);
  }
  for (const selector of [
    ".creator-board__card", ".creator-board__search", ".creator-deals__card",
    ".brand-campaigns__card", ".brand-campaigns__sheet", ".brand-contracts__card",
    ".brand-contracts__sheet", ".brand-creators__list li", ".brand-outreach",
  ]) {
    assert.match(cssRule(selector), /background:\s*var\(--desk-card-surface/,
      `${selector} follows the selected card surface`);
  }
  assert.match(cssRule(".brand-campaigns__strip"), /var\(--desk-shop-(?:bg|ink)/);
  assert.match(cssRule(".brand-contracts__category"), /var\(--desk-shop-(?:bg|ink)/);
});

test("dark workspace action and category colors keep readable foreground contrast", () => {
  const darkTokens = cssRule(".role-desk--dark");
  const card = declaredToken(darkTokens, "--desk-card-surface");
  const muted = declaredToken(darkTokens, "--desk-muted-ink");
  const ink = declaredToken(darkTokens, "--ink");
  assert.ok(card && muted && ink);
  assert.ok(contrastRatio(ink, card) >= 4.5, "dark card primary text meets WCAG AA");
  assert.ok(contrastRatio(muted, card) >= 4.5, "dark card secondary text meets WCAG AA");

  const primary = appearanceCss.match(/\.role-desk--dark \.brand-creators__search button,[\s\S]*?\{([^}]*)\}/)?.[1] ?? "";
  const primaryText = declaredColor(primary, "color");
  const primaryFill = declaredColor(primary, "background");
  assert.ok(primaryText && primaryFill, "dark discovery actions set text and fill colors");
  assert.ok(contrastRatio(primaryText, primaryFill) >= 4.5,
    "dark discovery and outreach actions meet WCAG AA");
  for (const selector of [
    ".creator-board__more:disabled", ".brand-campaigns__more:disabled",
    ".brand-contract-templates__save:disabled", ".brand-contracts__more:disabled",
    ".brand-outreach__actions button:disabled",
  ]) {
    assert.match(cssRule(selector), /opacity:\s*1\b/,
      `${selector} preserves label contrast while the action is unavailable`);
  }

  const typeTokens = [
    ["shop", "--desk-shop-ink", "--desk-shop-bg"],
    ["UGC", "--desk-ugc-ink", "--desk-ugc-bg"],
    ["Meta", "--desk-meta-ink", "--desk-meta-bg"],
  ];
  for (const [label, foregroundToken, backgroundToken] of typeTokens) {
    const foreground = declaredToken(darkTokens, foregroundToken);
    const background = declaredToken(darkTokens, backgroundToken);
    assert.ok(foreground && background, `${label} category colors are defined`);
    assert.ok(contrastRatio(foreground, background) >= 4.5,
      `${label} category label meets WCAG AA in dark mode`);
  }
});

test("appearance accents and status colors meet WCAG AA in light and dark themes", () => {
  assert.match(appearanceCss,
    /\.appearance-settings__segments label\.is-selected\s*\{[^}]*color:\s*var\(--settings-accent\)/);
  assert.match(appearanceCss,
    /\.appearance-settings__saved\s*\{[^}]*color:\s*var\(--settings-success\)/);
  assert.match(appearanceCss,
    /\.appearance-settings__error\s*\{[^}]*color:\s*var\(--settings-error\)/);
  assert.match(appearanceCss,
    /\.appearance-settings__segments label:focus-within\s*\{[^}]*outline:\s*3px solid var\(--settings-accent\)/);
  assert.match(appearanceCss,
    /\.appearance-settings a:focus-visible, \.appearance-settings button:focus-visible, \.appearance-settings input:focus-visible\s*\{[^}]*outline:\s*3px solid var\(--settings-accent\)/);

  const themes = [
    ["light", cssRule(".appearance-settings")],
    ["dark", cssRule(".appearance-settings--dark")],
    ["system dark", cssRule(".appearance-settings--system")],
  ];
  for (const [themeName, rule] of themes) {
    const surface = cssColor(rule, "surface");
    for (const token of ["accent", "success", "error"]) {
      const foreground = cssColor(rule, token);
      assert.ok(foreground && surface, `${themeName} ${token} and surface colors are defined`);
      assert.ok(contrastRatio(foreground, surface) >= 4.5,
        `${themeName} ${token} text must have at least 4.5:1 contrast`);
    }
    const muted = cssColor(rule, "muted");
    const canvas = cssColor(rule, "canvas");
    const accent = cssColor(rule, "accent");
    assert.ok(muted && canvas && accent, `${themeName} muted, canvas and accent colors are defined`);
    assert.ok(contrastRatio(muted, canvas) >= 4.5,
      `${themeName} hint and unselected-option text must have at least 4.5:1 contrast`);
    assert.ok(contrastRatio(accent, canvas) >= 3,
      `${themeName} custom-radio focus outline must have at least 3:1 contrast`);
  }
});

test("public pages follow dark device appearance with readable text and primary actions", () => {
  const darkPublicTheme = cssRule("body:has(.site-header)");
  const canvas = declaredColor(darkPublicTheme, "--surface");
  const softSurface = declaredColor(darkPublicTheme, "--surface-soft");
  const ink = declaredColor(darkPublicTheme, "--ink");
  const muted = declaredColor(darkPublicTheme, "--muted");
  const accent = declaredColor(darkPublicTheme, "--lilac");
  assert.ok(canvas && softSurface && ink && muted && accent,
    "the public site defines dark system tokens");
  assert.ok(contrastRatio(ink, canvas) >= 4.5, "primary text meets WCAG AA");
  assert.ok(contrastRatio(muted, canvas) >= 4.5, "secondary text meets WCAG AA");
  assert.ok(contrastRatio(accent, canvas) >= 4.5, "accent labels meet WCAG AA");
  assert.ok(contrastRatio(ink, softSurface) >= 4.5, "card text meets WCAG AA");

  const primary = cssRule("body:has(.site-header) .primary-link");
  const buttonText = declaredColor(primary, "color");
  assert.match(primary, /background:\s*var\(--lilac\)/);
  assert.ok(buttonText && contrastRatio(buttonText, accent) >= 4.5,
    "primary action text meets WCAG AA against its dark-theme fill");

  const notice = cssRule("body:has(.site-header) .public-status__notice");
  const noticeParagraph = cssRule("body:has(.site-header) .public-status__notice p");
  const noticeFill = declaredColor(notice, "background");
  const noticeHeading = declaredColor(notice, "color");
  const noticeText = declaredColor(noticeParagraph, "color");
  assert.ok(noticeFill && noticeHeading && noticeText, "policy notice colors are defined");
  assert.ok(contrastRatio(noticeHeading, noticeFill) >= 4.5, "notice text meets WCAG AA");
  assert.ok(contrastRatio(noticeText, noticeFill) >= 4.5, "notice detail meets WCAG AA");
});

test("onboarding disabled actions keep readable text in both themes", () => {
  const buttons = [
    [".role-choice__continue:disabled", "light"],
    [".role-choice--dark .role-choice__continue:disabled", "dark"],
    [".identity-step__continue:disabled", "light"],
    [".identity-step--dark .identity-step__continue:disabled", "dark"],
    [".brand-business__continue:disabled", "light"],
    [".brand-business--dark .brand-business__continue:disabled", "dark"],
  ];

  for (const [selector, theme] of buttons) {
    const rule = cssRule(selector);
    const foreground = declaredColor(rule, "color");
    const background = declaredColor(rule, "background");
    assert.ok(foreground && background, `${selector} defines explicit text and fill colors`);
    assert.ok(contrastRatio(foreground, background) >= 4.5,
      `${theme} disabled onboarding text meets WCAG AA for ${selector}`);
  }
});
