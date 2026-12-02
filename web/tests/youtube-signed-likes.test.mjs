import test from 'node:test';
import assert from 'node:assert/strict';
import { loadMyCreatorYouTubePerformance } from '../src/lib/supabase/creator-performance.ts';

const row = {
  connection_id: '73000000-0000-4000-8000-000000008991', platform: 'youtube',
  connection_state: 'connected', sync_state: 'ready', display_handle: 'example',
  failure_code: null, last_success_at: '2026-11-29T00:00:00Z',
  video_id: 'abcdefghijk', video_url: 'https://www.youtube.com/watch?v=abcdefghijk',
  reporting_period: '28d', period_start: '2026-11-01', period_end: '2026-11-28',
  retrieved_at: '2026-11-29T00:00:00Z', verified: true,
  view_count: 20, like_count: -2, comment_count: 0, share_count: 0, estimated_minutes_watched: 5,
};
const client = (value) => ({ rpc: async () => ({ data: [value], error: null }) });

test('YouTube report preserves signed period likes and rejects invalid views', async () => {
  const accounts = await loadMyCreatorYouTubePerformance(client(row));
  assert.equal(accounts[0].videos[0].like_count, -2);
  await assert.rejects(loadMyCreatorYouTubePerformance(client({ ...row, view_count: -1 })), /youtube_performance_unavailable/);
  await assert.rejects(loadMyCreatorYouTubePerformance(client({ ...row, like_count: -1.5 })), /youtube_performance_unavailable/);
});
