import assert from 'node:assert/strict';
import { test } from 'node:test';
import { withBoardReadTimeout } from '../src/lib/creator-board-read-timeout.ts';

test('a stalled Board read fails so the existing retry can start a fresh request', async () => {
  let finish;
  const stalled = new Promise((resolve) => { finish = resolve; });
  await assert.rejects(withBoardReadTimeout(stalled, 10), /board_read_timeout/);
  assert.deepEqual(await withBoardReadTimeout(Promise.resolve({ cards: ['fresh'] }), 100), { cards: ['fresh'] });
  finish({ cards: ['late'] });
});

test('a successful or rejected Board read preserves its result', async () => {
  assert.equal(await withBoardReadTimeout(Promise.resolve('ok'), 100), 'ok');
  await assert.rejects(withBoardReadTimeout(Promise.reject(new Error('offline')), 100), /offline/);
});
