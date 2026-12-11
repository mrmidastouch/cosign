import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import { BrandTeamOwnerFence } from "../src/lib/brand-team-owner-fence.ts";

const component = readFileSync(new URL("../src/components/brand/brand-team.tsx", import.meta.url), "utf8");
const service = readFileSync(new URL("../src/lib/supabase/brand-team.ts", import.meta.url), "utf8");
const route = readFileSync(new URL("../src/app/app/(brand-team-invite)/brand/team/page.tsx", import.meta.url), "utf8");
const profile = readFileSync(new URL("../src/components/profile/profile-editor.tsx", import.meta.url), "utf8");
const auth = readFileSync(new URL("../src/components/auth/email-auth-screen.tsx", import.meta.url), "utf8");
const callback = readFileSync(new URL("../src/app/auth/callback/route.ts", import.meta.url), "utf8");
const css = readFileSync(new URL("../src/components/brand/brand-team.module.css", import.meta.url), "utf8");

test("Brand Team is reachable from Brand account settings and accepts only workspace-scoped routes", () => {
  assert.match(profile, /Team members<\/Link>/);
  assert.match(profile, /\/app\/brand\/team\?workspace=\$\{encodeURIComponent\(workspaceId\)\}/);
  assert.match(route, /if \(!workspace \|\| !uuid\.test\(workspace\)\) notFound\(\)/);
  assert.match(route, /BrandTeamPage key=\{workspace\.toLowerCase\(\)\}/);
});

test("invite token is read from the fragment, stored per tab, then removed from the address", () => {
  assert.match(component, /window\.location\.hash\.slice\(1\)/);
  assert.match(component, /sessionStorage\.setItem\(storageKey, fragmentToken\)/);
  assert.match(component, /window\.history\.replaceState\(null, "", `\$\{window\.location\.pathname\}\$\{window\.location\.search\}`\)/);
  assert.match(service, /body: \{ action: "accept", token \}/);
  assert.doesNotMatch(component, /searchParams\.set\("token"/);
});

test("owner tools surface email delivery, legacy roles, and safe last-owner errors", () => {
  assert.match(component, /listBrandWorkspaceTeam\(client, workspaceId\)/);
  assert.match(component, /delivery_failed/);
  assert.match(component, /Email delivery failed\. Send a new invitation to retry\./);
  assert.match(component, /entry\.role === "owner"[\s\S]*?Make member[\s\S]*?Make owner/);
  assert.match(component, /roleTitle\(ownMembership\.role\)/);
  assert.match(component, /This account has legacy editor access/);
  assert.match(service, /Only an active workspace owner can manage team access/);
});

test("invitation signup returns through the verified team path, without placing token in query", () => {
  assert.match(auth, /const signupReturnTo = resolveEmailSignupReturnTo\(returnTo\)[\s\S]*?callback\.searchParams\.set\("next", signupReturnTo\)/);
  assert.match(callback, /: resolveEmailSignupReturnTo\(returnTo\)/);
  assert.match(component, /mode: "signup", role: "brand", next: teamPath/);
  assert.doesNotMatch(component, /next:.*pendingToken/);
});

test("team actions remain usable on narrow screens and expose status to assistive tech", () => {
  assert.match(component, /aria-busy=\{view === "checking" \|\| sending \|\| busyEntry !== null\}/);
  assert.match(component, /role="alert"/);
  assert.match(component, /role="status"/);
  assert.match(css, /@media \(max-width: 620px\)/);
  assert.match(css, /\.inviteControls \{ flex-direction: column; \}/);
  assert.match(css, /\.row \{ align-items: flex-start; flex-direction: column;/);
});

test("Brand Team clears the prior workspace view and invalidates reads after owner changes", () => {
  assert.match(component, /const ownerChanged = ownerFence\.current\.setOwner\(normalizedActor\?\.id \?\? null\)/);
  assert.match(component, /generation\.current \+= 1;\s*setEntries\(\[\]\); setOwnMembership\(null\)/);
  assert.match(component, /setView\(normalizedActor \? "checking" : "signed_out"\)/);
  assert.match(component, /const isCurrent = \(\) => request === generation\.current\s*&& ownerFence\.current\.isCurrent\(ownerRead\)/);
});

test("late invite and roster actions cannot update a different Brand owner session", () => {
  assert.match(component, /function beginOwnerAction\(\)[\s\S]*?ownerFence\.current\.begin\(actor\.id\)/);
  assert.match(component, /function isCurrentOwnerAction\(read: BrandTeamOwnerRead\)[\s\S]*?ownerFence\.current\.isCurrent\(read, actor\.id\)/);
  assert.match(component, /if \(!isCurrentOwnerAction\(ownerRead\)\) return;/);
  assert.match(component, /if \(isCurrentOwnerAction\(ownerRead\)\) \{\s*setSending\(false\)/);
});

test("Brand Team rechecks mounted permissions and clears privileged work when access changes", () => {
  assert.match(component, /runWithOwnerAccess\(client, ownerRead\.ownerId,[\s\S]*?readOwnMembership\(ownerClient, workspaceId/);
  assert.match(component, /view === nextView && \(nextView === "no_access" \|\| ownRole === role\)\) return;/);
  assert.match(component, /ownerFence\.current\.invalidate\(\);\s*clearTeamActions\(\);\s*await loadTeam\(null\)/);
  assert.match(component, /startVisibleOnlineRefreshPoll\(refreshAccess\)/);
  assert.match(component, /window\.addEventListener\("online", refreshAccess\)/);
  assert.match(component, /const visibleWorkspaceName = view === "signed_out" \|\| view === "no_access" \|\| view === "invite_error"/);
});

test("accepting a team invitation continues into the new member access view", () => {
  const acceptedNotice = component.indexOf('setNotice("Invitation accepted. This account now has access to the Brand workspace.")');
  const rosterRead = component.indexOf("const roster = await listBrandWorkspaceTeam(client, workspaceId)");
  assert.ok(acceptedNotice >= 0 && rosterRead > acceptedNotice);
  const afterAccept = component.slice(acceptedNotice, component.indexOf("} catch (error)", acceptedNotice));
  assert.doesNotMatch(afterAccept, /return;/);
});

test("uncertain member access saves retain their inputs and request for the same owner", () => {
  assert.match(component, /accessAttempt\.current\?\.draft === draft\s*\? accessAttempt\.current : \{ draft, requestId: requestId\(\) \}/);
  assert.match(component, /runWithOwnerAccess\(client, ownerRead\.ownerId,[\s\S]*?saveBrandWorkspaceMemberAccess\(ownerClient,[\s\S]*?requestId: attempt\.requestId/);
  assert.match(component, /accessAttempt\.current = null; inviteAttempt\.current = null/);
  assert.match(component, /<fieldset[^>]+disabled=\{accessSaving \|\| accessNeedsConfirmation\}/);
  assert.match(component, /accessNeedsConfirmation \? "Check save status" : "Save access"/);
});

test("Brand Team owner reads survive token refresh and invalidate on sign-out or account switch", () => {
  const first = "11111111-1111-4111-8111-111111111111";
  const second = "22222222-2222-4222-8222-222222222222";
  const fence = new BrandTeamOwnerFence();
  assert.equal(fence.begin(), null);
  assert.equal(fence.setOwner(first), true);
  const firstRead = fence.begin(first);
  assert.ok(firstRead);
  assert.equal(fence.isCurrent(firstRead, first), true);
  assert.equal(fence.setOwner(first.toUpperCase()), false);
  assert.equal(fence.isCurrent(firstRead, first), true);
  assert.equal(fence.begin(second), null);
  assert.equal(fence.setOwner(second), true);
  assert.equal(fence.isCurrent(firstRead, first), false);
  assert.equal(fence.setOwner(null), true);
  assert.equal(fence.begin(first), null);
});

test("same-account permission changes invalidate only the previous work generation", () => {
  const owner = "11111111-1111-4111-8111-111111111111";
  const fence = new BrandTeamOwnerFence();
  fence.setOwner(owner);
  const previous = fence.begin(owner);
  assert.ok(previous);
  fence.invalidate();
  assert.equal(fence.currentOwnerId, owner);
  assert.equal(fence.isCurrent(previous), false);
  assert.equal(fence.isCurrent(fence.begin(owner)), true);
});
