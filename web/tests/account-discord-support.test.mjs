import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

const desks = readFileSync(new URL("../src/components/desks/desk-views.tsx", import.meta.url), "utf8");
const creatorOffice = readFileSync(new URL("../src/components/desks/creator-office.tsx", import.meta.url), "utf8");
const nativeDesks = readFileSync(new URL("../../ios/Cosign/Sources/RoleDeskViews.swift", import.meta.url), "utf8");
const nativeSupport = readFileSync(new URL("../../ios/Cosign/Sources/SupportTicketsView.swift", import.meta.url), "utf8");
const nativeSupportService = readFileSync(new URL("../../ios/Cosign/Sources/SupportTicketsService.swift", import.meta.url), "utf8");
const supportAction = desks.match(/function DiscordSupportAction\(\) \{([\s\S]*?)\n\}/)?.[1] ?? "";

test("Creator and Brand web desks link to public support and gate private tickets", () => {
  const creatorSupport = desks.match(/<footer className=\{creatorDeskStyles\.support\} aria-label="Support links">([\s\S]*?)<\/footer>/)?.[1] ?? "";
  const brandSupport = desks.match(/<footer className=\{brandDeskStyles\.helpFooter\} aria-label="Support">([\s\S]*?)<\/footer>/)?.[1] ?? "";
  assert.ok(creatorSupport, "Creator Desk includes support links");
  assert.ok(brandSupport, "Brand Desk includes account help");
  assert.match(creatorSupport, /<DiscordSupportAction\/>/);
  assert.match(brandSupport, /<DiscordSupportAction\/>/);
  for (const [role, support] of [["Creator", creatorSupport], ["Brand", brandSupport]]) {
    assert.match(support, /ready\.support && <>\s*<Link href="\/app\/support">Private support(?: ticket)?<\/Link>\s*<Link href="\/app\/support\?mode=bug">Report a bug<\/Link>\s*<\/>/,
      `${role} private support tickets remain behind the support feature gate`);
  }
  assert.match(supportAction, /href="https:\/\/discord\.gg\/GXcPAjk84h"/);
  assert.match(supportAction, /target="_blank" rel="noopener noreferrer"/);
});

test("Creator Office links to Discord support even when private support tickets are disabled", () => {
  assert.match(creatorOffice, /^\s*<Link href="\/support">[^\n]*<strong>Cosign community<\/strong>/m);
  assert.match(creatorOffice, /ready\.support && <Link href="\/app\/support">/);
});

test("native Creator and Brand Help sections link to public support and gate private tickets", () => {
  const creatorOffice = nativeDesks.match(/private struct CreatorOfficeView: View \{([\s\S]*?)\nstruct BrandDeskView: View \{/)?.[1] ?? "";
  const brandDesk = nativeDesks.match(/struct BrandDeskView: View \{([\s\S]*)/)?.[1] ?? "";
  const brandSupport = brandDesk.match(/private var supportSection: some View \{([\s\S]*?)\n    \}/)?.[1] ?? "";
  const publicSupportDetail = /Public community\. Keep account, campaign, and payment details private\./;
  const discordPrivacyHint = /\.accessibilityHint\("Opens Discord\. Keep account, campaign, and payment details private\."\)/;
  const privateSupportLink = /NavigationLink \{\s*SupportTicketsView\(appearance: appearance\)\s*\} label: \{\s*(?:supportA|a)ctionRow\(\s*"Contact support",\s*detail: SupportTicketsAvailability\.ready\s*\? "Send a private support ticket and check replies\."\s*: "View in-app support availability\."/;

  assert.match(creatorOffice, /Link\(destination: CosignSupportLinks\.discordInviteURL\)[\s\S]*?actionRow\("Discord support"/);
  assert.match(creatorOffice, publicSupportDetail);
  assert.match(creatorOffice, discordPrivacyHint);
  assert.match(creatorOffice, privateSupportLink);

  assert.match(brandSupport, /sectionHeading\("Help"\)/);
  assert.match(brandSupport, /Link\(destination: CosignSupportLinks\.discordInviteURL\)/);
  assert.match(brandSupport, publicSupportDetail);
  assert.match(brandSupport, discordPrivacyHint);
  assert.match(brandSupport, privateSupportLink);
  assert.match(nativeSupport, /if !SupportTicketsAvailability\.ready \{\s*unavailablePanel\s*\} else/);
  assert.match(nativeSupport, /guard SupportTicketsAvailability\.ready else \{[^]*?return\s*\}\s*do \{\s*let client = try CosignBackend\.client/);
  assert.match(nativeSupportService, /if info\["COSIGN_BACKEND_ENVIRONMENT"\] as\? String == "production" \{\s*return productionAuthAvailable && info\["COSIGN_ENABLE_SUPPORT_TICKETS"\] as\? String == "YES"\s*\}\s*return previewEnabled\(info: info\)/);
});
