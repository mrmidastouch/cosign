import assert from "node:assert/strict";
import { test } from "node:test";
import {
  CreatorFriendActionSession,
  getCreatorFriendAnalyticsSharing,
  getCreatorFriendProfile,
  searchCreatorsForFriends,
  signedCreatorFriendPortraitUrl,
} from "../src/lib/supabase/creator-friends.ts";

const profileId = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa";
const connectionId = "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb";
const requestId = "cccccccc-cccc-4ccc-8ccc-cccccccccccc";

function fakeClient(responses) {
  const calls = [];
  return {
    calls,
    rpc: async (...args) => {
      calls.push(args);
      return responses.shift() ?? { data: null, error: null };
    },
  };
}

test("friend request retries preserve the same idempotency key", async () => {
  const client = fakeClient([
    { data: null, error: new Error("connection reset") },
    { data: [{ connection_id: connectionId, state: "pending", version: 1 }], error: null },
  ]);
  const session = new CreatorFriendActionSession(client, () => requestId);
  await assert.rejects(session.run({ operation: "send", profileId }), /connection reset/);
  assert.equal(session.hasPendingResult, true);
  const result = await session.retryPending();
  assert.deepEqual(result, { connectionId, state: "pending", version: 1 });
  assert.equal(session.hasPendingResult, false);
  assert.equal(client.calls.length, 2);
  assert.equal(client.calls[0][1].p_request_id, requestId);
  assert.equal(client.calls[1][1].p_request_id, requestId);
});

test("friend actions use the owner-scoped client and preserve retry identity across a session mismatch", async () => {
  const browserClient = fakeClient([]);
  const ownerClient = fakeClient([
    { data: null, error: new Error("connection reset") },
    { data: [{ connection_id: connectionId, state: "pending", version: 1 }], error: null },
  ]);
  let ownerMatches = true;
  const scope = async (request) => {
    if (!ownerMatches) throw new Error("session_owner_mismatch");
    return request(ownerClient);
  };
  const session = new CreatorFriendActionSession(browserClient, () => requestId, scope);
  await assert.rejects(session.run({ operation: "send", profileId }), /connection reset/);
  ownerMatches = false;
  await assert.rejects(session.retryPending(), /session_owner_mismatch/);
  assert.equal(ownerClient.calls.length, 1, "a mismatched account cannot dispatch the retry");
  ownerMatches = true;
  assert.equal((await session.retryPending()).connectionId, connectionId);
  assert.equal(browserClient.calls.length, 0, "the changing browser client is never used for the command");
  assert.equal(ownerClient.calls[0][1].p_request_id, ownerClient.calls[1][1].p_request_id);
});

test("friend analytics consent reads only validated server state", async () => {
  const state = {
    shared_by_me: true, shared_with_me: false, my_version: 3, their_version: 0,
  };
  assert.deepEqual(await getCreatorFriendAnalyticsSharing(fakeClient([
    { data: [state], error: null },
  ]), profileId), state);
  assert.equal(await getCreatorFriendAnalyticsSharing(fakeClient([
    { data: [], error: null },
  ]), profileId), null);
  await assert.rejects(getCreatorFriendAnalyticsSharing(fakeClient([
    { data: [{ ...state, shared_with_me: "yes" }], error: null },
  ]), profileId), /not confirmed/);
  await assert.rejects(getCreatorFriendAnalyticsSharing(fakeClient([]), "bad"), /Invalid Creator profile/);
});

test("friend analytics consent retries reuse the same idempotency key", async () => {
  const client = fakeClient([
    { data: null, error: new Error("connection reset") },
    { data: [{ shared: true, version: 1 }], error: null },
  ]);
  const session = new CreatorFriendActionSession(client, () => requestId);
  const command = {
    operation: "share_analytics", profileId, shared: true, expectedVersion: 0,
  };
  await assert.rejects(session.run(command), /connection reset/);
  assert.equal(session.hasPendingResult, true);
  assert.deepEqual(await session.retryPending(), { shared: true, version: 1 });
  assert.equal(client.calls.length, 2);
  assert.equal(client.calls[0][0], "set_creator_friend_analytics_sharing");
  assert.equal(client.calls[0][1].p_request_id, requestId);
  assert.equal(client.calls[1][1].p_request_id, requestId);
});

test("server authorization and stale-version failures clear the retry", async () => {
  const client = fakeClient([{ data: null, error: { code: "P0001", message: "state changed" } }]);
  const session = new CreatorFriendActionSession(client, () => requestId);
  await assert.rejects(session.run({
    operation: "transition", connectionId, action: "accept", expectedVersion: 4,
  }));
  assert.equal(session.hasPendingResult, false);
  await assert.rejects(session.retryPending(), /no friend action/);
});

test("invalid local commands are rejected before they enter retry state", async () => {
  const client = fakeClient([]);
  const session = new CreatorFriendActionSession(client, () => requestId);
  await assert.rejects(session.run({
    operation: "report", profileId, category: "other", details: " padded ",
  }), /report details/);
  assert.equal(session.hasPendingResult, false);
  assert.equal(client.calls.length, 0);
});

test("search returns only exact server-confirmed Creator rows", async () => {
  const client = fakeClient([{
    data: [{
      profile_id: profileId, handle: "bea", display_name: "Bea", avatar_path: null,
      friendship_state: "none", connection_id: null,
    }],
    error: null,
  }]);
  const result = await searchCreatorsForFriends(client, " @Bea ");
  assert.equal(result[0].handle, "bea");
  assert.equal(client.calls[0][1].p_handle, "Bea");
  await assert.rejects(searchCreatorsForFriends(fakeClient([]), "bea\nother"), /complete Cosign username/);
  await assert.rejects(searchCreatorsForFriends(fakeClient([{
    data: [{ profile_id: profileId, handle: "bea", display_name: "Bea",
      avatar_path: null, friendship_state: "none", connection_id: "not-an-id" }],
    error: null,
  }]), "bea"), /not confirmed/);
});

test("friend profile rejects inconsistent server relation state and malformed ids", async () => {
  const client = fakeClient([{
    data: [{
      profile_id: profileId, handle: "bea", display_name: "Bea", avatar_path: null,
      bio: null, friendship_state: "friends", connection_id: null,
      connection_version: null, connection_direction: null,
    }],
    error: null,
  }]);
  await assert.rejects(getCreatorFriendProfile(client, profileId), /not confirmed/);
  await assert.rejects(getCreatorFriendProfile(fakeClient([]), "bad"), /Invalid Creator profile/);
});

test("friend portrait signing is limited to its registered public profile path", async () => {
  const calls = [];
  const client = {
    storage: { from(bucket) { return { createSignedUrl: async (name, expiresIn) => {
      calls.push({ bucket, name, expiresIn });
      return { data: { signedUrl: "https://storage.example/signed" }, error: null };
    } }; } },
  };
  const path = "public-profile-media/" + profileId + "/" + connectionId + ".webp";
  const signed = await signedCreatorFriendPortraitUrl(client, {
    profile_id: profileId, avatar_path: path,
  });
  assert.equal(signed, "https://storage.example/signed");
  assert.deepEqual(calls, [{
    bucket: "public-profile-media", name: profileId + "/" + connectionId + ".webp", expiresIn: 300,
  }]);
  assert.equal(await signedCreatorFriendPortraitUrl(client, {
    profile_id: profileId, avatar_path: "private-bucket/" + profileId + "/" + connectionId + ".png",
  }), null);
  assert.equal(calls.length, 1);
});
