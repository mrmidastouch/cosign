import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

const read = (path) => readFileSync(new URL(path, import.meta.url), "utf8");
const page = read("../src/app/onboarding/page.tsx");
const start = read("../src/components/onboarding/onboarding-start.tsx");

test("the private onboarding client is bound to the user authenticated by its server route", () => {
  assert.match(page, /client\.auth\.getUser\(\)/);
  assert.match(page, /if \(error \|\| !data\.user\) return redirectToSignIn\(\)/);
  assert.match(page, /ConnectedOnboardingStart userId=\{data\.user\.id\}/);
  assert.match(start, /const withOwner = <T,>\(request:[\s\S]*?runWithOwnerAccess\(client, userId, request\)/);
  assert.match(start, /<OnboardingStart key=\{`\$\{userId\.toLowerCase\(\)\}:\$\{target\}`\}\s*userId=\{userId\}/);
});

test("onboarding reads, draft writes, completion, uploads, and verification calls use the pinned owner", () => {
  const services = start.slice(start.indexOf("return {", start.indexOf("const services")), start.indexOf("\n    };\n  }, [userId]"));
  for (const name of [
    "loadAppearance", "loadAccountSignupIdentities", "loadCreatorResume", "loadCreatorConnections",
    "loadBrandResume", "loadCreatorDraft", "loadBrandDraft", "ensureCreatorDraft", "saveCreatorDraft",
    "uploadCreatorPhoto", "ensureBrandDraft", "saveBrandDraft", "completeCreator", "completeBrand",
    "loadBrandWorkEmailVerification", "requestBrandWorkEmailVerification", "uploadBrandLogo",
    "beginCreator", "beginBrand",
  ]) {
    assert.match(services, new RegExp(`${name}: [^\\n]*withOwner`), `${name} must use the verified owner client`);
  }
});

test("onboarding hides private draft state until INITIAL_SESSION confirms the owner and clears it on mismatch", () => {
  assert.match(start, /observeAuth: \(listener\) =>[\s\S]*?onAuthStateChange/);
  assert.match(start, /if \(event === "INITIAL_SESSION"\)[\s\S]*?if \(!matchesOwner\) \{[\s\S]*?invalidateOwner\(\)/);
  assert.match(start, /function invalidateOwner\(\)[\s\S]*?setOwnerReady\(false\)[\s\S]*?checkToken\.current \+= 1;[\s\S]*?completionRequestIds\.current\.clear\(\);[\s\S]*?setStage\(\{ kind: "loading" \}\)/);
  assert.match(start, /if \(!ownerReady\)[\s\S]*?Your sign-in changed\.[\s\S]*?Sign in with the account that started this setup/);
  assert.match(start, /if \(!ownerReady\)[\s\S]*?Checking your sign-in…/);
  assert.match(start, /useEffect\(\(\) => \{\s*if \(!ownerReady\) return;[\s\S]*?services\.loadAppearance\(\)\.catch\(\(\) => null\),\s*services\.loadAccountSignupIdentities/);
  assert.match(start, /\[services, ownerReady, loadAttempt, initialRole, initialWorkspaceId\]/);
  assert.match(start, /emailAuthSignInHref\(returnTo, "\/app", true\)/);
});

test("setup completion recovers only the current owner's exact profile and workspace", () => {
  const complete = start.slice(start.indexOf("  async function finishSetup("), start.indexOf("  if (stage.kind === \"loading\")"));
  assert.match(start, /const key = `\$\{role\}:\$\{profileId\}:\$\{revision\}`/);
  assert.match(complete, /await complete\(profileId, revision, requestId\)/);
  assert.match(complete, /catch \(error\) \{\s*if \(token !== checkToken\.current\) return;/);
  assert.match(complete, /services\.loadBrandResume\(review\.workspaceId\)\s*: services\.loadCreatorResume\(\)/);
  assert.match(complete, /resume\?\.kind === "brand_ready" && resume\.workspaceId === review\.workspaceId && resume\.profileId === profileId/);
  assert.match(complete, /resume\?\.kind === "creator_ready" && resume\.profileId === profileId/);
  assert.match(complete, /if \(!matches\) throw error;\s*\}\s*if \(token !== checkToken\.current\) return;\s*setStage/);
});

test("both review screens block navigation and editing while Finish setup is pending", () => {
  const creator = read("../src/components/onboarding/creator-review-step.tsx");
  const brand = read("../src/components/onboarding/brand-review-step.tsx");
  assert.match(creator, /className="brand-business__back"[^>]+disabled=\{finishing\}[^>]+onClick=\{onEditWork\}/);
  assert.match(brand, /className="brand-business__back"[^>]+disabled=\{finishing\}[^>]+onClick=\{onEditIntent\}/);
  for (const action of ["onEditBusiness", "onEditIntent"]) {
    assert.match(brand, new RegExp(`aria-label="Edit [^"]+" disabled=\\{finishing\\} onClick=\\{${action}\\}`));
  }
});

test("the Brand chooser persists and validates workspace selection across reloads", () => {
  assert.match(page, /!brandWorkspaceOnboardingReturnTo\(query\.workspace\)/);
  assert.match(page, /const workspaceId = query\.workspace\?\.toLowerCase\(\)/);
  assert.match(start, /onChoose=\{\(workspaceId\) => \{\s*const href = brandWorkspaceOnboardingReturnTo\(workspaceId\);\s*if \(href\) router\.push\(href\);/);
  assert.match(start, /!identities\.brands\.some\(\(\{ workspaceId \}\) => workspaceId === initialWorkspaceId\)[\s\S]*?otherWorkspaces: true/);
  assert.match(start, /stage\.otherWorkspaces\s*\? <Link href="\/onboarding\?role=brand">Choose another workspace/);
  assert.match(start, /identities\.role === "staff"\) \{\s*setStage\(\{ kind: "staff" \}\)/);
});
