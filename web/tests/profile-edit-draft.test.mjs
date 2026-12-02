import assert from 'node:assert/strict';
import { test } from 'node:test';
import { profileDraftKey, readProfileDraft, writeProfileDraft, clearProfileDraft, profileDraftDifferences, applyProfileDraftChoices } from '../src/lib/profile-edit-draft.ts';

function memoryStorage() {
  const entries = new Map();
  return { getItem: (key) => entries.get(key) ?? null, setItem: (key, value) => entries.set(key, value), removeItem: (key) => entries.delete(key) };
}
const profile = { profile_id: 'profile-1', handle: 'creator', avatar_path: null, bio: 'before', niches: ['Food'] };
const key = profileDraftKey('cosign:profile-save:v1:owner-a:creator:profile-1');

test('a draft retains unsaved fields and revision only for its own scope', () => {
  const store = memoryStorage();
  const edit = { ...profile, bio: 'unfinished edit', niches: [] };
  writeProfileDraft(store, key, 4, edit);
  assert.deepEqual(readProfileDraft(store, key, profile), { revision: 4, fields: edit });
  assert.equal(readProfileDraft(store, profileDraftKey('cosign:profile-save:v1:owner-b:creator:profile-1'), profile), null);
  assert.equal(readProfileDraft(store, key, { ...profile, profile_id: 'other' }), null);
  clearProfileDraft(store, key);
  assert.equal(readProfileDraft(store, key, profile), null);
});

test('malformed or oversized storage cannot become an editable draft', () => {
  const store = memoryStorage();
  for (const raw of ['{', JSON.stringify({ scope: key, revision: 0, fields: profile }), JSON.stringify({ scope: key, revision: 1, fields: { ...profile, niches: [3] } }), 'x'.repeat(100_001)]) {
    store.setItem(key, raw);
    assert.equal(readProfileDraft(store, key, profile), null);
  }
  assert.equal(readProfileDraft({ getItem() { throw Error('denied'); } }, key, profile), null);
});


test('stale choices retain current fields until each difference is resolved', () => {
  const current = { ...profile, bio: 'newer server edit', handle: 'new-handle' };
  const draft = { ...profile, bio: 'unsaved edit', niches: ['Art'] };
  const keys = profileDraftDifferences(current, draft, 'creator');
  assert.deepEqual(keys, ['handle', 'bio', 'niches']);
  assert.throws(() => applyProfileDraftChoices(current, draft, keys, { bio: 'draft' }));
  assert.deepEqual(applyProfileDraftChoices(current, draft, keys, { handle: 'current', bio: 'draft', niches: 'draft' }),
    { ...current, bio: 'unsaved edit', niches: ['Art'] });
  assert.deepEqual(profileDraftDifferences({ ...current, about: 'x' }, { ...draft, about: 'x' }, 'brand'), ['handle', 'niches']);
});
