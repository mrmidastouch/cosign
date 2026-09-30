import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

const theme = readFileSync(new URL("../../ios/Cosign/Sources/CosignTheme.swift", import.meta.url), "utf8");
const preview = readFileSync(new URL("../../ios/Cosign/Sources/CosignProductPreviewView.swift", import.meta.url), "utf8");
const nativeAuth = readFileSync(new URL("../../ios/Cosign/Sources/EmailAuthPreviewView.swift", import.meta.url), "utf8");
const roleDeskViews = readFileSync(new URL("../../ios/Cosign/Sources/RoleDeskViews.swift", import.meta.url), "utf8");
const campaignApplication = readFileSync(new URL("../../ios/Cosign/Sources/CampaignApplicationView.swift", import.meta.url), "utf8");
const publicCampaignDetail = readFileSync(new URL("../../ios/Cosign/Sources/PublicCampaignDetailView.swift", import.meta.url), "utf8");

function color(name) {
  const expression = new RegExp(
    `static let ${name} = Color\\(red: ([\\d.]+) / 255, green: ([\\d.]+) / 255, blue: ([\\d.]+) / 255\\)`,
  );
  const match = theme.match(expression);
  assert.ok(match, `CosignTheme.${name} uses the audited RGB token format`);
  return match.slice(1).map(Number);
}

function luminance(rgb) {
  const linear = rgb.map((value) => {
    const channel = value / 255;
    return channel <= 0.04045 ? channel / 12.92 : ((channel + 0.055) / 1.055) ** 2.4;
  });
  return linear[0] * 0.2126 + linear[1] * 0.7152 + linear[2] * 0.0722;
}

function contrastRatio(first, second) {
  const [lighter, darker] = [luminance(first), luminance(second)].sort((a, b) => b - a);
  return (lighter + 0.05) / (darker + 0.05);
}

function blend(foreground, background, opacity) {
  return foreground.map((channel, index) => channel * opacity + background[index] * (1 - opacity));
}

test("native preview audit exceptions remain tied to explicit WCAG AA theme tokens", () => {
  assert.match(preview, /private var muted: Color \{ dark \? CosignTheme\.darkMuted : CosignTheme\.muted \}/);
  assert.match(preview, /private var accent: Color \{ dark \? CosignTheme\.darkAppearanceAccent : CosignTheme\.appearanceAccent \}/);
  assert.match(nativeAuth, /private var muted: Color \{ isDark \? CosignTheme\.darkMuted : CosignTheme\.muted \}/);
  assert.match(nativeAuth, /return "Create an account to start your Creator or Brand setup\."/);
  assert.match(preview, /Text\(pageDescription\)[\s\S]{0,100}\.foregroundStyle\(muted\)/);
  assert.match(nativeAuth, /Text\(recoveryIntro\)[\s\S]{0,100}\.foregroundStyle\(muted\)/);
  assert.match(nativeAuth, /Text\(signupUnavailableDescription\)[\s\S]{0,100}\.foregroundStyle\(muted\)/);
  assert.match(preview, /Text\("Preview only"\)[\s\S]{0,100}\.foregroundStyle\(ink\)/);
  assert.match(preview, /Text\("Your profile details will appear here after setup\."\)[\s\S]{0,100}\.foregroundStyle\(muted\)/);
  assert.match(preview, /Text\(workspace == \.creator \? "CREATOR WORKSPACE" : "BRAND WORKSPACE"\)[\s\S]{0,200}\.foregroundStyle\(accent\)/);
  assert.match(preview, /private func featureCard\([\s\S]*?Text\(detail\)[\s\S]{0,100}\.foregroundStyle\(muted\)/);
  assert.match(preview, /DeskDiscordSupportCard\(dark: dark, ink: ink, muted: muted, surface: surface\)/);
  assert.match(roleDeskViews, /Text\("Join Cosign on Discord for support\. Do not post passwords, payment details, private messages, or confidential campaign information in public channels\."\)[\s\S]{0,100}\.foregroundStyle\(muted\)/);
  assert.match(roleDeskViews, /\.foregroundStyle\(dark \? CosignTheme\.darkAppearanceAccent : CosignTheme\.appearanceAccent\)/);

  const white = [255, 255, 255];
  const lightBackgrounds = [white, color("canvas"), color("lavenderWash")];
  const darkBackgrounds = [color("darkCanvas"), color("darkSurface")];
  const themes = [
    ["light", [color("ink"), color("muted"), color("appearanceAccent")], lightBackgrounds],
    ["dark", [color("darkInk"), color("darkMuted"), color("darkAppearanceAccent")], darkBackgrounds],
  ];

  for (const [themeName, foregrounds, backgrounds] of themes) {
    for (const foreground of foregrounds) {
      for (const background of backgrounds) {
        assert.ok(contrastRatio(foreground, background) >= 4.5,
          `${themeName} native preview text token meets 4.5:1 on every preview surface`);
      }
    }
  }

  assert.ok(contrastRatio(color("darkMuted"), color("darkCanvas")) >= 9.7,
    "dark auth helper copy remains at least 9.7:1 on the dark canvas");
  assert.ok(contrastRatio(color("darkMuted"), color("darkSurface")) >= 7.9,
    "dark auth helper copy remains at least 7.9:1 on dark cards");
});

test("native campaign action labels remain readable when disabled in both appearances", () => {
  assert.match(theme, /static func primaryActionForeground\(isEnabled: Bool, isDark: Bool\) -> Color \{\s*guard isEnabled else \{ return isDark \? darkInk : ink \}\s*return \.white\s*\}/);
  assert.match(campaignApplication, /private var isSubmitDisabled: Bool \{\s*sending \|\| \(pending == nil && !canSubmit\)\s*\}/);
  assert.match(campaignApplication, /\.buttonStyle\(\.plain\)\s*\.disabled\(isSubmitDisabled\)/);
  assert.match(campaignApplication, /primaryActionForeground\([\s\S]{0,100}isEnabled: !isSubmitDisabled, isDark: dark/);
  assert.match(campaignApplication, /background\(CosignTheme\.purple\.opacity\(isSubmitDisabled \? 0\.5 : 1\)/);
  assert.match(publicCampaignDetail, /primaryActionForeground\(isEnabled: open, isDark: dark\)/);
  assert.match(publicCampaignDetail, /CosignTheme\.purple\.opacity\(open \? 1 : 0\.55\)/);
  assert.match(publicCampaignDetail, /\.buttonStyle\(\.plain\)\s*\.disabled\(!open\)/);

  const white = [255, 255, 255];
  const purple = color("purple");
  const lightInk = color("ink");
  const darkInk = color("darkInk");
  const lightBases = [white, color("canvas")];
  const darkBases = [color("darkCanvas"), color("darkSurface")];

  assert.ok(contrastRatio(white, purple) >= 4.5,
    "enabled primary action labels meet WCAG AA on the purple action fill");
  for (const background of lightBases) {
    assert.ok(contrastRatio(lightInk, blend(purple, background, 0.5)) >= 4.5,
      "disabled light appearance labels remain readable on the faded action fill");
  }
  for (const background of darkBases) {
    assert.ok(contrastRatio(darkInk, blend(purple, background, 0.5)) >= 4.5,
      "disabled dark appearance labels remain readable on the faded action fill");
  }
});
