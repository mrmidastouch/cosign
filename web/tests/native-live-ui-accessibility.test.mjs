import assert from "node:assert/strict";
import { existsSync, readFileSync } from "node:fs";
import test from "node:test";
import path from "node:path";
import { fileURLToPath } from "node:url";

const repoRoot = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "../..");
const source = (relativePath) => readFileSync(path.join(repoRoot, relativePath), "utf8");
const theme = source("ios/Cosign/Sources/CosignTheme.swift");
const campaignApplication = source("ios/Cosign/Sources/CampaignApplicationView.swift");
const publicCampaignDetail = source("ios/Cosign/Sources/PublicCampaignDetailView.swift");

function color(name) {
  const match = theme.match(new RegExp(
    `static let ${name} = Color\\(red: ([\\d.]+) / 255, green: ([\\d.]+) / 255, blue: ([\\d.]+) / 255\\)`,
  ));
  assert.ok(match, `CosignTheme.${name} uses the audited RGB token format`);
  return match.slice(1).map((channel) => Number(channel) / 255);
}

function luminance(rgb) {
  const linear = rgb.map((channel) => channel <= 0.04045
    ? channel / 12.92
    : ((channel + 0.055) / 1.055) ** 2.4);
  return linear[0] * 0.2126 + linear[1] * 0.7152 + linear[2] * 0.0722;
}

function contrastRatio(first, second) {
  const [lighter, darker] = [luminance(first), luminance(second)].sort((a, b) => b - a);
  return (lighter + 0.05) / (darker + 0.05);
}

function blend(foreground, background, opacity) {
  return foreground.map((channel, index) => channel * opacity + background[index] * (1 - opacity));
}

test("the retired accountless product preview is absent from the app target", () => {
  const previewPath = path.join(repoRoot, "ios/Cosign/Sources/CosignProductPreviewView.swift");
  const project = source("ios/Cosign.xcodeproj/project.pbxproj");
  assert.equal(existsSync(previewPath), false);
  assert.doesNotMatch(project, /CosignProductPreviewView\.swift/);
});

test("native campaign action labels remain readable when disabled in both appearances", () => {
  assert.match(theme, /static func primaryActionForeground\(isEnabled: Bool, isDark: Bool\) -> Color \{\s*guard isEnabled else \{ return isDark \? darkInk : ink \}\s*return \.white\s*\}/);
  assert.match(campaignApplication, /private var isSubmitDisabled: Bool \{\s*sending \|\| \(pending == nil && \(!canSubmit \|\| pitchCharacterCount > 1500\)\)\s*\}/);
  assert.match(campaignApplication, /\.buttonStyle\(\.plain\)\s*\.disabled\(isSubmitDisabled\)/);
  assert.match(campaignApplication, /primaryActionForeground\([\s\S]{0,100}isEnabled: !isSubmitDisabled, isDark: dark/);
  assert.match(campaignApplication, /background\(CosignTheme\.purple\.opacity\(isSubmitDisabled \? 0\.5 : 1\)/);
  assert.match(publicCampaignDetail, /primaryActionForeground\(isEnabled: open, isDark: dark\)/);
  assert.match(publicCampaignDetail, /CosignTheme\.purple\.opacity\(open \? 1 : 0\.52\)/);
  assert.match(publicCampaignDetail, /\.buttonStyle\(\.plain\)\s*\.disabled\(!open\)/);

  const white = [1, 1, 1];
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
