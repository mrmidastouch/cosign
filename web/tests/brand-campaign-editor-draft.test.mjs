import assert from "node:assert/strict";
import test from "node:test";
import { readFile } from "node:fs/promises";
import {
  applyLaterCampaignDraftEdits, brandCampaignEditorDraftKey, clearBrandCampaignEditorDraft,
  loadBrandCampaignEditorDraft, loadPendingBrandCampaignSave, parseBrandCampaignEditorDraft,
  rebaseBrandCampaignEditorDraft, sameCampaignDraftForm, saveBrandCampaignEditorDraft,
  storePendingBrandCampaignSave,
} from "../src/lib/brand-campaign-editor-draft.ts";
import { saveInputFromForm } from "../src/lib/campaign-draft-form.ts";

const userId = "11111111-1111-4111-8111-111111111111";
const workspaceId = "22222222-2222-4222-8222-222222222222";
const campaignId = "33333333-3333-4333-8333-333333333333";
const scope = { userId, workspaceId, campaignId };

class MemoryStorage {
  values = new Map();
  getItem(key) { return this.values.get(key) ?? null; }
  setItem(key, value) { this.values.set(key, value); }
  removeItem(key) { this.values.delete(key); }
}

function form(overrides = {}) {
  return {
    kind: "ugc", title: "Spring campaign", brief: "Create two short videos.",
    requirements: "", deliverablesSummary: "Two vertical videos.",
    deliverableItems: [{ id: "44444444-4444-4444-8444-444444444444",
      title: "Video one", instructions: "Show the product in use." }],
    requiredTwoAccountPlatforms: [], rightsSummary: "", accountRequirements: "",
    flatPay: "250", currencyCode: "USD", commissionTerms: "", productTerms: "",
    reimbursementTerms: "", dueAt: "", examples: [{ url: "", note: "" },
      { url: "", note: "" }, { url: "", note: "" }], productName: "",
    shopProductUrl: "", productVideoUrl: "", productImagePaths: [], postingModel: "Creator posts",
    requiredPlatform: "Instagram", usageTerms: "Organic use for 90 days.",
    revisionRounds: "1", creatorAccountSetup: "", followerMinimum: "", accountAgeMinimum: "",
    creativeScope: "", plannedAdBudget: "",
    adBudgetCurrencyCode: "USD", ...overrides,
  };
}

test("Brand drafts remain scoped to an editor and preserve the saved base for version recovery", () => {
  const storage = new MemoryStorage();
  const base = form();
  const draft = form({ title: "Unsaved title" });
  saveBrandCampaignEditorDraft(storage, scope, 3, draft, base);
  assert.equal(brandCampaignEditorDraftKey(scope),
    `cosign:brand-campaign-draft:v1:${userId}:${workspaceId}:${campaignId}`);
  assert.deepEqual(loadBrandCampaignEditorDraft(storage, scope, base), { version: 3, form: draft, base });
  assert.equal(loadBrandCampaignEditorDraft(storage,
    { ...scope, userId: "55555555-5555-4555-8555-555555555555" }, base), null);
  assert.equal(loadBrandCampaignEditorDraft(storage, scope, form({ brief: "New brief" })).version, 3);
  assert.ok(storage.getItem(brandCampaignEditorDraftKey(scope)),
    "a newer server draft leaves the old tab's unsaved work available for review");
});

test("malformed, wrong-format, and oversized local drafts are rejected", () => {
  assert.equal(parseBrandCampaignEditorDraft("{bad json", form()), null);
  assert.equal(parseBrandCampaignEditorDraft(JSON.stringify({ version: 3, form: form() }), form({ kind: "meta_ads" })), null);
  assert.equal(parseBrandCampaignEditorDraft(JSON.stringify({ version: 3,
    form: form({ deliverableItems: Array.from({ length: 51 }, (_, index) => ({
      id: `${String(index + 10).padStart(8, "0")}-4444-4444-8444-444444444444`,
      title: "Item", instructions: "",
    })) }) }), form()), null);
  assert.equal(parseBrandCampaignEditorDraft(JSON.stringify({ version: 0, form: form() }), form()), null);
  assert.equal(parseBrandCampaignEditorDraft("x".repeat(2_000_001), form()), null);
});

test("recovery keeps non-overlapping changes and does not duplicate a confirmed edit", () => {
  const base = form();
  const local = form({ title: "My campaign name" });
  const latest = form({ brief: "Teammate's updated brief" });
  const recovered = rebaseBrandCampaignEditorDraft({ version: 3, form: local, base }, latest);
  assert.deepEqual(recovered.conflicts, []);
  assert.deepEqual(recovered.automaticEdits, [{ label: "Campaign name", fields: [
    { label: "Campaign name", mine: "My campaign name", saved: "Spring campaign" },
  ] }]);
  assert.equal(recovered.form.title, local.title);
  assert.equal(recovered.form.brief, latest.brief);
  assert.notEqual(recovered.form, latest);
  const alreadySaved = rebaseBrandCampaignEditorDraft({ version: 3, form: local, base }, local);
  assert.deepEqual(alreadySaved.conflicts, []);
  assert.deepEqual(alreadySaved.automaticEdits, []);
  assert.equal(sameCampaignDraftForm(alreadySaved.form, local), true);
});

test("overlapping edits need separate choices and keep related money and eligibility values together", () => {
  const base = form({ creatorAccountSetup: "existing_account", accountAgeMinimum: "none", followerMinimum: "100" });
  const local = { ...base, title: "My title", flatPay: "500", followerMinimum: "400" };
  const latest = { ...base, title: "Saved title", currencyCode: "CAD", creatorAccountSetup: "new_account",
    accountAgeMinimum: "", requiredPlatform: "TikTok" };
  const draft = { version: 3, form: local, base };
  const unresolved = rebaseBrandCampaignEditorDraft(draft, latest);
  assert.deepEqual(unresolved.conflicts.map(({ label }) => label), [
    "Campaign name", "Flat payout", "Creator eligibility",
  ]);
  assert.equal(sameCampaignDraftForm(unresolved.form, latest), true);
  const resolved = rebaseBrandCampaignEditorDraft(draft, latest, {
    "Campaign name": "saved", "Flat payout": "mine", "Creator eligibility": "mine",
  });
  assert.equal(resolved.form.title, latest.title);
  assert.equal(resolved.form.flatPay, "500");
  assert.equal(resolved.form.currencyCode, "USD");
  assert.equal(resolved.form.followerMinimum, "400");
  assert.equal(resolved.form.creatorAccountSetup, "existing_account");
  assert.equal(resolved.form.requiredPlatform, "Instagram");
});

test("older stored drafts retain their edits and use the live defaults for fields they did not have", () => {
  const stored = form({ title: "My old local edit" });
  delete stored.creatorAccountSetup;
  delete stored.followerMinimum;
  delete stored.accountAgeMinimum;
  const latest = form({ creatorAccountSetup: "existing_account", followerMinimum: "400", accountAgeMinimum: "6_months" });
  const draft = parseBrandCampaignEditorDraft(JSON.stringify({ version: 3, form: stored }), latest);
  assert.equal(draft.base, null);
  assert.equal(draft.form.followerMinimum, "400");
  const review = rebaseBrandCampaignEditorDraft(draft, latest);
  assert.deepEqual(review.conflicts.map(({ label }) => label), ["Campaign name"]);
  assert.equal(review.form.title, latest.title);
});

test("a pending request keeps its prepared deadline and original permission scope", () => {
  const storage = new MemoryStorage();
  const requestId = "55555555-5555-4555-8555-555555555555";
  const submitted = form({ requiredPlatform: "", dueAt: "2030-06-12T12:30" });
  const payload = saveInputFromForm(campaignId, 2, requestId, submitted);
  const attempt = { input: { form: submitted, payload }, expectedVersion: 2, requestId };
  storePendingBrandCampaignSave(storage, scope, attempt, true);
  assert.deepEqual(loadPendingBrandCampaignSave(storage, scope, "ugc"), attempt);
  assert.equal(loadPendingBrandCampaignSave(storage, { ...scope, mode: "assigned" }, "ugc"), null);
  assert.equal(loadPendingBrandCampaignSave(storage, { ...scope, userId: requestId }, "ugc"), null);
  storePendingBrandCampaignSave(storage, scope, { ...attempt, requestId: userId }, false);
  assert.deepEqual(loadPendingBrandCampaignSave(storage, scope, "ugc"), attempt);
  storePendingBrandCampaignSave(storage, scope, attempt, false);
  assert.equal(loadPendingBrandCampaignSave(storage, scope, "ugc"), null);
});

test("only later local edits supersede the confirmed server form for the same version", () => {
  const submitted = form({ title: "  Name  ", dueAt: "2030-06-12T12:30" });
  const saved = { ...submitted, title: "Name", dueAt: "2030-06-12T08:30" };
  const local = { ...submitted, brief: "Later edit" };
  assert.deepEqual(applyLaterCampaignDraftEdits(local, submitted, saved),
    { ...saved, brief: "Later edit" });
});

test("recovered campaign edits can be discarded and successful server saves clear the local draft", async () => {
  const storage = new MemoryStorage();
  saveBrandCampaignEditorDraft(storage, scope, 3, form(), form());
  clearBrandCampaignEditorDraft(storage, scope);
  assert.equal(storage.getItem(brandCampaignEditorDraftKey(scope)), null);
  const editor = await readFile(new URL(
    "../src/components/brand/brand-campaign-editor.tsx", import.meta.url,
  ), "utf8");
  const page = await readFile(new URL(
    "../src/app/brand/campaigns/[id]/edit/page.tsx", import.meta.url,
  ), "utf8");
  assert.match(page, /userId=\{data\.user\.id\}/);
  assert.match(editor, /loadBrandCampaignEditorDraft\(storage, draftScope/);
  assert.match(editor, /saveBrandCampaignEditorDraft\(window\.sessionStorage, draftScope, version, form, lastSaved\)/);
  assert.match(editor, /clearBrandCampaignEditorDraft\(window\.sessionStorage, draftScope\)/);
  assert.match(editor, />Discard restored edits</);
  assert.match(editor, /setLastSaved\(result\.savedInput\.form\)/);
  assert.match(editor, /conflicts\.some\(\(\{ label \}\) => !recoveryChoices\[label\]\)/);
  assert.doesNotMatch(editor, /Unsaved campaign edits will be lost/);
});

test("changing owner, workspace, campaign, or permission remounts the scoped editor session", async () => {
  const editor = await readFile(new URL(
    "../src/components/brand/brand-campaign-editor.tsx", import.meta.url,
  ), "utf8");
  assert.match(editor, /const scopeKey = `\$\{userId\}:\$\{workspaceId\}:\$\{snapshot\.campaign\.id\}:\$\{editMode\}`/);
  assert.match(editor, /return <BrandCampaignEditorSession key=\{`\$\{scopeKey\}:\$\{snapshot\.version\.version\}`\} \{\.\.\.props\} client=\{client\} \/>/);
  assert.match(editor, /function BrandCampaignEditorSession\(/);
  assert.match(editor, /const \[form, setForm\] = useState<CampaignDraftForm>\(initial\)/);
});

test("mounted campaign pages remove the protected view after account or permission changes", async () => {
  const [boundary, editor, overviewRoute, editRoute] = await Promise.all([
    "../src/components/brand/brand-campaign-access-boundary.tsx",
    "../src/components/brand/brand-campaign-editor.tsx",
    "../src/app/brand/campaigns/[id]/page.tsx",
    "../src/app/brand/campaigns/[id]/edit/page.tsx",
  ].map((path) => readFile(new URL(path, import.meta.url), "utf8")));

  assert.match(boundary, /client\.auth\.onAuthStateChange/);
  assert.match(boundary, /findAssignedBrandCampaignSummary\(ownerClient, workspaceId, campaignId\)/);
  assert.match(boundary, /canViewBudget && assignment\.budget_visible !== true/);
  assert.match(boundary, /if \(!accessLost\) return children/);
  assert.match(overviewRoute, /<BrandCampaignAccessBoundary[\s\S]*?canViewBudget=\{canViewBudget\}[\s\S]*?<BrandCampaignOverview/);
  assert.match(editRoute, /<BrandCampaignAccessBoundary[\s\S]*?workspaceOwner=\{workspaceOwner\} canEdit[\s\S]*?<BrandCampaignEditor/);
  assert.match(editor, /runWithOwnerAccess\(client, userId, \(owner\) => saveCampaignDraft\(owner, input\)\)/);
});

test("a delegated editor does not restore an owner's private form draft", () => {
  const storage = new MemoryStorage();
  saveBrandCampaignEditorDraft(storage, scope, 3, form(), form());
  const assigned = { ...scope, mode: "assigned" };
  assert.notEqual(brandCampaignEditorDraftKey(assigned), brandCampaignEditorDraftKey(scope));
  assert.equal(loadBrandCampaignEditorDraft(storage, assigned, form()), null);
});
