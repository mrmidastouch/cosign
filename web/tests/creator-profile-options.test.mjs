import { test } from 'node:test';
import assert from 'node:assert/strict';
import { creatorChoiceOptions, sameCreatorChoice } from '../src/lib/creator-profile-options.ts';

test('legacy saved choices remain editable without duplicate labels', () => {
  const saved = [' beauty ', 'BEAUTY', 'storytelling', 'Storytelling'];
  assert.deepEqual(creatorChoiceOptions(['Beauty', 'Fashion'], saved), ['Beauty', 'Fashion', 'storytelling']);
  assert.equal(sameCreatorChoice(saved[0], 'Beauty'), true);
  assert.equal(sameCreatorChoice('storytelling', 'Fashion'), false);
  assert.deepEqual(saved, [' beauty ', 'BEAUTY', 'storytelling', 'Storytelling']);
});
