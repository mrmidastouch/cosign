import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

const theme = readFileSync(new URL("../../ios/Cosign/Sources/CosignTheme.swift", import.meta.url), "utf8");
const preview = readFileSync(new URL("../../ios/Cosign/Sources/CosignProductPreviewView.swift", import.meta.url), "utf8");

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

test("native preview audit exceptions remain tied to explicit WCAG AA theme tokens", () => {
  assert.match(preview, /private var muted: Color \{ dark \? CosignTheme\.darkMuted : CosignTheme\.muted \}/);
  assert.match(preview, /private var accent: Color \{ dark \? CosignTheme\.darkAppearanceAccent : CosignTheme\.appearanceAccent \}/);
  assert.match(preview, /Text\(workspace == \.creator \? "CREATOR WORKSPACE" : "BRAND WORKSPACE"\)[\s\S]{0,200}\.foregroundStyle\(accent\)/);
  assert.match(preview, /private func featureCard\([\s\S]*?Text\(detail\)[\s\S]{0,100}\.foregroundStyle\(muted\)/);
  assert.match(preview, /Text\("Join Cosign on Discord for support\. Keep passwords, payment details, and private account or campaign information out of public channels\."\)[\s\S]{0,100}\.foregroundStyle\(muted\)/);

  const white = [255, 255, 255];
  const lightBackgrounds = [white, color("canvas"), color("lavenderWash")];
  const darkBackgrounds = [color("darkCanvas"), color("darkSurface")];
  const themes = [
    ["light", [color("muted"), color("appearanceAccent")], lightBackgrounds],
    ["dark", [color("darkMuted"), color("darkAppearanceAccent")], darkBackgrounds],
  ];

  for (const [themeName, foregrounds, backgrounds] of themes) {
    for (const foreground of foregrounds) {
      for (const background of backgrounds) {
        assert.ok(contrastRatio(foreground, background) >= 4.5,
          `${themeName} native preview text token meets 4.5:1 on every preview surface`);
      }
    }
  }
});
