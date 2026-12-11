import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { test } from "node:test";

const home = await readFile(new URL("../src/app/page.tsx", import.meta.url), "utf8");
const how = await readFile(new URL("../src/app/how-it-works/page.tsx", import.meta.url), "utf8");
const workflow = await readFile(new URL("../src/components/home-workflow-section.tsx", import.meta.url), "utf8");
const workflowStyles = await readFile(new URL("../src/components/home-workflow-section.module.css", import.meta.url), "utf8");
const shell = await readFile(new URL("../src/components/public-shell.tsx", import.meta.url), "utf8");
const auth = await readFile(new URL("../src/app/auth/page.tsx", import.meta.url), "utf8");
const onboarding = await readFile(new URL("../src/components/onboarding/onboarding-start.tsx", import.meta.url), "utf8");

test("homepage uses one signup action and keeps direct role pages in navigation", () => {
  assert.match(home, /<span>A workspace for<\/span>\s*<span>creator campaigns<\/span>/);
  assert.match(home, /Brands publish briefs, choose creators, agree on terms, and review submitted work\./);
  assert.doesNotMatch(home, /href="\/(?:creators|brands)"/);
  assert.equal((home.match(/<PublicPrimaryAction\b/g) ?? []).length, 1,
    "the homepage has one primary account-entry action");
  assert.match(home, /fallbackHref="\/campaigns" fallbackLabel="Browse campaigns"/,
    "visitors can enter the public product instead of hitting a disabled auth screen");
  assert.match(home, /<HomeWorkflowSection \/>/,
    "the image-led workflow follows the frozen homepage hero");
  assert.doesNotMatch(home, /CampaignStepRail/);
  assert.match(workflow, /src="\/images\/home-workflow-editorial\.webp"/);
  for (const step of ["review", "invitation", "terms", "submit"]) {
    assert.match(workflow, new RegExp(`home-workflow-icon-${step}-reference\\.png`));
  }
  assert.match(workflowStyles, /\.iconTile \{[\s\S]*?background: #e8e2f9;/);
  assert.match(shell, /await publicEmailSignupReady\(\)/,
    "public CTAs check Supabase signup availability before rendering their label");
  assert.match(shell, /const publicUserAuthenticated = cache\(async/,
    "signed-in visitors can skip account creation and go directly to their workspace");
  assert.match(shell, /href="\/app">Open workspace<\/Link>/,
    "public navigation opens the authenticated workspace directly");
  assert.match(shell, /import \{ cache \} from "react";/);
  assert.match(shell, /const publicEmailSignupReady = cache\(async/,
    "the shared nav and hero CTA reuse one signup availability lookup per render");
  assert.match(shell, /resolvePublicPrimaryAction\(/,
    "the primary CTA derives its destination and label from one availability state");
  assert.match(shell, /href="\/auth\?mode=signin">Sign in<\/Link>/,
    "returning users have a direct sign-in link in the header");
  assert.match(shell, /\{ href: "\/creators", label: "Creators" \}/);
  assert.match(shell, /\{ href: "\/brands", label: "Brands" \}/);
  assert.equal((shell.match(/\{links\.map/g) ?? []).length, 1, "the footer has a concise link set instead of repeating the full header");
  assert.match(auth, /initialMode === "signin" \? "\/app" : "\/onboarding"/);
  assert.match(onboarding, /if \(stage\.kind === "role"\) return <RoleChoice/);
  assert.doesNotMatch(home, /Campaigns that actually get made/);
});

test("workflow page states the real selection and delivery sequence without legal claims", () => {
  assert.match(how, /id="how-title">How creator campaigns work<\/h1>/);
  assert.match(how, /styles\.campaignStages/);
  assert.match(how, /Review the campaign/);
  assert.match(how, /Apply or accept an invitation/);
  assert.match(how, /Agree on the terms/);
  assert.match(how, /Submit work for review/);
  assert.doesNotMatch(how, /className="eyebrow"|participants:|stageParticipants/);
  assert.doesNotMatch(how, /The same campaign moves from its published brief/);
  assert.match(how, /fallbackHref="\/campaigns" fallbackLabel="Browse campaigns"/);
  assert.match(how, /href="\/creators"/);
  assert.match(how, /href="\/brands"/);
  assert.doesNotMatch(`${home}\n${how}`, /\bguaranteed\b|\blegal contract\b/i);
  assert.doesNotMatch(`${home}\n${how}`, /\b(?:one|do)\s+[^.]{1,60}\b(?:not|but)\b/i);
});
