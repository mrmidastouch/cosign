const assert = require("node:assert/strict");
const path = require("node:path");
const test = require("node:test");

const {
  DraftConfirmationError,
  DraftConflictError,
  OnboardingCompletionConflictError,
  completeBrandOnboarding,
  completeCreatorOnboarding,
  ensureBrandDraft,
  ensureCreatorDraft,
  loadBrandWorkEmailVerification,
} = require(path.join(
  process.env.COSIGN_DRAFT_TEST_BUILD_DIR,
  "lib/supabase/onboarding-drafts.js",
));

function fakeClient({ reads = [], insertError = null, insertedDraft = null,
  userId = "owner-1", rpcData = null, rpcError = null }) {
  const calls = [];
  let readIndex = 0;
  return {
    calls,
    client: {
      auth: { getUser: async () => ({ data: { user: userId ? { id: userId } : null }, error: null }) },
      async rpc(name, params) {
        calls.push({ rpc: name, params });
        return { data: rpcData, error: rpcError };
      },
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

test("creator completion sends the saved revision and stable request ID", async () => {
  const { client, calls } = fakeClient({ rpcData: "creator-1" });
  const requestId = "request-creator-1";
  assert.equal(await completeCreatorOnboarding(client, "creator-1", 7, requestId), "creator-1");
  assert.deepEqual(calls, [{
    rpc: "complete_creator_onboarding_web",
    params: { p_profile_id: "creator-1", p_expected_revision: 7, p_request_id: requestId },
  }]);
});

test("brand completion requires a saved revision and confirms the exact profile", async () => {
  const invalidRevision = fakeClient({ rpcData: "brand-1" });
  await assert.rejects(completeBrandOnboarding(invalidRevision.client, "brand-1", 0, "request-brand-1"), /Save the latest/);
  assert.equal(invalidRevision.calls.length, 0);

  const mismatchedProfile = fakeClient({ rpcData: "other-brand" });
  await assert.rejects(completeBrandOnboarding(mismatchedProfile.client, "brand-1", 4, "request-brand-1"), /unexpected profile/);
  assert.deepEqual(mismatchedProfile.calls, [{
    rpc: "complete_brand_onboarding_web",
    params: { p_profile_id: "brand-1", p_expected_revision: 4, p_request_id: "request-brand-1" },
  }]);
});

test("stale or concurrently completed onboarding reloads instead of trapping the owner", async () => {
  const staleRevision = fakeClient({
    rpcError: { code: "40001", message: "onboarding_draft_changed" },
  });
  await assert.rejects(
    completeBrandOnboarding(staleRevision.client, "brand-1", 4, "request-brand-1"),
    OnboardingCompletionConflictError,
  );

  const translated = fakeClient({ rpcError: { code: "P0001", message: "onboarding_draft_changed" } });
  await assert.rejects(
    completeCreatorOnboarding(translated.client, "creator-1", 5, "request-creator-1"),
    OnboardingCompletionConflictError,
  );
  const unrelatedApplicationError = { code: "P0001", message: "another_failure" };
  const unrelatedApplicationFailure = fakeClient({ rpcError: unrelatedApplicationError });
  await assert.rejects(
    completeCreatorOnboarding(unrelatedApplicationFailure.client, "creator-1", 5, "request-creator-2"),
    (error) => error === unrelatedApplicationError,
  );

  const completedElsewhere = fakeClient({
    rpcError: { code: "23505", message: "onboarding_already_complete" },
  });
  await assert.rejects(
    completeCreatorOnboarding(completedElsewhere.client, "creator-1", 5, "request-creator-1"),
    OnboardingCompletionConflictError,
  );

  const unrelated = { code: "23505", message: "unrelated_unique_constraint" };
  const unrelatedFailure = fakeClient({ rpcError: unrelated });
  await assert.rejects(
    completeBrandOnboarding(unrelatedFailure.client, "brand-1", 4, "request-brand-2"),
    (error) => error === unrelated,
  );
});

test("missing conflict-safe completion RPC does not fall back to the retrying legacy RPC", async () => {
  const failure = { code: "PGRST202", message: "function not found" };
  const { client, calls } = fakeClient({ rpcError: failure });
  await assert.rejects(
    completeCreatorOnboarding(client, "creator-1", 5, "request-creator-1"),
    (error) => error === failure,
  );
  assert.deepEqual(calls.map(({ rpc }) => rpc), ["complete_creator_onboarding_web"]);
});

test("Brand email verification accepts only the server-confirmed boolean", async () => {
  const { client, calls } = fakeClient({ rpcData: true });
  assert.equal(await loadBrandWorkEmailVerification(client, "brand-1"), true);
  assert.deepEqual(calls, [{
    rpc: "brand_work_email_is_verified", params: { p_profile_id: "brand-1" },
  }]);
  const malformed = fakeClient({ rpcData: "true" });
  await assert.rejects(loadBrandWorkEmailVerification(malformed.client, "brand-1"), /could not be confirmed/);
  const failed = fakeClient({ rpcError: new Error("database unavailable") });
  await assert.rejects(loadBrandWorkEmailVerification(failed.client, "brand-1"), /database unavailable/);
});
