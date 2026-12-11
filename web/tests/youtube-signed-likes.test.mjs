import test from 'node:test';
import assert from 'node:assert/strict';
import { loadMyCreatorPerformance, loadMyCreatorYouTubePerformance } from '../src/lib/supabase/creator-performance.ts';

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

test('YouTube report links point only to the verified video', async () => {
  for (const video_url of [
    'https://www.youtube.com/watch?v=abcdefghijk&v=other-video',
    'https://person@www.youtube.com/watch?v=abcdefghijk',
    'https://www.youtube.com:444/watch?v=abcdefghijk',
    'https://www.youtube.com/watch?v=abcdefghijk#other',
  ]) {
    await assert.rejects(loadMyCreatorYouTubePerformance(client({ ...row, video_url })), /youtube_performance_unavailable/);
  }
});

test('TikTok report links reject credentials and nonstandard ports', async () => {
  const tiktok = {
    connection_id: row.connection_id, platform: 'tiktok', connection_state: 'connected',
    provider_display_name: 'example', has_video_list_scope: true, sync_state: 'ready',
    failure_code: null, last_success_at: row.last_success_at,
    content_id: '7654321098765432101', content_url: 'https://www.tiktok.com/@creator/video/7654321098765432101',
    content_created_at: '2026-11-28T00:00:00Z', reporting_period: 'lifetime_snapshot',
    period_start_at: '2026-11-28T00:00:00Z', period_end_at: row.retrieved_at,
    retrieved_at: row.retrieved_at, verified: true, view_count: 20, like_count: 2, comment_count: 0, share_count: 0,
  };
  assert.equal((await loadMyCreatorPerformance(client(tiktok)))[0].videos.length, 1);
  for (const content_url of [
    'https://person@www.tiktok.com/@creator/video/7654321098765432101',
    'https://www.tiktok.com:444/@creator/video/7654321098765432101',
  ]) {
    await assert.rejects(loadMyCreatorPerformance(client({ ...tiktok, content_url })), /creator_performance_unavailable/);
  }
});
