const assert = require("node:assert/strict");
const path = require("node:path");
const test = require("node:test");

const {
  DraftConfirmationError,
  DraftConflictError,
  ensureBrandDraft,
  ensureCreatorDraft,
} = require(path.join(
  process.env.COSIGN_DRAFT_TEST_BUILD_DIR,
  "lib/supabase/onboarding-drafts.js",
));

function fakeClient({ reads, insertError = null, insertedDraft = null, userId = "owner-1" }) {
  const calls = [];
  let readIndex = 0;
  return {
    calls,
    client: {
      auth: { getUser: async () => ({ data: { user: userId ? { id: userId } : null }, error: null }) },
      from(table) {
        const query = {
          select() { return query; },
          eq() { return query; },
          insert(payload) { calls.push({ table, payload }); return query; },
          async maybeSingle() {
            calls.push({ table, read: readIndex });
            return { data: reads[readIndex++] ?? null, error: null };
          },
          async single() { return { data: insertedDraft, error: insertError }; },
        };
        return query;
      },
    },
  };
}

test("existing creator draft is reused without overwriting its saved position", async () => {
  const draft = { profile_id: "creator-1", current_screen: "CON-ONB-003", revision: 4, niches: ["beauty"] };
  const { client, calls } = fakeClient({ reads: [draft] });
  assert.equal(await ensureCreatorDraft(client, "creator-1"), draft);
  assert.equal(calls.filter(({ payload }) => payload).length, 0);
});

test("new brand identity receives an owner-scoped first draft", async () => {
  const created = { profile_id: "brand-1", current_screen: "BR-ONB-001", revision: 1 };
  const { client, calls } = fakeClient({ reads: [null], insertedDraft: created });
  assert.equal(await ensureBrandDraft(client, "brand-1"), created);
  const insert = calls.find(({ payload }) => payload);
  assert.equal(insert.table, "brand_onboarding_drafts");
  assert.deepEqual(insert.payload, {
    profile_id: "brand-1", owner_user_id: "owner-1", current_screen: "BR-ONB-001",
    logo_path: null, work_email: null, website: null, phone: null,
    years_in_business: null, industry: null, about: null,
    campaign_types: [], partnership_goal: null,
  });
});

test("a concurrent insert is resolved by reading the winning draft", async () => {
  const raced = { profile_id: "creator-1", current_screen: "CON-ONB-002", revision: 2 };
  const { client, calls } = fakeClient({ reads: [null, raced], insertError: { code: "23505" } });
  assert.equal(await ensureCreatorDraft(client, "creator-1"), raced);
  assert.equal(calls.filter(({ read }) => read !== undefined).length, 2);
});

test("an unresolved insert conflict is reported instead of inventing progress", async () => {
  const { client } = fakeClient({ reads: [null, null], insertError: { code: "23505" } });
  await assert.rejects(ensureBrandDraft(client, "brand-1"), DraftConflictError);
});

test("unrelated save errors are not concealed by a reload", async () => {
  const failure = new Error("database unavailable");
  const { client, calls } = fakeClient({ reads: [null], insertError: failure });
  await assert.rejects(ensureCreatorDraft(client, "creator-1"), failure);
  assert.equal(calls.filter(({ read }) => read !== undefined).length, 1);
});

test("a mismatched returned draft cannot advance onboarding", async () => {
  const { client } = fakeClient({
    reads: [null],
    insertedDraft: { profile_id: "other-profile", current_screen: "BR-ONB-001", revision: 1 },
  });
  await assert.rejects(ensureBrandDraft(client, "brand-1"), DraftConfirmationError);
});
