import assert from "node:assert/strict";
import test from "node:test";
import { createOwnerRpcClient, OWNER_ID } from "./helpers/mock-owner-rpc.mjs";
import { claimReferralRewards, loadReferralDashboard } from "../src/lib/supabase/referrals.ts";

const other = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa";
const claim = { claim_id: "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb", amount_minor: 500, currency_code: "USD" };
const dashboard = {
  code: "ABCDEF1234", program_enabled: false, referral_access_enabled: false,
  launch_at: null, refund_dispute_window_days: null, subscription_rewards_enabled: false,
  summary: { signups: 0, qualified: 0, pending: {}, available: {}, claimed: {}, balance: {} }, rewards: [], referrals: [],
};

test("referral reads use the captured owner token and discard a result after an account switch", async () => {
  let context;
  context = createOwnerRpcClient(async () => { context.setUserId(other); return { data: dashboard }; });
  await assert.rejects(loadReferralDashboard(context.client, OWNER_ID), /sign-in changed/);
  assert.equal(context.calls.length, 1);
  assert.equal(context.calls[0].name, "get_referral_dashboard");
  assert.equal(context.calls[0].token, context.token);
});

test("an uncertain claim remains tied to the original owner and request for exact retry", async () => {
  const values = new Map();
  const originalStorage = Object.getOwnPropertyDescriptor(globalThis, "localStorage");
  Object.defineProperty(globalThis, "localStorage", { configurable: true, value: {
    getItem: (key) => values.get(key) ?? null,
    setItem: (key, value) => values.set(key, String(value)),
    removeItem: (key) => values.delete(key),
  } });
  try {
    let context;
    let first = true;
    context = createOwnerRpcClient(async () => {
      if (first) { first = false; context.setUserId(other); }
      return { data: [claim] };
    });
    await assert.rejects(claimReferralRewards(context.client, OWNER_ID, "USD"), /sign-in changed/);
    assert.equal(values.size, 1);
    context.setUserId(OWNER_ID);
    assert.deepEqual(await claimReferralRewards(context.client, OWNER_ID, "USD"), claim);
    assert.equal(context.calls.length, 2);
    assert.equal(context.calls[0].args.p_request_id, context.calls[1].args.p_request_id);
    assert.ok(context.calls.every((call) => call.token === context.token));
    assert.equal(values.size, 0);
  } finally {
    if (originalStorage) Object.defineProperty(globalThis, "localStorage", originalStorage);
    else delete globalThis.localStorage;
  }
});

test("a changed stored session stops a referral claim before any RPC", async () => {
  const context = createOwnerRpcClient(async () => ({ data: [claim] }));
  context.client.auth.getSession = async () => ({ data: { session: { user: { id: other }, access_token: "wrong-owner" } }, error: null });
  await assert.rejects(claimReferralRewards(context.client, OWNER_ID, "USD"), /sign-in changed/);
  assert.equal(context.calls.length, 0);
});

test("a timed-out claim retries the same request and ignores its late response", async () => {
  const values = new Map();
  const originalStorage = Object.getOwnPropertyDescriptor(globalThis, "localStorage");
  Object.defineProperty(globalThis, "localStorage", { configurable: true, value: {
    getItem: (key) => values.get(key) ?? null,
    setItem: (key, value) => values.set(key, String(value)),
    removeItem: (key) => values.delete(key),
  } });
  try {
    let resolveFirst;
    let count = 0;
    const context = createOwnerRpcClient(() => ++count === 1
      ? new Promise((resolve) => { resolveFirst = resolve; })
      : Promise.resolve({ data: [claim] }));
    await assert.rejects(claimReferralRewards(context.client, OWNER_ID, "USD", 20), /could not be confirmed/);
    assert.equal(values.size, 1);
    assert.deepEqual(await claimReferralRewards(context.client, OWNER_ID, "USD", 1000), claim);
    assert.equal(context.calls[0].args.p_request_id, context.calls[1].args.p_request_id);
    const key = `cosign.referral.claim.${OWNER_ID.toLowerCase()}.USD`;
    values.set(key, "cccccccc-cccc-4ccc-8ccc-cccccccccccc");
    resolveFirst({ data: [claim] });
    await new Promise((resolve) => setTimeout(resolve, 0));
    assert.equal(values.get(key), "cccccccc-cccc-4ccc-8ccc-cccccccccccc");
  } finally {
    if (originalStorage) Object.defineProperty(globalThis, "localStorage", originalStorage);
    else delete globalThis.localStorage;
  }
});

test("a timed-out owner check cannot dispatch a late claim", async () => {
  let resume;
  const context = createOwnerRpcClient(async () => ({ data: [claim] }));
  const getUser = context.client.auth.getUser;
  context.client.auth.getUser = () => new Promise((resolve) => { resume = async () => resolve(await getUser()); });
  await assert.rejects(claimReferralRewards(context.client, OWNER_ID, "USD", 20), /could not be confirmed/);
  await resume();
  await new Promise((resolve) => setTimeout(resolve, 0));
  assert.equal(context.calls.length, 0);
});
