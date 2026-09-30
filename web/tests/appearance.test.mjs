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

function lastCssRule(selector) {
  const escaped = selector.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
  const rules = [...appearanceCss.matchAll(new RegExp(`${escaped}\\s*\\{([^}]*)\\}`, "g"))];
  return rules.at(-1)?.[1] ?? "";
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

function swiftColor(theme, name) {
  const escaped = name.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
  const match = theme.match(new RegExp(
    `static let ${escaped} = Color\\(red:\\s*([^,]+),\\s*green:\\s*([^,]+),\\s*blue:\\s*([^)]+)\\)`,
  ));
  if (!match) return undefined;
  const channels = match.slice(1).map((expression) => {
    const [numerator, denominator] = expression.trim().split("/").map(Number);
    return expression.includes("/") ? numerator / denominator : Number(expression);
  });
  return `#${channels.map((channel) => Math.round(channel * 255).toString(16).padStart(2, "0")).join("")}`;
}

function blend(foreground, background, opacity) {
  const channels = [1, 3, 5].map((offset) => Math.round(
    Number.parseInt(foreground.slice(offset, offset + 2), 16) * opacity
      + Number.parseInt(background.slice(offset, offset + 2), 16) * (1 - opacity),
  ));
  return `#${channels.map((channel) => channel.toString(16).padStart(2, "0")).join("")}`;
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

test("appearance update changes only the owner's preference value", async () => {
  let write;
  const client = {
    auth: { getUser: async () => ({ data: { user: { id: userId } }, error: null }) },
    from: (table) => ({
      update: (payload) => ({
        eq: (key, value) => ({
          select: (columns) => ({ maybeSingle: async () => {
            write = { table, payload, key, value, columns };
            return { data: { appearance: "light" }, error: null };
          } }),
        }),
      }),
      insert: () => { throw new Error("existing preference must not be inserted"); },
    }),
  };
  assert.equal(await saveAppearance(client, "light"), "light");
  assert.deepEqual(write, {
    table: "user_preferences",
    payload: { appearance: "light" },
    key: "user_id",
    value: userId,
    columns: "appearance",
  });
  await assert.rejects(saveAppearance(client, "unknown"), /Invalid/);
});

test("first appearance save inserts the owner row when no preference exists", async () => {
  const operations = [];
  let storedAppearance;
  const client = {
    auth: { getUser: async () => ({ data: { user: { id: userId } }, error: null }) },
    from: (table) => ({
      update: (payload) => ({
        eq: () => ({
          select: () => ({ maybeSingle: async () => {
            operations.push(["update", table, payload]);
            return { data: null, error: null };
          } }),
        }),
      }),
      insert: (payload) => ({
        select: () => ({ single: async () => {
          operations.push(["insert", table, payload]);
          storedAppearance = payload.appearance;
          return { data: { appearance: storedAppearance }, error: null };
        } }),
      }),
      select: () => ({ eq: () => ({ maybeSingle: async () => ({
        data: { appearance: storedAppearance }, error: null,
      }) }) }),
    }),
  };
  assert.equal(await saveAppearance(client, "system"), "system");
  assert.deepEqual(operations, [
    ["update", "user_preferences", { appearance: "system" }],
    ["insert", "user_preferences", { user_id: userId, appearance: "system" }],
  ]);
  assert.equal(await loadAppearance(client), "system");
});

test("first appearance save retries an owner update when another device wins the insert race", async () => {
  let updateCount = 0;
  let insertPayload;
  const client = {
    auth: { getUser: async () => ({ data: { user: { id: userId } }, error: null }) },
    from: (table) => ({
      update: (payload) => ({
        eq: (key, value) => ({
          select: (columns) => ({ maybeSingle: async () => {
            assert.equal(table, "user_preferences");
            assert.deepEqual(payload, { appearance: "dark" });
            assert.equal(key, "user_id");
            assert.equal(value, userId);
            assert.equal(columns, "appearance");
            updateCount += 1;
            return updateCount === 1
              ? { data: null, error: null }
              : { data: { appearance: "dark" }, error: null };
          } }),
        }),
      }),
      insert: (payload) => ({
        select: () => ({ single: async () => {
          insertPayload = payload;
          return { data: null, error: { code: "23505", message: "duplicate key" } };
        } }),
      }),
    }),
  };
  assert.equal(await saveAppearance(client, "dark"), "dark");
  assert.equal(updateCount, 2);
  assert.deepEqual(insertPayload, { user_id: userId, appearance: "dark" });
});

test("appearance save rejects a different server-confirmed value", async () => {
  const client = {
    auth: { getUser: async () => ({ data: { user: { id: userId } }, error: null }) },
    from: () => ({
      update: () => ({
        eq: () => ({
          select: () => ({ maybeSingle: async () => ({
            data: { appearance: "dark" }, error: null,
          }) }),
        }),
      }),
    }),
  };
  await assert.rejects(saveAppearance(client, "light"), /not confirmed/);
});

test("native appearance writes respect the user_preferences least-privilege grants", () => {
  const nativeService = source("../../ios/Cosign/Sources/AppearancePreferenceService.swift");
  const identityMigration = source("../../supabase/migrations/20260924141354_identity_foundation.sql");
  assert.match(nativeService, /\.update\(AppearanceUpdate\(appearance: appearance\)\)/);
  assert.match(nativeService, /\.eq\("user_id", value: userID\.uuidString\)/);
  assert.match(nativeService, /\.insert\(AppearancePayload\(user_id: user\.id, appearance: appearance\)\)/);
  assert.doesNotMatch(nativeService, /\.upsert\(/,
    "the native client must not update the user_id conflict key");
  assert.match(identityMigration, /grant insert \(user_id, appearance\), update \(appearance\)/,
    "the preference update stays limited to the appearance column");
});

test("device appearance can be saved and restored as the account preference", async () => {
  let storedAppearance = null;
  const client = {
    auth: { getUser: async () => ({ data: { user: { id: userId } }, error: null }) },
    from: () => ({
      update: (payload) => ({
        eq: () => ({
          select: () => ({ maybeSingle: async () => ({
            data: storedAppearance == null ? null : { appearance: payload.appearance }, error: null,
          }) }),
        }),
      }),
      insert: (payload) => ({
        select: () => ({ single: async () => {
          storedAppearance = payload.appearance;
          return { data: { appearance: storedAppearance }, error: null };
        } }),
      }),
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

test("Creator Board search focus ring meets non-text contrast in light and dark themes", () => {
  const focusRule = cssRule(".creator-board__search:focus-within");
  assert.match(focusRule, /outline:\s*3px solid var\(--lilac\)/,
    "the search control uses the explicit theme focus color without transparency");

  const themes = [
    ["light", cssRule(":root"), cssRule(".role-desk")],
    ["dark", cssRule(".role-desk--dark"), cssRule(".role-desk--dark")],
    ["system dark", cssRule(".role-desk--system"), cssRule(".role-desk--system")],
  ];
  for (const [name, palette, surfaces] of themes) {
    const accent = declaredToken(palette, "--lilac");
    const card = declaredToken(surfaces, "--desk-card-surface");
    const canvas = name === "light"
      ? declaredToken(palette, "--surface")
      : declaredToken(surfaces, "--surface");
    assert.ok(accent && card && canvas, `${name} focus and surface colors are defined`);
    assert.ok(contrastRatio(accent, card) >= 3,
      `${name} search focus ring meets non-text contrast against its card`);
    assert.ok(contrastRatio(accent, canvas) >= 3,
      `${name} search focus ring meets non-text contrast against the page canvas`);
  }
});

test("Creator and Brand identity keyboard focus rings meet contrast across light and dark surfaces", () => {
  const focusRule = cssRule(".identity-step__field input:focus-visible");
  assert.match(focusRule, /outline:\s*3px solid var\(--identity-focus\)/);
  assert.match(focusRule, /outline-offset:\s*2px/);

  const themes = [
    ["light", cssRule(".identity-step"), ["#ffffff", "#f7f6fb", "#e9e2fa"]],
    ["dark", cssRule(".identity-step--dark"), ["#24212b", "#0e0d12", "#28203e"]],
  ];
  for (const [name, rule, backgrounds] of themes) {
    const focus = declaredToken(rule, "--identity-focus");
    assert.ok(focus, `${name} identity focus color is defined`);
    for (const background of backgrounds) {
      assert.ok(contrastRatio(focus, background) >= 3,
        `${name} identity focus ring meets non-text contrast against ${background}`);
    }
  }
});

test("web keyboard focus outlines do not use translucent colors", () => {
  assert.doesNotMatch(appearanceCss,
    /outline(?:-color)?:[^;]*(?:rgba?\(|#[0-9a-f]{8}|transparent)/i,
    "focus indicators must remain visible against both light and dark surfaces");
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

test("notification preference links and switches keep contrast in both dark modes", () => {
  const systemDark = appearanceCss.match(
    /@media \(prefers-color-scheme: dark\)\s*\{\s*\.notification-preferences-page--system\s*\{([^}]*)\}/,
  )?.[1] ?? "";
  const themes = [
    ["light", cssRule(".notification-preferences-page")],
    ["dark", cssRule(".notification-preferences-page--dark")],
    ["system dark", systemDark],
  ];
  for (const [theme, rule] of themes) {
    const canvas = declaredToken(rule, "--prefs-canvas");
    const surface = declaredToken(rule, "--prefs-surface");
    const accent = declaredToken(rule, "--prefs-accent");
    const toggleBorder = declaredToken(rule, "--prefs-toggle-border");
    const toggleOn = declaredToken(rule, "--prefs-toggle-on");
    assert.ok(canvas && surface && accent && toggleBorder && toggleOn,
      `${theme} preference colors are defined`);
    assert.ok(contrastRatio(accent, surface) >= 4.5,
      `${theme} back and retry text meets WCAG AA`);
    assert.ok(contrastRatio(toggleBorder, surface) >= 3,
      `${theme} toggle boundary meets non-text contrast`);
    assert.ok(contrastRatio(toggleOn, "#ffffff") >= 3,
      `${theme} selected toggle remains distinguishable from its thumb`);
  }
  for (const selector of [
    ".notification-preferences-page__back",
    ".notification-preferences__status button",
  ]) {
    assert.match(cssRule(selector), /color:\s*var\(--prefs-accent\)/,
      `${selector} follows the accessible theme accent`);
  }
  assert.match(cssRule(".notification-preferences__switch"),
    /border:\s*1px solid var\(--prefs-toggle-border\).*background:\s*var\(--prefs-toggle-track\)/);
  assert.match(cssRule(".notification-preferences__switch.is-on"),
    /border-color:\s*var\(--prefs-toggle-on\);\s*background:\s*var\(--prefs-toggle-on\)/);
});

test("deal details use the saved appearance and keep their controls readable in dark mode", () => {
  const systemDarkRule = (selector) => appearanceCss.match(new RegExp(
    `@media \\(prefers-color-scheme: dark\\)\\s*\\{\\s*${selector.replace(/[.*+?^${}()|[\\]\\\\]/g, "\\\\$&")}\\s*\\{([^}]*)\\}`,
  ))?.[1] ?? "";
  const creatorPage = source("../src/app/deals/[id]/page.tsx");
  const messagesPage = source("../src/app/deals/[id]/messages/page.tsx");
  const creatorRoomPage = source("../src/app/deals/[id]/room/page.tsx");
  const brandPage = source("../src/app/brand/inbox/[id]/page.tsx");
  const brandRoomPage = source("../src/app/brand/inbox/room/[id]/page.tsx");
  const workspace = source("../src/components/deals/creator-deal-workspace.tsx");
  const deliverables = source("../src/components/deals/deal-deliverables-panel.tsx");
  const conversation = source("../src/components/deals/deal-conversation.tsx");
  const campaignRoom = source("../src/components/campaign-room.tsx");
  for (const page of [creatorPage, messagesPage, creatorRoomPage, brandPage, brandRoomPage]) {
    assert.match(page, /loadAppearance\(client\)/);
  }
  assert.match(workspace, /creator-workspace--\$\{appearance\}/);
  assert.match(workspace, /appearance=\{appearance\}/);
  assert.match(deliverables, /deal-deliverables--\$\{appearance\}/);
  assert.match(conversation, /deal-chat--\$\{appearance\}/);
  assert.match(campaignRoom, /deal-chat--\$\{appearance\}/);
  assert.match(cssRule(".brand-room__brief p"), /color:\s*var\(--chat-copy\)/);
  assert.match(cssRule(".brand-room__tabs button.is-selected"), /color:\s*var\(--chat-accent\)/);

  const palettes = [
    ["Creator deal", cssRule(".creator-workspace--dark"), [
      ["--workspace-ink", "--workspace-canvas", 4.5],
      ["--workspace-muted", "--workspace-surface", 4.5],
      ["--workspace-copy", "--workspace-surface", 4.5],
      ["--workspace-accent", "--workspace-surface", 4.5],
      ["--workspace-control-border", "--workspace-surface", 3],
    ]],
    ["Deliverables", cssRule(".deal-deliverables--dark"), [
      ["--deliverable-ink", "--deliverable-surface", 4.5],
      ["--deliverable-muted", "--deliverable-surface", 4.5],
      ["--deliverable-copy", "--deliverable-surface", 4.5],
      ["--deliverable-accent", "--deliverable-surface", 4.5],
      ["--deliverable-control-border", "--deliverable-subtle", 3],
      ["--deliverable-muted", "--deliverable-disabled-bg", 4.5],
      ["#ffffff", "--deliverable-primary", 4.5],
    ]],
    ["Conversation", cssRule(".deal-chat--dark"), [
      ["--chat-ink", "--chat-canvas", 4.5],
      ["--chat-muted", "--chat-surface", 4.5],
      ["--chat-copy", "--chat-subtle", 4.5],
      ["--chat-accent", "--chat-surface", 4.5],
      ["--chat-control-border", "--chat-subtle", 3],
      ["#ffffff", "--chat-action", 4.5],
      ["--chat-muted", "--chat-disabled-bg", 4.5],
      ["#ffffff", "#7058d2", 4.5],
    ]],
  ];
  for (const [name, darkRule, pairs] of palettes) {
    const systemRule = systemDarkRule(name === "Creator deal" ? ".creator-workspace--system"
      : name === "Deliverables" ? ".deal-deliverables--system" : ".deal-chat--system");
    assert.ok(systemRule, `${name} has device-dark theme tokens`);
    for (const [foregroundToken, backgroundToken, minimum] of pairs) {
      const foreground = foregroundToken.startsWith("#")
        ? foregroundToken : declaredToken(darkRule, foregroundToken);
      const background = backgroundToken.startsWith("#")
        ? backgroundToken : declaredToken(darkRule, backgroundToken);
      const systemForeground = foregroundToken.startsWith("#")
        ? foregroundToken : declaredToken(systemRule, foregroundToken);
      const systemBackground = backgroundToken.startsWith("#")
        ? backgroundToken : declaredToken(systemRule, backgroundToken);
      assert.ok(foreground && background, `${name} dark colors are defined`);
      assert.ok(contrastRatio(foreground, background) >= minimum,
        `${name} dark contrast ${foregroundToken} on ${backgroundToken} meets ${minimum}:1`);
      assert.ok(systemForeground && systemBackground
        && contrastRatio(systemForeground, systemBackground) >= minimum,
      `${name} device-dark contrast ${foregroundToken} on ${backgroundToken} meets ${minimum}:1`);
    }
  }
});

test("Creator and Brand notification feeds use saved dark appearance with readable controls", () => {
  const creatorPage = source("../src/app/notifications/page.tsx");
  const brandPage = source("../src/app/brand/notifications/page.tsx");
  const feed = source("../src/components/notification-feed.tsx");
  for (const page of [creatorPage, brandPage]) {
    assert.match(page, /loadAppearance\(client\)/);
    assert.match(page, /NotificationFeed[^>]*appearance=\{appearance\}/s);
  }
  assert.match(feed, /notification-feed--\$\{appearance\}/);
  assert.match(cssRule(".notification-feed__row"),
    /border:\s*1px solid var\(--feed-control-border\).*background:\s*var\(--feed-surface\);\s*color:\s*var\(--feed-ink\)/);
  assert.match(cssRule(".notification-feed__header .notification-feed__preferences"),
    /color:\s*var\(--feed-accent\)/);

  const systemDark = appearanceCss.match(
    /@media \(prefers-color-scheme: dark\)\s*\{\s*\.notification-feed--system\s*\{([^}]*)\}/,
  )?.[1] ?? "";
  for (const [mode, rule] of [
    ["dark", cssRule(".notification-feed--dark")],
    ["device dark", systemDark],
  ]) {
    const pairs = [
      ["--feed-ink", "--feed-canvas", 4.5],
      ["--feed-muted", "--feed-surface", 4.5],
      ["--feed-accent", "--feed-surface", 4.5],
      ["--feed-control-border", "--feed-surface", 3],
      ["--feed-ink", "--feed-unread", 4.5],
      ["--feed-dot", "--feed-unread", 3],
    ];
    for (const [foregroundToken, backgroundToken, minimum] of pairs) {
      const foreground = declaredToken(rule, foregroundToken);
      const background = declaredToken(rule, backgroundToken);
      assert.ok(foreground && background, `${mode} notification colors are defined`);
      assert.ok(contrastRatio(foreground, background) >= minimum,
        `${mode} ${foregroundToken} on ${backgroundToken} meets ${minimum}:1`);
    }
  }
});

test("campaign detail and application controls use saved appearance and readable dark colors", () => {
  const page = source("../src/app/board/campaigns/[id]/page.tsx");
  assert.match(page, /loadAppearance\(client\)/);
  assert.match(page, /campaign-detail--\$\{appearance\}/);
  assert.match(cssRule(".campaign-application__pitch textarea"),
    /background:\s*var\(--campaign-subtle\);\s*color:\s*var\(--campaign-ink\)/);
  assert.match(cssRule(".campaign-detail__footer button:disabled"),
    /background:\s*var\(--campaign-disabled-bg\);\s*color:\s*var\(--campaign-disabled-ink\)/);

  const systemDark = appearanceCss.match(
    /@media \(prefers-color-scheme: dark\)\s*\{\s*\.campaign-detail--system\s*\{([^}]*)\}/,
  )?.[1] ?? "";
  for (const [mode, rule] of [
    ["dark", cssRule(".campaign-detail--dark")],
    ["device dark", systemDark],
  ]) {
    const pairs = [
      ["--campaign-ink", "--campaign-surface", 4.5],
      ["--campaign-muted", "--campaign-surface", 4.5],
      ["--campaign-copy", "--campaign-surface", 4.5],
      ["--campaign-accent", "--campaign-surface", 4.5],
      ["--campaign-control-border", "--campaign-subtle", 3],
      ["#ffffff", "--campaign-primary", 4.5],
      ["--campaign-disabled-ink", "--campaign-disabled-bg", 4.5],
      ["--campaign-danger", "--campaign-surface", 4.5],
    ];
    for (const [foregroundToken, backgroundToken, minimum] of pairs) {
      const foreground = foregroundToken.startsWith("#")
        ? foregroundToken : declaredToken(rule, foregroundToken);
      const background = backgroundToken.startsWith("#")
        ? backgroundToken : declaredToken(rule, backgroundToken);
      assert.ok(foreground && background, `${mode} campaign colors are defined`);
      assert.ok(contrastRatio(foreground, background) >= minimum,
        `${mode} ${foregroundToken} on ${backgroundToken} meets ${minimum}:1`);
    }
  }
});

test("Brand campaign editor follows saved appearance across form, media, and publish controls", () => {
  const page = source("../src/app/brand/campaigns/[id]/edit/page.tsx");
  const editor = source("../src/components/brand/brand-campaign-editor.tsx");
  assert.match(page, /loadAppearance\(client\)/);
  assert.match(page, /BrandCampaignEditor[^>]*appearance=\{appearance\}/s);
  assert.match(editor, /campaign-editor--\$\{appearance\}/);
  assert.match(cssRule(".campaign-editor__field input, .campaign-editor__field textarea"),
    /background:\s*var\(--editor-input\);\s*color:\s*var\(--editor-ink\)/);
  assert.match(cssRule(".campaign-editor__photo-actions button"),
    /background:\s*var\(--editor-surface\);\s*color:\s*var\(--editor-accent\)/);
  assert.match(appearanceCss,
    /\.campaign-editor__retry\s*\{[^}]*background:\s*var\(--editor-subtle\);[^}]*color:\s*var\(--editor-accent\)/);

  const systemDark = appearanceCss.match(
    /@media \(prefers-color-scheme: dark\)\s*\{\s*\.campaign-editor--system\s*\{([^}]*)\}/,
  )?.[1] ?? "";
  for (const [mode, rule] of [
    ["dark", cssRule(".campaign-editor--dark")],
    ["device dark", systemDark],
  ]) {
    const pairs = [
      ["--editor-ink", "--editor-surface", 4.5],
      ["--editor-muted", "--editor-surface", 4.5],
      ["--editor-hint", "--editor-surface", 4.5],
      ["--editor-accent", "--editor-surface", 4.5],
      ["--editor-control-border", "--editor-input", 3],
      ["#ffffff", "--editor-primary", 4.5],
      ["--editor-disabled-ink", "--editor-disabled-bg", 4.5],
      ["--editor-notice-ink", "--editor-notice-bg", 4.5],
      ["--editor-error-ink", "--editor-error-bg", 4.5],
      ["--editor-selected-ink", "--editor-selected-bg", 4.5],
    ];
    for (const [foregroundToken, backgroundToken, minimum] of pairs) {
      const foreground = foregroundToken.startsWith("#")
        ? foregroundToken : declaredToken(rule, foregroundToken);
      const background = backgroundToken.startsWith("#")
        ? backgroundToken : declaredToken(rule, backgroundToken);
      assert.ok(foreground && background, `${mode} editor colors are defined`);
      assert.ok(contrastRatio(foreground, background) >= minimum,
        `${mode} ${foregroundToken} on ${backgroundToken} meets ${minimum}:1`);
    }
  }
});

test("Creator Community, friend messaging, and staff review follow the saved appearance", () => {
  const communityPage = source("../src/app/app/creator/community/page.tsx");
  const friendProfilePage = source("../src/app/app/creator/community/friends/[profileId]/page.tsx");
  const friendMessagesPage = source("../src/app/app/creator/community/friends/[profileId]/messages/page.tsx");
  const staffReportsPage = source("../src/app/staff/reports/page.tsx");
  const community = source("../src/components/community/creator-community.tsx");
  const staffQueue = source("../src/components/staff/creator-safety-reports-queue.tsx");
  for (const page of [communityPage, friendProfilePage, friendMessagesPage, staffReportsPage]) {
    assert.match(page, /loadAppearance\(client\)/, "the authenticated route reads the saved appearance");
  }
  assert.match(communityPage, /appearance=\{appearance\}/);
  assert.match(community, /role-desk--\$\{appearance\} community-page/);
  assert.match(friendProfilePage, /role-desk--\$\{appearance\} community-page/);
  assert.match(friendMessagesPage, /role-desk--\$\{appearance\} community-page/);
  assert.match(staffReportsPage, /appearance=\{appearance\}/);
  assert.match(staffQueue, /staff-reports--\$\{appearance\}/);

  const systemDark = appearanceCss.match(
    /@media \(prefers-color-scheme: dark\)\s*\{\s*\.community-page\.role-desk--system\s*\{([^}]*)\}/,
  )?.[1] ?? "";
  const palettes = [
    ["light", cssRule(".community-page"), lastCssRule(".staff-reports")],
    ["dark", cssRule(".community-page.role-desk--dark"), cssRule(".staff-reports--dark")],
    ["device dark", systemDark, cssRule(".staff-reports--system")],
  ];
  for (const [mode, communityTheme, staffTheme] of palettes) {
    for (const [foregroundToken, backgroundToken, minimum] of [
      ["--community-ink", "--community-surface", 4.5],
      ["--community-copy", "--community-surface", 4.5],
      ["--community-muted", "--community-surface", 4.5],
      ["--community-accent", "--community-surface", 4.5],
      ["--community-control-border", "--community-track", 3],
      ["#ffffff", "--community-primary", 4.5],
      ["--community-warning-ink", "--community-warning-surface", 4.5],
      ["--community-error-ink", "--community-error-surface", 4.5],
    ]) {
      const foreground = foregroundToken.startsWith("#")
        ? foregroundToken : declaredToken(communityTheme, foregroundToken);
      const background = backgroundToken.startsWith("#")
        ? backgroundToken : declaredToken(communityTheme, backgroundToken);
      assert.ok(foreground && background, `${mode} Community colors are defined`);
      assert.ok(contrastRatio(foreground, background) >= minimum,
        `${mode} Community ${foregroundToken} on ${backgroundToken} meets ${minimum}:1`);
    }
    for (const [foregroundToken, backgroundToken] of [
      ["--staff-ink", "--staff-surface"],
      ["--staff-muted", "--staff-surface"],
      ["--staff-policy-ink", "--staff-policy"],
      ["--staff-good-ink", "--staff-good-bg"],
      ["--staff-error-ink", "--staff-error-bg"],
      ["--staff-open-ink", "--staff-open-bg"],
      ["--staff-review-ink", "--staff-review-bg"],
      ["--staff-done-ink", "--staff-done-bg"],
    ]) {
      const foreground = declaredToken(staffTheme, foregroundToken);
      const background = declaredToken(staffTheme, backgroundToken);
      assert.ok(foreground && background, `${mode} staff colors are defined`);
      assert.ok(contrastRatio(foreground, background) >= 4.5,
        `${mode} staff ${foregroundToken} on ${backgroundToken} meets WCAG AA`);
    }
  }
  assert.match(appearanceCss.match(/\.community-page \.community-search input,[\s\S]*?\{([^}]*)\}/)?.[1] ?? "",
    /background:\s*var\(--community-track\);\s*color:\s*var\(--community-ink\)/);
  assert.match(cssRule(".community-page .friend-chat__message"),
    /background:\s*var\(--community-chat-message\);\s*color:\s*var\(--community-ink\)/);
  assert.match(cssRule(".community-page .circle-create-preview > strong"),
    /color:\s*var\(--community-accent\)/);
  assert.match(cssRule(".staff-reports .eyebrow"), /color:\s*var\(--staff-accent\)/);
  assert.match(lastCssRule(".staff-report__details"),
    /background:\s*var\(--staff-subtle\);\s*color:\s*var\(--staff-ink\)/);
});

test("signed-in account access status follows saved appearance across its public shell", () => {
  const route = source("../src/app/app/page.tsx");
  assert.match(route, /loadAppearance\(client\)/);
  const statusCalls = [...route.matchAll(/<AccountAccessStatus\b[\s\S]*?\/>/g)];
  assert.ok(statusCalls.length >= 4, "all account status outcomes use the shared shell");
  for (const call of statusCalls) assert.match(call[0], /appearance=\{appearance\}/);
  assert.match(route, /account-access-shell--\$\{appearance\}/);

  const systemDark = appearanceCss.match(
    /@media \(prefers-color-scheme: dark\)\s*\{\s*\.account-access-shell--system\s*\{([^}]*)\}/,
  )?.[1] ?? "";
  for (const [mode, rule] of [
    ["light", cssRule(".account-access-shell")],
    ["dark", cssRule(".account-access-shell--dark")],
    ["device dark", systemDark],
  ]) {
    for (const [foregroundToken, backgroundToken, minimum] of [
      ["--account-ink", "--account-surface", 4.5],
      ["--account-muted", "--account-surface", 4.5],
      ["--account-lilac-ink", "--account-surface", 4.5],
      ["--account-primary-ink", "--account-lilac", 4.5],
      ["--account-notice-ink", "--account-notice-bg", 4.5],
      ["--account-notice-copy", "--account-notice-bg", 4.5],
    ]) {
      assert.ok(contrastRatio(declaredToken(rule, foregroundToken), declaredToken(rule, backgroundToken)) >= minimum,
        `${mode} ${foregroundToken} on ${backgroundToken} meets ${minimum}:1`);
    }
  }
});

test("password recovery follows the account appearance on the signed-in reset screen", () => {
  const route = source("../src/app/auth/recovery/new-password/page.tsx");
  const screen = source("../src/components/auth/new-password-screen.tsx");
  assert.match(route, /loadAppearance\(client\)/);
  assert.match(route, /NewPasswordScreen appearance=\{appearance\}/);
  assert.match(screen, /email-auth--\$\{appearance\}/);

  for (const [mode, rule] of [
    ["light", cssRule(".email-auth--light")],
    ["dark", cssRule(".email-auth--dark")],
  ]) {
    for (const [foregroundToken, backgroundToken, minimum] of [
      ["--auth-ink", "--auth-canvas", 4.5],
      ["--auth-muted", "--auth-canvas", 4.5],
      ["--auth-link", "--auth-canvas", 4.5],
      ["--auth-ink", "--auth-surface", 4.5],
      ["--auth-control-border", "--auth-surface", 3],
    ]) {
      assert.ok(contrastRatio(declaredToken(rule, foregroundToken), declaredToken(rule, backgroundToken)) >= minimum,
        `${mode} ${foregroundToken} on ${backgroundToken} meets ${minimum}:1`);
    }
  }
  assert.match(cssRule(".email-auth--dark .email-auth__form input:focus-visible"),
    /outline-color:\s*#c8b9ff/);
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

test("native compact Back control keeps a visible outline and 44-point target", () => {
  const theme = source("../../ios/Cosign/Sources/CosignTheme.swift");
  const backButton = theme.match(/struct CosignBackButton:[\s\S]*?\n\}/)?.[0] ?? "";
  assert.match(backButton,
    /stroke\(isDark \? CosignTheme\.darkBorder : CosignTheme\.backButtonLightBorder/);
  assert.match(backButton, /frame\(minWidth: 44, minHeight: 44\)/);

  const lightBorder = swiftColor(theme, "backButtonLightBorder");
  const lightSurface = "#ffffff";
  const lightCanvas = swiftColor(theme, "canvas");
  const darkSurface = swiftColor(theme, "darkSurface");
  const darkInk = swiftColor(theme, "darkInk");
  const lightInk = swiftColor(theme, "ink");
  const darkOpacity = Number(theme.match(/static let darkBorder = Color\.white\.opacity\(([\d.]+)\)/)?.[1]);
  assert.ok(lightBorder && lightCanvas && darkSurface && darkInk && lightInk && darkOpacity);
  const darkBorder = blend("#ffffff", darkSurface, darkOpacity);
  assert.ok(contrastRatio(lightBorder, lightSurface) >= 3,
    "light outline meets the non-text contrast target against the button surface");
  assert.ok(contrastRatio(lightBorder, lightCanvas) >= 3,
    "light outline remains distinguishable from the page canvas");
  assert.ok(contrastRatio(darkBorder, darkSurface) >= 3,
    "dark outline meets the non-text contrast target against the button surface");
  assert.ok(contrastRatio(lightInk, lightSurface) >= 4.5,
    "light Back label meets WCAG AA");
  assert.ok(contrastRatio(darkInk, darkSurface) >= 4.5,
    "dark Back label meets WCAG AA");
});

test("native dark Auth title keeps high contrast on the dark canvas", () => {
  const theme = source("../../ios/Cosign/Sources/CosignTheme.swift");
  const auth = source("../../ios/Cosign/Sources/EmailAuthPreviewView.swift");
  const title = auth.match(/Text\(screenTitle\)([\s\S]*?)\.accessibilityIdentifier\(showingSignupForm/)?.[1] ?? "";
  const darkInk = swiftColor(theme, "darkInk");
  const darkCanvas = swiftColor(theme, "darkCanvas");

  assert.ok(title, "the native Auth title remains available to the audit");
  assert.match(title, /\.foregroundStyle\(ink\)/);
  assert.match(auth, /private var ink: Color \{ isDark \? CosignTheme\.darkInk : CosignTheme\.ink \}/);
  assert.ok(darkInk && darkCanvas);
  assert.ok(contrastRatio(darkInk, darkCanvas) >= 7,
    "the dark Auth title stays comfortably above WCAG AA at 17.65:1");
});

test("native onboarding identity fields keep readable text and visible dark boundaries", () => {
  const theme = source("../../ios/Cosign/Sources/CosignTheme.swift");
  const identity = source("../../ios/Cosign/Sources/OnboardingIdentityStepView.swift");
  assert.match(identity, /private var ink: Color \{ isDark \? CosignTheme\.darkInk : CosignTheme\.ink \}/);
  assert.match(identity, /private var muted: Color \{ isDark \? CosignTheme\.darkMuted : CosignTheme\.muted \}/);
  assert.match(identity,
    /stroke\(hasError \? Color\.red : CosignTheme\.controlBorder\(isDark: isDark\)/);

  const darkSurface = swiftColor(theme, "darkSurface");
  const darkInk = swiftColor(theme, "darkInk");
  const darkMuted = swiftColor(theme, "darkMuted");
  const darkOpacity = Number(theme.match(/static let darkBorder = Color\.white\.opacity\(([\d.]+)\)/)?.[1]);
  assert.ok(darkSurface && darkInk && darkMuted && Number.isFinite(darkOpacity));
  const darkBorder = blend("#ffffff", darkSurface, darkOpacity);
  assert.ok(contrastRatio(darkInk, darkSurface) >= 4.5,
    "dark identity field text meets WCAG AA");
  assert.ok(contrastRatio(darkMuted, darkSurface) >= 4.5,
    "dark identity field placeholder text meets WCAG AA");
  assert.ok(contrastRatio(darkBorder, darkSurface) >= 3,
    "dark identity field outline meets the non-text contrast target");
});

test("native onboarding selected Creator and Brand options stay legible in dark mode", () => {
  const theme = source("../../ios/Cosign/Sources/CosignTheme.swift");
  assert.match(theme, /static func selectionSurface\(isDark: Bool\) -> Color \{\s*isDark \? darkAppearanceAccent\.opacity\(0\.16\) : lavenderWash/);
  assert.match(theme, /static func selectionAccent\(isDark: Bool\) -> Color \{\s*isDark \? darkAppearanceAccent : purple/);

  const views = [
    "../../ios/Cosign/Sources/CreatorExperienceStepView.swift",
    "../../ios/Cosign/Sources/CreatorNichesStepView.swift",
    "../../ios/Cosign/Sources/BrandIntentStepView.swift",
    "../../ios/Cosign/Sources/BrandBusinessStepView.swift",
  ];
  for (const path of views) {
    const view = source(path);
    assert.match(view, /CosignTheme\.selectionSurface\(isDark: dark\)/, `${path} selects a theme-matched fill`);
    assert.match(view, /CosignTheme\.selectionAccent\(isDark: dark\)/, `${path} selects a theme-matched icon and outline`);
    assert.match(view, /Text\([^\n]+\)\.foregroundStyle\(ink\)/, `${path} keeps selected option labels on the ink token`);
  }

  const darkSurface = swiftColor(theme, "darkSurface");
  const darkInk = swiftColor(theme, "darkInk");
  const darkAccent = swiftColor(theme, "darkAppearanceAccent");
  const selectedSurface = blend(darkAccent, darkSurface, 0.16);
  assert.ok(contrastRatio(darkInk, selectedSurface) >= 4.5,
    "selected dark-mode option labels meet WCAG AA");
  assert.ok(contrastRatio(darkAccent, selectedSurface) >= 3,
    "selected dark-mode option icon and outline meet non-text contrast");
});

test("native Creator and Brand onboarding form controls share the accessible dark outline", () => {
  const theme = source("../../ios/Cosign/Sources/CosignTheme.swift");
  assert.match(theme, /static func controlBorder\(isDark: Bool, light: Color = lavenderWash\) -> Color \{\s*isDark \? darkBorder : light/);
  const paths = [
    "../../ios/Cosign/Sources/OnboardingIdentityStepView.swift",
    "../../ios/Cosign/Sources/CreatorAccountsStepView.swift",
    "../../ios/Cosign/Sources/CreatorExperienceStepView.swift",
    "../../ios/Cosign/Sources/CreatorWorkStepView.swift",
    "../../ios/Cosign/Sources/BrandIntentStepView.swift",
    "../../ios/Cosign/Sources/BrandBusinessStepView.swift",
  ];
  for (const path of paths) {
    assert.match(source(path), /CosignTheme\.controlBorder\(isDark:/, `${path} uses the shared dark control outline`);
  }
});

test("native support forms and staff replies retain dark-mode contrast", () => {
  const theme = source("../../ios/Cosign/Sources/CosignTheme.swift");
  const support = source("../../ios/Cosign/Sources/SupportTicketsView.swift");
  assert.match(support,
    /TextField\("A short description", text: \$subject\)[\s\S]{0,260}foregroundStyle\(ink\)[\s\S]{0,220}controlBorder\(isDark: dark\)/);
  assert.match(support,
    /TextEditor\(text: \$bodyText\)[\s\S]{0,420}controlBorder\(isDark: dark\)/);
  assert.match(support,
    /message\.author_role == \.staff \? CosignTheme\.selectionSurface\(isDark: dark\) : canvas/);
  assert.match(support,
    /TextEditor\(text: \$replyText\)[\s\S]{0,420}controlBorder\(isDark: dark\)/);

  const darkCanvas = swiftColor(theme, "darkCanvas");
  const darkSurface = swiftColor(theme, "darkSurface");
  const darkInk = swiftColor(theme, "darkInk");
  const darkAccent = swiftColor(theme, "darkAppearanceAccent");
  const darkOpacity = Number(theme.match(/static let darkBorder = Color\.white\.opacity\(([\d.]+)\)/)?.[1]);
  assert.ok(darkCanvas && darkSurface && darkInk && darkAccent && Number.isFinite(darkOpacity));
  const inputOutline = blend("#ffffff", darkCanvas, darkOpacity);
  const staffReplySurface = blend(darkAccent, darkSurface, 0.16);
  assert.ok(contrastRatio(inputOutline, darkCanvas) >= 3,
    "dark support input boundaries meet non-text contrast");
  assert.ok(contrastRatio(darkInk, staffReplySurface) >= 4.5,
    "dark staff reply text remains readable on the tinted bubble");
});

test("native appearance settings panel keeps a visible dark-mode boundary", () => {
  const theme = source("../../ios/Cosign/Sources/CosignTheme.swift");
  const settings = source("../../ios/Cosign/Sources/AppearanceSettingsView.swift");
  assert.match(settings, /strokeBorder\(CosignTheme\.controlBorder\(isDark: dark\), lineWidth: 1\)/);

  const darkSurface = swiftColor(theme, "darkSurface");
  const darkOpacity = Number(theme.match(/static let darkBorder = Color\.white\.opacity\(([\d.]+)\)/)?.[1]);
  assert.ok(darkSurface && Number.isFinite(darkOpacity));
  const boundary = blend("#ffffff", darkSurface, darkOpacity);
  assert.ok(contrastRatio(boundary, darkSurface) >= 3,
    "dark Appearance settings panel outline meets non-text contrast");
});

test("native profile and campaign editors keep selections readable in dark mode", () => {
  const theme = source("../../ios/Cosign/Sources/CosignTheme.swift");
  const profiles = source("../../ios/Cosign/Sources/ProfileEditorView.swift");
  const campaign = source("../../ios/Cosign/Sources/BrandCampaignDraftEditorView.swift");
  const darkSurface = swiftColor(theme, "darkSurface");
  const darkInk = swiftColor(theme, "darkInk");
  const darkAccent = swiftColor(theme, "darkAppearanceAccent");
  assert.ok(darkSurface && darkInk && darkAccent);

  assert.equal((profiles.match(/CosignTheme\.selectionSurface\(isDark: dark\)/g) ?? []).length, 2,
    "Creator and Brand profile selection chips use the dark selection fill");
  assert.equal((profiles.match(/CosignTheme\.selectionAccent\(isDark: dark\)/g) ?? []).length, 4,
    "selected profile chips use the matching label and outline accent");
  assert.equal((profiles.match(/CosignTheme\.controlBorder\(isDark: dark\)/g) ?? []).length, 2,
    "both profile editors use visible dark-mode field boundaries");
  assert.doesNotMatch(profiles, /dark \? Color\.white\.opacity\(0\.16\)/,
    "profile borders do not use the low-contrast white outline");

  assert.match(campaign, /selectionSurface\(isDark: dark\)[\s\S]{0,100}foregroundStyle\(selected \? surface : muted\)/,
    "campaign type chips pair the muted dark label with a tinted dark fill");
  assert.match(campaign, /foregroundStyle\(CosignTheme\.selectionAccent\(isDark: dark\)\)/,
    "campaign status and photo actions use the visible accent in dark mode");
  assert.equal((campaign.match(/CosignTheme\.controlBorder\(isDark: dark\)/g) ?? []).length, 7,
    "campaign cards and text controls use visible dark-mode boundaries");
  assert.doesNotMatch(campaign, /strokeBorder\([\s\S]{0,100}CosignTheme\.lavenderWash/,
    "campaign outlines do not use the nearly invisible light-theme border in dark mode");

  const selectedSurface = blend(darkAccent, darkSurface, 0.16);
  assert.ok(contrastRatio(darkAccent, selectedSurface) >= 3,
    "dark-mode selection accent meets non-text contrast");
  assert.ok(contrastRatio(darkAccent, selectedSurface) >= 4.5,
    "dark-mode selected text and action labels meet WCAG AA");
  assert.ok(contrastRatio(darkInk, darkSurface) >= 4.5,
    "selected campaign type labels remain readable on their dark fill");
});

test("native onboarding review actions remain visible in dark mode", () => {
  const theme = source("../../ios/Cosign/Sources/CosignTheme.swift");
  const creator = source("../../ios/Cosign/Sources/CreatorReviewStepView.swift");
  const brand = source("../../ios/Cosign/Sources/BrandReviewStepView.swift");
  const darkSurface = swiftColor(theme, "darkSurface");
  const darkAccent = swiftColor(theme, "darkAppearanceAccent");
  const darkOpacity = Number(theme.match(/static let darkBorder = Color\.white\.opacity\(([\d.]+)\)/)?.[1]);
  assert.ok(darkSurface && darkAccent && Number.isFinite(darkOpacity));

  for (const [label, view] of [["Creator", creator], ["Brand", brand]]) {
    assert.match(view,
      /Button\("Edit", action: edit\)[\s\S]{0,130}selectionAccent\(isDark: dark\)/,
      `${label} edit action uses the readable appearance accent`);
    assert.equal((view.match(/controlBorder\(isDark: dark\)/g) ?? []).length, 2,
      `${label} review cards and save-progress action have visible boundaries`);
  }

  const darkBorder = blend("#ffffff", darkSurface, darkOpacity);
  assert.ok(contrastRatio(darkAccent, darkSurface) >= 4.5,
    "dark review edit labels meet WCAG AA");
  assert.ok(contrastRatio(darkBorder, darkSurface) >= 3,
    "dark review card and button outlines meet non-text contrast");
});
