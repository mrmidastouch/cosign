begin;
insert into auth.users (id, email, created_at, updated_at, confirmed_at) values
 ('71000000-0000-4000-8000-000000008961', 'daily-multiplatform-a@example.test', now(), now(), now()),
 ('71000000-0000-4000-8000-000000008962', 'daily-multiplatform-b@example.test', now(), now(), now());
insert into public.profiles (id, kind, handle, display_name, owner_user_id, published_at) values
 ('72000000-0000-4000-8000-000000008961', 'creator', 'multi-evidence-a', 'Multi A', '71000000-0000-4000-8000-000000008961', now()),
 ('72000000-0000-4000-8000-000000008962', 'creator', 'multi-evidence-b', 'Multi B', '71000000-0000-4000-8000-000000008962', now());
insert into public.creator_accounts (user_id, profile_id, onboarding_state) values
 ('71000000-0000-4000-8000-000000008961', '72000000-0000-4000-8000-000000008961', 'complete'),
 ('71000000-0000-4000-8000-000000008962', '72000000-0000-4000-8000-000000008962', 'complete');
insert into public.creator_social_connections (id, creator_user_id, platform, provider_account_id, display_handle, state, ownership_verified_at) values
 ('73000000-0000-4000-8000-000000008961', '71000000-0000-4000-8000-000000008961', 'youtube', 'multi-youtube', 'multi_youtube', 'connected', now()),
 ('73000000-0000-4000-8000-000000008962', '71000000-0000-4000-8000-000000008961', 'tiktok', 'multi-tiktok', 'multi_tiktok', 'connected', now()),
 ('73000000-0000-4000-8000-000000008963', '71000000-0000-4000-8000-000000008962', 'tiktok', 'multi-other', 'multi_other', 'connected', now());
insert into cosign_private.youtube_campaign_media_snapshots (connection_id, creator_user_id, video_id, video_url, title, published_at, retrieved_at, verified) values
 ('73000000-0000-4000-8000-000000008961', '71000000-0000-4000-8000-000000008961', '12345678901', 'https://www.youtube.com/watch?v=12345678901', 'Synthetic', '2040-01-01 00:00+00', '2040-01-01 01:00+00', true);
insert into cosign_private.creator_performance_snapshots
 (creator_user_id, connection_id, provider, provider_account_id, content_id, content_url, content_created_at,
  period_start_at, period_end_at, view_count, like_count, comment_count, share_count, retrieved_at, granted_scopes, verified) values
 ('71000000-0000-4000-8000-000000008961', '73000000-0000-4000-8000-000000008962', 'tiktok', 'multi-tiktok', '12345678901', 'https://www.tiktok.com/@a/video/12345678901', '2040-01-01 00:00+00', '2040-01-01 00:00+00', '2040-01-01 02:00+00', 0, 0, 0, 0, '2040-01-01 02:00+00', array['video.list'], true),
 ('71000000-0000-4000-8000-000000008961', '73000000-0000-4000-8000-000000008962', 'tiktok', 'multi-tiktok', '2', 'https://www.tiktok.com/@a/video/2', '2040-01-02 00:00+00', '2040-01-02 00:00+00', '2040-01-02 01:00+00', 0, 0, 0, 0, '2040-01-02 01:00+00', array['video.list'], true),
 ('71000000-0000-4000-8000-000000008962', '73000000-0000-4000-8000-000000008963', 'tiktok', 'multi-other', '3', 'https://www.tiktok.com/@b/video/3', '2040-01-01 00:00+00', '2040-01-01 00:00+00', '2040-01-01 01:00+00', 0, 0, 0, 0, '2040-01-01 01:00+00', array['video.list'], true);
do $$ begin
 if cosign_private.daily_quest_public_post_evidence('71000000-0000-4000-8000-000000008961', '2040-01-01 00:00+00', '2040-01-02 00:00+00', '2040-01-01 01:00+00') <> array['youtube:12345678901']
   or cosign_private.daily_quest_public_post_evidence('71000000-0000-4000-8000-000000008961', '2040-01-01 00:00+00', '2040-01-02 00:00+00', '2040-01-01 03:00+00') <> array['tiktok:12345678901', 'youtube:12345678901']
   or cosign_private.daily_quest_public_post_evidence('71000000-0000-4000-8000-000000008962', '2040-01-01 00:00+00', '2040-01-02 00:00+00', '2040-01-01 03:00+00') <> array['tiktok:3']
   or has_function_privilege('authenticated', 'cosign_private.daily_quest_public_post_evidence(uuid,timestamptz,timestamptz,timestamptz)', 'execute') then
   raise exception 'public post evidence is not owner-scoped, time-bound, distinct or private'; end if;
 begin
   perform cosign_private.daily_quest_public_post_evidence('71000000-0000-4000-8000-000000008961', '2040-01-01 00:00+00', '2040-01-03 00:00+00', '2040-01-01 00:00+00');
   raise exception 'oversized window accepted';
 exception when invalid_parameter_value then null; end;
end $$;
rollback;
select 'daily_quest_public_post_evidence PASS' as result;
