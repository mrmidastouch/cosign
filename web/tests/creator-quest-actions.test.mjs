import test from 'node:test';
import assert from 'node:assert/strict';
import { creatorQuestAction } from '../src/lib/creator-quest-actions.ts';

test('YouTube-only post quests link to the supported refresh only when it is available', () => {
  const ready = { board: false, community: false, deals: false, tiktokPerformance: true, youtubeDailyPosts: false };
  assert.equal(creatorQuestAction('public_youtube_posts', ready), null);
  assert.deepEqual(creatorQuestAction('public_youtube_posts', { ...ready, youtubeDailyPosts: true }), {
    href: '/app/creator/office/performance', label: 'Refresh YouTube uploads',
  });
  assert.equal(creatorQuestAction('public_posts', ready)?.label, 'Refresh TikTok data');
  assert.equal(creatorQuestAction('public_posts', { ...ready, youtubeDailyPosts: true })?.label, 'Refresh post data');
});
