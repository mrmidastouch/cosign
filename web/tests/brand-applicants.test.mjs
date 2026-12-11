import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import test from "node:test";
import {
  applicantBriefConfirmedForDecision, getBrandApplicantDetail,
  isBrandApplicantAccessError,
  listBrandApplicantPage, loadBrandApplicantBrief, markBrandApplicationUnderReview, signApplicantAvatar,
} from "../src/lib/supabase/brand-applicants.ts";

const campaignId = "11111111-1111-4111-8111-111111111111";
const creatorId = "22222222-2222-4222-8222-222222222222";
const firstId = "33333333-3333-4333-8333-333333333333";
const secondId = "44444444-4444-4444-8444-444444444444";
const applicantBrief = { campaign_id: campaignId, campaign_version: 2 };
const row = (id, at) => ({
  application_id: id, campaign_id: campaignId, campaign_version: 2,
  application_state: "submitted", pitch: null, submitted_at: at,
  creator_profile_id: creatorId, creator_handle: "creator_one",
  creator_display_name: "Creator One", creator_avatar_path: null,
  creator_bio: null, creator_experience: "Experienced",
  creator_niches: ["beauty"], creator_signature: ["editing"],
  creator_work_example_urls: ["https://example.com/work"],
  selected_accounts: [{ position: 1, platform: "tiktok_shop",
    display_handle: "@creator", state: "healthy",
    ownership_verified_at: "2026-09-25T10:00:00Z", last_synced_at: null }],
});

test("applicant reader sends scoped filters and a one-row lookahead cursor", async () => {
  const calls = [];
  const client = { rpc: async (name, args) => {
    calls.push({ name, args });
    return { data: [row(firstId, "2026-09-25T12:00:00Z"),
      row(secondId, "2026-09-25T11:00:00Z")], error: null };
  } };
  const page = await listBrandApplicantPage(client, campaignId, {
    version: 2, filter: "to_review", search: "Creator", limit: 1,
  });
  assert.deepEqual(page.applicants.map((item) => item.application_id), [firstId]);
  assert.deepEqual(page.nextCursor, {
    submittedAt: "2026-09-25T12:00:00Z", applicationId: firstId,
  });
  assert.deepEqual(calls, [{ name: "list_brand_applicants", args: {
    p_campaign_id: campaignId, p_campaign_version: 2, p_filter: "to_review",
    p_search: "Creator", p_before_at: null, p_before_id: null, p_limit: 2,
  } }]);
});

test("applicant reader includes prior published versions when no version filter is requested", async () => {
  const priorVersion = { ...row(firstId, "2026-09-25T12:00:00Z"), campaign_version: 1 };
  const calls = [];
  const client = { rpc: async (name, args) => {
    calls.push({ name, args });
    return { data: [priorVersion], error: null };
  } };
  const page = await listBrandApplicantPage(client, campaignId, { version: null });
  assert.equal(page.applicants[0]?.campaign_version, 1);
  assert.equal(calls[0]?.args.p_campaign_version, null);
});

test("accept requires the exact immutable brief version pinned to the application", () => {
  assert.equal(applicantBriefConfirmedForDecision(applicantBrief, "ready", campaignId, 2), true);
  assert.equal(applicantBriefConfirmedForDecision(applicantBrief, "loading", campaignId, 2), false);
  assert.equal(applicantBriefConfirmedForDecision(null, "ready", campaignId, 2), false);
  assert.equal(applicantBriefConfirmedForDecision(applicantBrief, "ready", campaignId, 3), false);
  assert.equal(applicantBriefConfirmedForDecision(applicantBrief, "ready",
    "55555555-5555-4555-8555-555555555555", 2), false);
});

test("Brand applicant brief reads UGC account rules from the application version", async () => {
  const workspaceId = "55555555-5555-4555-8555-555555555555";
  const ugc = {
    posting_model: "Creator posts to an existing account", required_platform: "instagram",
    usage_terms: null, revision_rounds: 0, creator_account_setup: "existing_account",
    follower_minimum: 1250, account_age_minimum: "6_months",
  };
  const data = {
    brand_memberships: { role: "owner", revoked_at: null },
    campaigns: { id: campaignId, brand_workspace_id: workspaceId, kind: "ugc", published_version: 3 },
    campaign_versions: { campaign_id: campaignId, version: 2, kind: "ugc", title: "Original UGC brief",
      deliverable_items: [], required_two_account_platforms: ["instagram"], due_at: null },
    campaign_ugc_details: ugc,
    campaign_examples: [],
  };
  const reads = [];
  const client = {
    auth: { getUser: async () => ({ data: { user: { id: creatorId } }, error: null }) },
    rpc: async (name) => name === "get_campaign_version_financial_terms"
      ? { data: [], error: null }
      : { data: [row(firstId, "2026-09-25T12:00:00Z")], error: null },
    from(table) {
      const filters = [];
      let columns;
      return {
        select(value) { columns = value; return this; },
        eq(field, value) { filters.push([field, value]); return this; },
        order() { return { data: data[table], error: null }; },
        maybeSingle() {
          reads.push({ table, filters });
          return { data: table === "campaign_ugc_details"
            ? Object.fromEntries(columns.split(",").map((column) => [column, ugc[column]]))
            : data[table], error: null };
        },
      };
    },
  };
  const result = await loadBrandApplicantBrief(client, campaignId, workspaceId, firstId, 2, creatorId);
  assert.deepEqual(result.ugc, ugc);
  assert.deepEqual(reads.find(({ table }) => table === "campaign_ugc_details")?.filters,
    [["campaign_id", campaignId], ["version", 2]]);
});

test("review transition requires a server-confirmed state response", async () => {
  const client = { rpc: async () => ({ data: "submitted", error: null }) };
  await assert.rejects(markBrandApplicationUnderReview(client, {
    applicationId: firstId, brandWorkspaceId: campaignId, campaignVersion: 2,
    expectedState: "submitted", requestId: secondId,
  }), /not confirmed by the server/);
});

test("invalid search, cursor, version, and page limit never reach the RPC", async () => {
  let calls = 0;
  const client = { rpc: async () => { calls++; return { data: [], error: null }; } };
  await assert.rejects(listBrandApplicantPage(client, campaignId, { search: " creator" }),
    /Invalid Brand applicant/);
  await assert.rejects(listBrandApplicantPage(client, campaignId, { version: 0 }),
    /Invalid Brand applicant/);
  await assert.rejects(listBrandApplicantPage(client, campaignId, { limit: 50 }),
    /Invalid Brand applicant/);
  await assert.rejects(listBrandApplicantPage(client, campaignId, { before: {
    submittedAt: "not a date", applicationId: firstId,
  } }), /Invalid Brand applicant/);
  assert.equal(calls, 0);
});

test("unexpected campaign or unscoped account evidence fails closed", async () => {
  const client = { rpc: async () => ({
    data: [{ ...row(firstId, "2026-09-25T12:00:00Z"),
      campaign_id: "55555555-5555-4555-8555-555555555555" }], error: null,
  }) };
  await assert.rejects(listBrandApplicantPage(client, campaignId), /not confirmed/);
  client.rpc = async () => ({
    data: [{ ...row(firstId, "2026-09-25T12:00:00Z"),
      selected_accounts: [{ position: 1, platform: "unknown" }] }], error: null,
  });
  await assert.rejects(listBrandApplicantPage(client, campaignId), /not confirmed/);
  client.rpc = async () => ({
    data: [row(firstId, "2026-09-25T12:00:00Z")], error: null,
  });
  await assert.rejects(listBrandApplicantPage(client, campaignId, { version: 3 }),
    /not confirmed/);
});

test("avatar signing accepts only the published Creator's own profile path", async () => {
  const calls = [];
  const client = { storage: { from: (bucket) => {
    calls.push(bucket);
    return { createSignedUrl: async (name, ttl) => {
      calls.push([name, ttl]);
      return { data: { signedUrl: "https://signed.example/avatar" }, error: null };
    } };
  } } };
  const applicant = row(firstId, "2026-09-25T12:00:00Z");
  assert.equal(await signApplicantAvatar(client, { ...applicant,
    creator_avatar_path: `public-profile-media/${creatorId}/${firstId}.jpg`,
  }), "https://signed.example/avatar");
  assert.deepEqual(calls, ["public-profile-media", [`${creatorId}/${firstId}.jpg`, 300]]);
  assert.equal(await signApplicantAvatar(client, { ...applicant,
    creator_avatar_path: `public-profile-media/${campaignId}/${firstId}.jpg`,
  }), null);
  assert.equal(await signApplicantAvatar(client, { ...applicant, creator_handle: null,
    creator_avatar_path: `public-profile-media/${creatorId}/${firstId}.jpg`,
  }), null);
  assert.equal(calls.length, 2);
});

test("exact applicant detail requests only the selected application", async () => {
  const calls = [];
  const detail = row(firstId, "2026-09-25T12:00:00Z");
  const client = { rpc: async (name, args) => {
    calls.push({ name, args });
    return { data: [detail], error: null };
  } };
  assert.deepEqual(await getBrandApplicantDetail(client, campaignId, firstId), detail);
  assert.deepEqual(calls, [{ name: "get_brand_applicant", args: {
    p_application_id: firstId, p_campaign_id: campaignId,
  } }]);
  await assert.rejects(getBrandApplicantDetail(client, campaignId, "bad"), /Invalid/);
  assert.equal(calls.length, 1);
  client.rpc = async () => ({ data: [row(secondId, detail.submitted_at)], error: null });
  await assert.rejects(getBrandApplicantDetail(client, campaignId, firstId), /not confirmed/);
  client.rpc = async () => ({ data: [], error: null });
  assert.equal(await getBrandApplicantDetail(client, campaignId, firstId), null);
});

test("applicant access failures are recognized so private rows can be cleared", () => {
  for (const code of ["42501", "28000", "PGRST301", "PGRST302", "PGRST303"]) {
    assert.equal(isBrandApplicantAccessError({ code }), true, code);
  }
  for (const code of ["PGRST202", "P0001", "55000", "network"]) {
    assert.equal(isBrandApplicantAccessError({ code }), false, code);
  }
  assert.equal(isBrandApplicantAccessError(new Error("offline")), false);
  assert.equal(isBrandApplicantAccessError(null), false);
});

test("a refreshed filtered queue reconciles the open detail through its exact authorized read", async () => {
  const source = await readFile(new URL(
    "../src/components/brand/brand-applicants.tsx", import.meta.url,
  ), "utf8");
  assert.match(source, /await reconcileSelectedApplicant\(\);/,
    "Both a refreshed first page and a loaded next page reconcile an open application.");
  assert.equal((source.match(/await reconcileSelectedApplicant\(\);/g) ?? []).length, 2);
  assert.match(source,
    /withOwner\(\(ownerClient\) => getBrandApplicantDetail\(ownerClient, campaignId, applicationId\)\)/,
    "The exact application RPC refreshes filtered-out or paged-out detail.");
  assert.match(source, /requestContextRef\.current !== context/,
    "Responses from a previous owner, workspace, or campaign are discarded.");
  assert.match(source,
    /const requestContext = `\$\{userId\}:\$\{workspaceId\}:\$\{campaignId\}`/,
    "Refresh reconciliation is bound to the server-validated Brand session context.");
  assert.match(source, /generation\.current !== currentGeneration/,
    "A stale detail response cannot overwrite a newer list refresh.");
  assert.match(source, /selectedRef\.current !== selectionAtRequest/,
    "A detail response cannot overwrite a decision confirmed while it was in flight.");
  assert.match(source, /if \(!current \|\| current\.campaign_id !== campaignId/,
    "A missing or cross-campaign detail closes the stale sheet.");
  assert.match(source, /current\.campaign_id !== campaignId\.toLowerCase\(\)/,
    "UUID case normalization does not reject the same campaign.");
  assert.match(source, /if \(cause instanceof OwnerSessionMismatchError \|\| isBrandApplicantAccessError\(cause\)\) \{\s*clearApplicantAccess\(\);/,
    "Auth or membership revocation clears private rows and closes the sheet.");
  assert.match(source, /Could not refresh this application\. Showing the last confirmed details\./,
    "Transient errors retain the last confirmed details with an explicit status.");
});
