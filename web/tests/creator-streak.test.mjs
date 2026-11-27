import test from "node:test";
import assert from "node:assert/strict";
import {
  captureCreatorStreakAccessToken,
  claimMyCreatorStreakCheckIn,
  parseCreatorStreakSnapshot,
  parseCreatorTimeZonePreference,
  resolveMyCreatorTimeZone,
  setMyCreatorTimeZone,
} from "../src/lib/creator-streak.ts";

const preference = [{ time_zone: "America/New_York", is_initialized: true }];
const checkIn = [{
  local_date: "2026-10-17",
  time_zone: "America/New_York",
  streak_days: 7,
  longest_streak_days: 14,
  checkins_this_week: 7,
  daily_credits_awarded: 5,
  weekly_bonus_credits_awarded: 25,
}];
const creatorId = "2c3ef5b6-e0b9-4c73-b1a4-72c51780f14d";

function rpcClient(responses, owners = [creatorId]) {
  const calls = [];
  let ownerReads = 0;
  return {
    calls,
    auth: {
      async getUser() {
        const ownerIndex = Math.min(ownerReads++, owners.length - 1);
        const ownerId = owners[ownerIndex] ?? null;
        return { data: { user: ownerId ? { id: ownerId } : null }, error: null };
      },
      async getSession() {
        const ownerId = owners[0] ?? creatorId;
        return { data: { session: { user: { id: ownerId }, access_token: "verified-streak-token" } }, error: null };
      },
    },
    async rpc(name, args) {
      calls.push({ name, args });
      return responses.shift() ?? { data: null, error: new Error("unexpected RPC") };
    },
  };
}

test("parses only coherent server streaks and configured Credits amounts", () => {
  assert.deepEqual(parseCreatorStreakSnapshot(checkIn), {
    local_date: "2026-10-17",
    time_zone: "America/New_York",
    streak_days: 7,
    longest_streak_days: 14,
    checkins_this_week: 7,
    daily_credits_awarded: 5,
    weekly_bonus_credits_awarded: 25,
  });

  assert.equal(parseCreatorStreakSnapshot([{ ...checkIn[0], weekly_bonus_credits_awarded: 25, streak_days: 6 }]), null);
  assert.equal(parseCreatorStreakSnapshot([{ ...checkIn[0], daily_credits_awarded: 10_001 }]), null);
  assert.equal(parseCreatorStreakSnapshot([{ ...checkIn[0], weekly_bonus_credits_awarded: 10_001 }]), null);
  assert.equal(parseCreatorStreakSnapshot([{ ...checkIn[0], local_date: "2026-02-30" }]), null);
  assert.equal(parseCreatorStreakSnapshot([checkIn[0], checkIn[0]]), null);
});

test("time-zone resolution sends an IANA initializer and requires a saved preference", async () => {
  const client = rpcClient([{ data: preference, error: null }]);
  assert.deepEqual(await resolveMyCreatorTimeZone(client, "America/New_York"), preference[0]);
  assert.deepEqual(client.calls, [{
    name: "resolve_my_creator_time_zone",
    args: { p_initial_time_zone: "America/New_York" },
  }]);

  const uninitialized = rpcClient([{ data: [{ time_zone: "UTC", is_initialized: false }], error: null }]);
  await assert.rejects(resolveMyCreatorTimeZone(uninitialized, "UTC"), /creator_time_zone_unavailable/);
  assert.deepEqual(uninitialized.calls.map(({ name }) => name), ["resolve_my_creator_time_zone"]);

  const invalidZone = rpcClient([]);
  await assert.rejects(resolveMyCreatorTimeZone(invalidZone, "Not/A_Zone"), /creator_time_zone_invalid/);
  assert.equal(invalidZone.calls.length, 0);
});

test("changing a saved time zone uses the explicit settings RPC", async () => {
  const client = rpcClient([{ data: [{ time_zone: "Europe/London", is_initialized: true }], error: null }]);
  assert.deepEqual(await setMyCreatorTimeZone(client, "Europe/London"), {
    time_zone: "Europe/London", is_initialized: true,
  });
  assert.deepEqual(client.calls, [{
    name: "set_my_creator_time_zone",
    args: { p_time_zone: "Europe/London" },
  }]);

  const rejected = rpcClient([{ data: null, error: { message: "creator_time_zone_change_wait" } }]);
  await assert.rejects(setMyCreatorTimeZone(rejected, "Europe/London"), /creator_time_zone_change_wait/);
});

test("daily claim resolves the saved zone, then calls the server with no client-supplied date or zone", async () => {
  const browser = rpcClient([]);
  const owner = rpcClient([
    { data: preference, error: null },
    { data: checkIn, error: null },
  ]);
  let pinnedToken = null;
  assert.deepEqual(await claimMyCreatorStreakCheckIn(browser, creatorId, (token) => {
    pinnedToken = token;
    return owner;
  }), {
    local_date: "2026-10-17",
    time_zone: "America/New_York",
    streak_days: 7,
    longest_streak_days: 14,
    checkins_this_week: 7,
    daily_credits_awarded: 5,
    weekly_bonus_credits_awarded: 25,
  });
  assert.equal(pinnedToken, "verified-streak-token");
  assert.deepEqual(owner.calls, [
    {
      name: "resolve_my_creator_time_zone",
      args: { p_initial_time_zone: Intl.DateTimeFormat().resolvedOptions().timeZone },
    },
    { name: "check_in_creator_streak", args: undefined },
  ]);

  const failedResolve = rpcClient([{ data: null, error: new Error("not signed in") }]);
  await assert.rejects(claimMyCreatorStreakCheckIn(rpcClient([]), creatorId, () => failedResolve), /creator_time_zone_unavailable/);
  assert.deepEqual(failedResolve.calls.map(({ name }) => name), ["resolve_my_creator_time_zone"]);

  const switchedBrowser = rpcClient([], [creatorId, "33333333-3333-4333-8333-333333333333"]);
  const switched = rpcClient([
    { data: preference, error: null },
    { data: checkIn, error: null },
  ]);
  await assert.rejects(claimMyCreatorStreakCheckIn(switchedBrowser, creatorId, () => switched), /creator_streak_owner_mismatch/);
  assert.deepEqual(switched.calls.map(({ name }) => name), ["resolve_my_creator_time_zone"]);
});

test("streak check-in refuses to start under a different signed-in owner", async () => {
  const switched = rpcClient([], ["33333333-3333-4333-8333-333333333333"]);
  const owner = rpcClient([
    { data: preference, error: null },
    { data: checkIn, error: null },
  ]);
  await assert.rejects(claimMyCreatorStreakCheckIn(switched, creatorId, () => owner), /creator_streak_owner_mismatch/);
  assert.equal(owner.calls.length, 0);
});

test("a session change during check-in cannot dispatch as or show success for the next account", async () => {
  const browser = rpcClient([], [creatorId, creatorId, "33333333-3333-4333-8333-333333333333"]);
  const owner = rpcClient([
    { data: preference, error: null },
    { data: checkIn, error: null },
  ]);
  await assert.rejects(claimMyCreatorStreakCheckIn(browser, creatorId, () => owner), /creator_streak_owner_mismatch/);
  assert.deepEqual(owner.calls.map(({ name }) => name), [
    "resolve_my_creator_time_zone", "check_in_creator_streak",
  ]);
});

test("time-zone requests capture only a verified session token for the routed Creator", async () => {
  const owner = {
    auth: {
      async getUser() {
        return { data: { user: { id: creatorId } }, error: null };
      },
      async getSession() {
        return { data: { session: {
          user: { id: creatorId }, access_token: "verified-access-token",
        } }, error: null };
      },
    },
  };
  assert.equal(await captureCreatorStreakAccessToken(owner, creatorId), "verified-access-token");

  const switchedDuringCapture = {
    auth: {
      async getUser() {
        return { data: { user: { id: creatorId } }, error: null };
      },
      async getSession() {
        return { data: { session: {
          user: { id: "33333333-3333-4333-8333-333333333333" }, access_token: "other-owner-token",
        } }, error: null };
      },
    },
  };
  await assert.rejects(captureCreatorStreakAccessToken(switchedDuringCapture, creatorId), /creator_streak_owner_mismatch/);
});

test("time-zone parser accepts only one well-formed row", () => {
  assert.deepEqual(parseCreatorTimeZonePreference(preference), preference[0]);
  assert.equal(parseCreatorTimeZonePreference([]), null);
  assert.equal(parseCreatorTimeZonePreference([preference[0], preference[0]]), null);
  assert.equal(parseCreatorTimeZonePreference([{ time_zone: "bad", is_initialized: true }]), null);
});
