import assert from "node:assert/strict";
import test from "node:test";
import {
  linkMyCreatorCampaignPost, listBrandCampaignPostLinks, listMyCreatorCampaignPosts,
  readCreatorCampaignPostLinkReceipt, refreshMyCampaignPostFeed,
} from "../src/lib/supabase/campaign-post-tracking.ts";
import {
  clearCampaignPostLink, pinCampaignPostLink, readPendingCampaignPostLinks,
} from "../src/lib/campaign-post-link-attempt.ts";

const deal = "11111111-1111-4111-8111-111111111111";
const connection = "22222222-2222-4222-8222-222222222222";
const requestID = "33333333-3333-4333-8333-333333333333";
const date = "2026-11-25T10:00:00Z";
const video = "QwErTy12345";
const row = {
  deal_id: deal, connection_id: connection, account_display_name: "Selected channel",
  connection_state: "connected", has_video_list_scope: true, sync_state: "ready", last_success_at: date,
  provider: "youtube", provider_content_title: "Verified product video", provider_content_id: video,
  provider_content_url: `https://www.youtube.com/watch?v=${video}`,
  published_at: date, linked_at: null, is_late: false, is_in_latest_sync: true,
};

test("an exact campaign post receipt uses the original request for every supported provider", async () => {
  for (const [platform, id, url] of [
    ["youtube", video, row.provider_content_url],
    ["instagram", "1234567", "https://www.instagram.com/p/fixture/"],
    ["tiktok", "6543210", "https://www.tiktok.com/@fixture/video/6543210"],
  ]) {
    const input = { dealID: deal, connectionID: connection, contentID: id, requestID, platform };
    const receipt = { ...row, provider: platform, provider_content_id: id, provider_content_url: url, linked_at: date };
    const response = (data, error = null) => ({ rpc: async (name, args) => {
      assert.equal(name, "get_my_creator_campaign_post_link_receipt");
      assert.deepEqual(args, {
        p_deal_id: deal, p_connection_id: connection, p_provider_content_id: id,
        p_request_id: requestID, p_provider: platform,
      });
      return { data, error };
    } });
    assert.equal((await readCreatorCampaignPostLinkReceipt(response([receipt]), input)).linked_at, date);
    assert.equal(await readCreatorCampaignPostLinkReceipt(response([]), input), null);
    assert.equal(await readCreatorCampaignPostLinkReceipt(response(null, { code: "PGRST202" }), input), "unsupported");
    await assert.rejects(readCreatorCampaignPostLinkReceipt(response([{ ...receipt, provider: "other" }]), input),
      /unconfirmed/);
    await assert.rejects(readCreatorCampaignPostLinkReceipt(response(null, { code: "42501" }), input), { code: "42501" });
  }
});

test("pending post links restore the legacy idempotency key only in its deal, provider, and account scope", () => {
  const records = new Map();
  const storage = {
    get length() { return records.size; },
    key: (index) => [...records.keys()][index] ?? null,
    getItem: (key) => records.get(key) ?? null,
    setItem: (key, value) => records.set(key, value),
    removeItem: (key) => records.delete(key),
  };
  const scope = { userID: "44444444-4444-4444-8444-444444444444", dealID: deal, platform: "youtube" };
  const key = `cosign:campaign-post-link:v1:${scope.userID}:${deal}:youtube:${connection}:${video}`;
  storage.setItem(key, requestID);
  storage.setItem(`${key}:extra`, requestID);
  const attempt = pinCampaignPostLink(storage, scope, connection, video, () => {
    throw new Error("A pending request must be reused.");
  });
  assert.deepEqual(readPendingCampaignPostLinks(storage, scope), [attempt]);
  assert.deepEqual(readPendingCampaignPostLinks(storage, { ...scope, userID: connection }), []);
  assert.deepEqual(readPendingCampaignPostLinks(storage, { ...scope, platform: "tiktok" }), []);
  clearCampaignPostLink(storage, scope, { ...attempt, requestID: deal });
  assert.equal(storage.getItem(key), requestID);
  clearCampaignPostLink(storage, scope, attempt);
  assert.deepEqual(readPendingCampaignPostLinks(storage, scope), []);
});

test("YouTube candidates and receipts use the exact deal, account, and video", async () => {
  const calls = [];
  const client = { rpc: async (name, args) => {
    calls.push({ name, args });
    return { data: [name.startsWith("link") ? { ...row, linked_at: date } : row], error: null };
  } };
  const [candidate] = await listMyCreatorCampaignPosts(client, deal, "youtube");
  assert.equal(candidate.provider_content_title, row.provider_content_title);
  const receipt = await linkMyCreatorCampaignPost(client, {
    dealID: deal, connectionID: connection, contentID: video, requestID, platform: "youtube",
  });
  assert.equal(receipt.provider_content_id, video);
  assert.deepEqual(calls, [
    { name: "list_my_creator_youtube_campaign_post_candidates", args: { p_deal_id: deal } },
    { name: "link_my_creator_youtube_campaign_post", args: {
      p_deal_id: deal, p_connection_id: connection, p_video_id: video, p_request_id: requestID,
    } },
  ]);
  await assert.rejects(listMyCreatorCampaignPosts({
    rpc: async () => ({ data: [{ ...row, provider_content_url: "https://www.youtube.com/watch?v=ZxCvBn67890" }], error: null }),
  }, deal, "youtube"), /unavailable/);
});

test("YouTube and Instagram refresh pass the deal while TikTok retains its request format", async () => {
  const calls = [];
  for (const [name, platform] of [
    ["youtube-campaign-post-sync", "youtube"], ["instagram-post-sync", "instagram"], ["creator-performance", "tiktok"],
  ]) {
    const client = { functions: { invoke: async (route, { body }) => {
      calls.push({ route, body });
      return { data: { ok: true, platform, refreshed_at: date, coverage: "ready", post_count: 1, video_count: 1,
        reporting_period: "lifetime_snapshot", feed_coverage_complete: true }, error: null };
    } } };
    assert.equal(await refreshMyCampaignPostFeed(client, platform, connection, deal), 1);
    assert.deepEqual(calls.at(-1), {
      route: name, body: {
        action: "refresh", connection_id: connection, ...(platform === "tiktok" ? {} : { deal_id: deal }),
      },
    });
  }
});

test("Brand linked posts include YouTube and older schemas can retain prior providers", async () => {
  const client = { rpc: async (name) => name.includes("youtube")
    ? { data: [{ ...row, linked_at: date, tracking_eligible: true }], error: null }
    : { data: [], error: null } };
  assert.deepEqual((await listBrandCampaignPostLinks(client, deal)).map(({ platform }) => platform), ["youtube"]);
  const older = { rpc: async (name) => name.includes("youtube")
    ? { data: null, error: { code: "PGRST202" } }
    : { data: [], error: null } };
  assert.deepEqual(await listBrandCampaignPostLinks(older, deal), []);
  await assert.rejects(listBrandCampaignPostLinks({
    rpc: async (name) => name.includes("youtube")
      ? { data: null, error: { code: "42501" } } : { data: [], error: null },
  }, deal), { code: "42501", message: "campaign_post_unavailable" });
});

test("receipt checks do not resend and retries recheck the original eligible post", async () => {
  const { recoverCampaignPostLink, canRetryCampaignPostLink } = await import("../src/lib/campaign-post-link-attempt.ts");
  const input = { dealID: deal, connectionID: connection, contentID: video, requestID, platform: "youtube" };
  let reads = 0; let candidateReads = 0; let sends = 0;
  const operations = {
    read: async () => { reads++; return null; },
    candidates: async () => { candidateReads++; return [row]; },
    send: async () => { sends++; return { ...row, linked_at: date }; },
  };
  assert.equal(await recoverCampaignPostLink(input, "check", operations), "missing");
  assert.equal(reads, 1); assert.equal(candidateReads, 0); assert.equal(sends, 0);
  assert.equal(await recoverCampaignPostLink(input, "check", { ...operations, read: async () => "unsupported" }), "unsupported");
  await assert.rejects(recoverCampaignPostLink(input, "retry", { ...operations, read: async () => { throw new Error("receipt unavailable"); } }), /receipt unavailable/);
  assert.equal(sends, 0);
  for (const altered of [
    { ...row, has_video_list_scope: false }, { ...row, is_in_latest_sync: false },
    { ...row, linked_at: date }, { ...row, connection_id: requestID },
    { ...row, deal_id: requestID }, { ...row, provider_content_id: "ZxCvBn67890" },
  ]) {
    assert.equal(canRetryCampaignPostLink(input, [altered]), false);
    assert.equal(await recoverCampaignPostLink(input, "retry", { ...operations, candidates: async () => [altered] }), "ineligible");
    assert.equal(sends, 0);
  }
  assert.equal((await recoverCampaignPostLink(input, "retry", operations)).linked_at, date);
  assert.equal(sends, 1);
});

test("recovery returns the original receipt and never sends after an owner change", async () => {
  const { recoverCampaignPostLink } = await import("../src/lib/campaign-post-link-attempt.ts");
  const input = { dealID: deal, connectionID: connection, contentID: video, requestID, platform: "youtube" };
  const receipt = { ...row, linked_at: date };
  let sends = 0; let candidates = 0;
  const operations = { read: async () => receipt, candidates: async () => { candidates++; return [row]; },
    send: async () => { sends++; throw new Error("must not send"); } };
  assert.equal(await recoverCampaignPostLink(input, "retry", operations), receipt);
  assert.equal(candidates, 0); assert.equal(sends, 0);
  await assert.rejects(recoverCampaignPostLink(input, "retry", {
    ...operations, read: async () => null,
    candidates: async () => { throw new Error("session_owner_mismatch"); },
  }), /session_owner_mismatch/);
  assert.equal(sends, 0);
  let reads = 0;
  const recovered = await recoverCampaignPostLink(input, "retry", {
    read: async () => ++reads === 1 ? null : receipt,
    candidates: async () => [row], send: async () => { throw new Error("lost response"); },
  });
  assert.equal(recovered, receipt); assert.equal(reads, 2);
});
