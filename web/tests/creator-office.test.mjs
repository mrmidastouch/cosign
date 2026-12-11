import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

const component = readFileSync(new URL("../src/components/desks/creator-office.tsx", import.meta.url), "utf8");
const styles = readFileSync(new URL("../src/components/desks/creator-office.module.css", import.meta.url), "utf8");
const route = readFileSync(new URL("../src/app/app/creator/office/page.tsx", import.meta.url), "utf8");

test("Creator Office keeps the server-provided progression and exposes a retry when it cannot load", () => {
  assert.match(route, /loadMyCreatorProgression\(client\)/);
  assert.match(component, /CreatorProgressionProvider mode="progression" userId=\{userId\} progression=\{progression\}/);
  assert.match(component, /currentProgression\s*\? <CreatorProgressionCard progression=\{currentProgression\}/);
  assert.match(component, /role="alert" aria-labelledby="creator-office-progress-error-title"/);
  assert.match(component, /Progress couldn’t load/);
  assert.match(component, /Check your connection and try again/);
  assert.match(component, /onClick=\{\(\) => router\.refresh\(\)\}>Try again/);
  assert.match(styles, /\.officeProgressionError button\s*\{[^}]*min-height:\s*44px/);
  assert.match(styles, /\.officeProgressionError button:focus-visible\s*\{[^}]*outline:\s*3px/);
});

test("Creator Office hides its server snapshot until browser auth matches the route owner", () => {
  assert.match(route, /<CreatorOffice userId=\{auth\.user\.id\}/);
  assert.match(component, /client\.auth\.onAuthStateChange\(\(_event, session\) =>/);
  assert.match(component, /session\?\.user\.id\.toLowerCase\(\) === expectedOwner/);
  assert.match(component, /setSessionOwner\(null\);\s*setSessionChecked\(true\);/);
  assert.match(component, /router\.replace\(`\/auth\?mode=signin&next=\$\{encodeURIComponent\(next\)\}`\)/);
  const gate = component.indexOf("if (!sessionChecked || sessionOwner?.toLowerCase() !== userId.toLowerCase())");
  const privateSnapshot = component.indexOf("return <CreatorProgressionProvider", gate);
  assert.ok(gate >= 0 && privateSnapshot > gate,
    "profile and progression only render after the matching auth event clears the gate");
  assert.match(component.slice(gate, privateSnapshot), /Checking your sign-in…/);
  assert.doesNotMatch(component.slice(gate, privateSnapshot), /profile\.displayName|currentProgression/);
});

test("Creator Office reports an unavailable resume lookup as a recoverable load failure", () => {
  assert.match(route, /const resume = await loadCreatorOnboardingResume\(client\)\.catch\(\(\) => null\);\s*if \(!resume\) \{\s*return <CreatorOfficeLoadFailure appearance=\{await appearancePromise \?\? "system"\}\/>;\s*\}/);
  assert.match(route, /if \(resume\.kind !== "creator_ready"\) notFound\(\);/);
  assert.match(component, /Your account was not changed\. Reload to check your current server profile\./);
});

test("an unconfigured rank path remains a valid server response", () => {
  assert.match(component, /Ranks aren’t available yet/);
  assert.match(component, /Verified Creator progress/);
  assert.match(component, /creator-office__credit-balance/);
});

test("progress links stay compact under the verified Credits and check-in summary", () => {
  assert.match(component, /aria-valuetext=\{`\$\{rankProgress\}% through the configured rank path`\}/);
  assert.match(component, /<CreatorStreakCard\/>/);
  assert.match(component, /<strong>Rank path<\/strong>/);
  assert.match(component, /<strong>\{ready\.dailyQuests \? "Daily quests" : "Tasks and rewards"\}<\/strong>/);
  assert.doesNotMatch(component, /See your current rank and configured milestones|See which verified activities can earn Credits/);
  assert.match(styles, /\.officeShortcuts\s*\{[^}]*display: flex[^}]*flex-wrap: wrap/);
  assert.match(styles, /\.officeShortcuts \.officeProgressLink,[\s\S]*?padding: 7px 2px;[\s\S]*?border: 0;[\s\S]*?background: transparent;[\s\S]*?box-shadow: none;/);
  assert.match(styles, /\.officeShortcuts \.officeProgressLink:hover,[\s\S]*?text-decoration: underline/);
});

test("Creator Office shares the workspace title rail and places profile context below the title", () => {
  assert.match(component, /<WorkspacePageHeading id="creator-office-title" className=\{styles\.officePageHeading\}[\s\S]*?actions=\{<section [^\n]*officeIdentityAction[^\n]*aria-label="Creator profile"/);
  assert.doesNotMatch(component, /officeHero/);
  assert.match(styles, /\.officePageHeading\.officePageHeading\s*\{[^}]*grid-column:\s*1\s*\/\s*-1;[^}]*flex-direction:\s*column;[^}]*align-items:\s*stretch;[^}]*margin-bottom:\s*0;/s);
  assert.match(styles, /@media \(max-width:\s*640px\)[\s\S]*?\.officePageHeading \{ align-items: flex-start; \}[\s\S]*?\.officePageHeading > div:last-child \{ align-self: stretch; flex: 0 1 auto; \}/);
});
