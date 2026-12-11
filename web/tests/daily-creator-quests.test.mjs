import test from 'node:test';
import assert from 'node:assert/strict';
import { parseDailyCreatorQuests, loadMyDailyCreatorQuests, refreshMyDailyCreatorQuests, reconcileDailyQuestSnapshot } from '../src/lib/daily-creator-quests.ts';
const quest = (key, category = 'recurring') => ({task_key: key, title: 'Verified task', category, target: 2, progress: 1, reward_credits: 5, completed: false, verification_available: true});
const snapshot = () => ({state: 'ready', awards_enabled: true, local_date: '2026-11-27', time_zone: 'UTC', ends_at: '2026-11-28T00:00:00Z', quests: [quest('one'), quest('two'), quest('three', 'side')]});
test('accepts bounded, verified target progress', () => { assert.equal(parseDailyCreatorQuests(snapshot())?.quests[0].progress, 1); });
test('falls back for disabled or unverified rewards and malformed progress', () => {
  for (const change of [x => x.awards_enabled = false, x => x.quests[0].verification_available = false,
    x => x.quests[0].progress = null, x => x.quests[0].progress = 3, x => x.quests[0].completed = true,
    x => x.quests[2].task_key = x.quests[0].task_key, x => x.quests[2].category = 'recurring']) {
    const x = snapshot(); change(x); assert.equal(parseDailyCreatorQuests(x), null);
  }
});
test('missing or failed RPC safely uses the existing task list', async () => {
  assert.equal(await loadMyDailyCreatorQuests({rpc: async () => ({data: null, error: {code: 'PGRST202'}})}), null);
  assert.equal(await loadMyDailyCreatorQuests({rpc: async () => {throw new Error('offline');}}), null);
});
test('refresh distinguishes a temporary read failure from disabled or unverifiable rewards', async () => {
  assert.equal((await refreshMyDailyCreatorQuests({rpc: async () => ({data: null, error: {code: 'offline'}})})).kind, 'failed');
  assert.equal((await refreshMyDailyCreatorQuests({rpc: async () => ({data: {state: 'unavailable'}, error: null})})).kind, 'unavailable');
  for (const data of [null, [], {}, {state: 'unknown'}]) {
    assert.equal((await refreshMyDailyCreatorQuests({rpc: async () => ({data, error: null})})).kind, 'unavailable');
  }
  const disabled = snapshot(); disabled.awards_enabled = false;
  assert.equal((await refreshMyDailyCreatorQuests({rpc: async () => ({data: disabled, error: null})})).kind, 'unavailable');
  const unverified = snapshot(); unverified.quests[0].verification_available = false;
  assert.equal((await refreshMyDailyCreatorQuests({rpc: async () => ({data: unverified, error: null})})).kind, 'unavailable');
  assert.equal((await refreshMyDailyCreatorQuests({rpc: async () => ({data: snapshot(), error: null})})).kind, 'ready');
});

test('a stalled snapshot fails in time for a later refresh to recover', async () => {
  const stalled = {rpc: () => new Promise(() => {})};
  assert.equal((await refreshMyDailyCreatorQuests(stalled, 10)).kind, 'failed');
  assert.equal((await refreshMyDailyCreatorQuests({rpc: async () => ({data: snapshot(), error: null})}, 100)).kind, 'ready');
});


test('server refresh failure retains only the same owner’s verified snapshot', () => {
  const oldDay = parseDailyCreatorQuests(snapshot());
  assert.ok(oldDay);
  assert.equal(reconcileDailyQuestSnapshot(oldDay, null, true, true, true), oldDay);
  assert.equal(reconcileDailyQuestSnapshot(oldDay, null, true, false, true), null, 'account changes clear old data');
  assert.equal(reconcileDailyQuestSnapshot(oldDay, null, true, true, false), null, 'disabled feature clears old data');
  assert.equal(reconcileDailyQuestSnapshot(oldDay, null, false, true, true), null, 'explicit unavailable clears old data');
  const newDay = { ...oldDay, ends_at: '2026-11-29T05:00:00Z' };
  assert.equal(reconcileDailyQuestSnapshot(oldDay, newDay, false, true, true), newDay);
  assert.equal(reconcileDailyQuestSnapshot(newDay, oldDay, false, true, true), newDay,
    'a late server response cannot roll a mounted owner back to an older day');
  assert.equal(reconcileDailyQuestSnapshot(newDay, oldDay, false, false, true), oldDay,
    'a new owner is never shown the prior owner’s snapshot');
  assert.equal(reconcileDailyQuestSnapshot(newDay, null, false, true, true), null,
    'an explicit unavailable response still removes the snapshot');
});
