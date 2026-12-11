-- Disposable database only; the provider snapshots below are synthetic.
begin;
insert into auth.users (id, email, created_at, updated_at, confirmed_at) values
  ('71000000-0000-4000-8000-000000000301', 'daily-video-a@example.test', now(), now(), now()),
  ('71000000-0000-4000-8000-000000000302', 'daily-video-b@example.test', now(), now(), now());
insert into public.profiles (id, kind, handle, display_name, owner_user_id, published_at) values
  ('72000000-0000-4000-8000-000000000301', 'creator', 'daily-video-a', 'Daily Video A', '71000000-0000-4000-8000-000000000301', now()),
  ('72000000-0000-4000-8000-000000000302', 'creator', 'daily-video-b', 'Daily Video B', '71000000-0000-4000-8000-000000000302', now());
insert into public.creator_accounts (user_id, profile_id, onboarding_state) values
  ('71000000-0000-4000-8000-000000000301', '72000000-0000-4000-8000-000000000301', 'complete'),
  ('71000000-0000-4000-8000-000000000302', '72000000-0000-4000-8000-000000000302', 'complete');
insert into public.creator_social_connections (id, creator_user_id, platform, provider_account_id, display_handle, state, ownership_verified_at) values
  ('73000000-0000-4000-8000-000000000301', '71000000-0000-4000-8000-000000000301', 'youtube', 'daily_channel_a1', 'daily_a1', 'connected', now()),
  ('73000000-0000-4000-8000-000000000302', '71000000-0000-4000-8000-000000000301', 'youtube', 'daily_channel_a2', 'daily_a2', 'connected', now()),
  ('73000000-0000-4000-8000-000000000303', '71000000-0000-4000-8000-000000000302', 'youtube', 'daily_channel_b', 'daily_b', 'connected', now());
insert into cosign_private.youtube_campaign_media_snapshots
  (connection_id, creator_user_id, video_id, video_url, title, published_at, retrieved_at, verified) values
  ('73000000-0000-4000-8000-000000000301', '71000000-0000-4000-8000-000000000301', 'dailyvid001', 'https://www.youtube.com/watch?v=dailyvid001', 'Start boundary', '2040-01-01 00:00+00', '2040-01-02 01:00+00', true),
  ('73000000-0000-4000-8000-000000000302', '71000000-0000-4000-8000-000000000301', 'dailyvid001', 'https://www.youtube.com/watch?v=dailyvid001', 'Duplicate', '2040-01-01 00:00+00', '2040-01-02 01:00+00', true),
  ('73000000-0000-4000-8000-000000000301', '71000000-0000-4000-8000-000000000301', 'dailyvid002', 'https://www.youtube.com/watch?v=dailyvid002', 'End boundary', '2040-01-02 00:00+00', '2040-01-02 01:00+00', true),
  ('73000000-0000-4000-8000-000000000303', '71000000-0000-4000-8000-000000000302', 'dailyvid003', 'https://www.youtube.com/watch?v=dailyvid003', 'Other owner', '2040-01-01 12:00+00', '2040-01-02 01:00+00', true);
do $$ begin
  if cosign_private.daily_quest_public_youtube_posts('71000000-0000-4000-8000-000000000301',
       '2040-01-01 00:00+00', '2040-01-02 00:00+00') <> 1
    or cosign_private.daily_quest_public_youtube_posts('71000000-0000-4000-8000-000000000302',
       '2040-01-01 00:00+00', '2040-01-02 00:00+00') <> 1
    or cosign_private.daily_quest_public_youtube_posts('71000000-0000-4000-8000-000000000301',
       '2040-01-01 00:00+00', '2040-01-02 01:00+00') <> 2 then
    raise exception 'YouTube evidence owner, distinctness, or time boundaries are wrong';
  end if;
  begin
    perform cosign_private.daily_quest_public_youtube_posts('71000000-0000-4000-8000-000000000301',
      '2040-01-01 00:00+00', '2040-01-03 00:00+00');
    raise exception 'oversized window accepted';
  exception when invalid_parameter_value then null;
  end;
  if has_function_privilege('authenticated', 'cosign_private.daily_quest_public_youtube_posts(uuid,timestamptz,timestamptz)', 'execute')
      or has_function_privilege('anon', 'cosign_private.daily_quest_public_youtube_posts(uuid,timestamptz,timestamptz)', 'execute')
      or has_function_privilege('service_role', 'cosign_private.daily_quest_public_youtube_posts(uuid,timestamptz,timestamptz)', 'execute') then
    raise exception 'private YouTube evidence counter is callable by a client';
  end if;
end $$;
do $$
declare v_owner uuid; v_time timestamptz; v_expected bigint;
begin
  select event.creator_user_id, event.occurred_at into strict v_owner, v_time
  from cosign_private.creator_verified_progress_events event
  join public.deal_deliverable_review_events review on review.id = event.source_event_id
  where event.source_type = 'deal_deliverable_approved' and review.event_type = 'approved'
  order by event.occurred_at, event.source_event_id limit 1;
  select count(distinct review.deliverable_id) into v_expected
  from cosign_private.creator_verified_progress_events event
  join public.deal_deliverable_review_events review on review.id = event.source_event_id
  where event.source_type = 'deal_deliverable_approved' and event.creator_user_id = v_owner
    and event.occurred_at = v_time and review.event_type = 'approved';
  if v_expected < 1 or cosign_private.daily_quest_approved_deliverables(v_owner, v_time,
      v_time + interval '1 microsecond') <> v_expected
    or cosign_private.daily_quest_approved_deliverables(v_owner,
      v_time - interval '1 microsecond', v_time) <> 0
    or cosign_private.daily_quest_approved_deliverables('71000000-0000-4000-8000-000000000301',
      v_time, v_time + interval '1 microsecond') <> 0 then
    raise exception 'approval evidence is not owner-scoped and half-open';
  end if;
  if has_function_privilege('authenticated', 'cosign_private.daily_quest_approved_deliverables(uuid,timestamptz,timestamptz)', 'execute') then
    raise exception 'private approval evidence counter is callable by a client';
  end if;
end $$;
rollback;
