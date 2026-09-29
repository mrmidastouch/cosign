import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

const desks = readFileSync(new URL("../src/components/desks/desk-views.tsx", import.meta.url), "utf8");
const creatorOffice = readFileSync(new URL("../src/components/desks/creator-office.tsx", import.meta.url), "utf8");
const nativeDesks = readFileSync(new URL("../../ios/Cosign/Sources/RoleDeskViews.swift", import.meta.url), "utf8");
const nativePreview = readFileSync(new URL("../../ios/Cosign/Sources/CosignProductPreviewView.swift", import.meta.url), "utf8");
const supportAction = desks.match(/function DiscordSupportAction\(\) \{([\s\S]*?)\n\}/)?.[1] ?? "";

test("Creator and Brand web desks show public Discord support while keeping private tickets gated", () => {
  for (const [role, heading] of [["Creator", "creator-support-heading"], ["Brand", "brand-support-heading"]]) {
    const section = desks.match(new RegExp(
      `<section className="role-desk__section desk-support-entry" aria-labelledby="${heading}">([\\s\\S]*?)</section>`,
    ))?.[1] ?? "";
    assert.ok(section, `${role} desk includes an account help section`);
    assert.match(section, /<DiscordSupportAction\/>/);
    assert.match(section, /Do not post passwords, payment details, private messages, or confidential campaign information/);
    assert.match(section, /ready\.support && <>[\s\S]*?href="\/app\/support"/,
      `${role} private support tickets remain behind the support feature gate`);
  }
  assert.match(supportAction, /href="https:\/\/discord\.gg\/GXcPAjk84h"/);
  assert.match(supportAction, /target="_blank" rel="noopener noreferrer"/);
});

test("Creator Office links to Discord support even when private support tickets are disabled", () => {
  assert.match(creatorOffice, /<Link href="\/support"><span><strong>Discord support<\/strong>/);
  assert.match(creatorOffice, /ready\.support && <Link href="\/app\/support">/);
});

test("native Creator and Brand desks share an always-visible, privacy-conscious Discord support card", () => {
  const card = nativeDesks.match(/struct DeskDiscordSupportCard: View \{([\s\S]*?)\n\}/)?.[1] ?? "";
  assert.match(card, /Link\(destination: CosignSupportLinks\.discordInviteURL\)/);
  assert.match(card, /\.frame\(maxWidth: \.infinity, minHeight: 44/);
  assert.match(card, /Do not post passwords, payment details, private messages, or confidential campaign information/);
  assert.match(card, /\.accessibilityHint\("Opens the public Cosign Discord invite"\)/);

  const creatorDesk = nativeDesks.match(/struct CreatorDeskView: View \{([\s\S]*?)\nprivate struct CreatorOfficeView: View \{/)?.[1] ?? "";
  const brandDesk = nativeDesks.match(/struct BrandDeskView: View \{([\s\S]*)/)?.[1] ?? "";
  const creatorOffice = nativeDesks.match(/private struct CreatorOfficeView: View \{([\s\S]*?)\nstruct BrandDeskView: View \{/)?.[1] ?? "";
  assert.match(creatorDesk, /DeskDiscordSupportCard\(dark: dark, ink: ink, muted: muted, surface: surface\)/);
  assert.match(brandDesk, /DeskDiscordSupportCard\(dark: dark, ink: ink, muted: muted, surface: surface\)/);
  assert.match(creatorOffice, /Link\(destination: CosignSupportLinks\.discordInviteURL\)[\s\S]*?actionRow\("Discord support"/);
  assert.match(creatorOffice, /if supportReady\s*\{[\s\S]*?SupportTicketsView/);
  assert.match(nativePreview, /case \.desk:[\s\S]*?if workspace == \.brand \{\s*discordSupportCard\.padding\(\.top, 12\)/);
});
