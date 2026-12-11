-- Ordered disposable database only. These rows are rolled back.
begin;

insert into auth.users (id, email, created_at, updated_at) values
  ('71000000-0000-4000-8000-000000009201', 'daily-ig-creator-a@example.test', now(), now()),
  ('71000000-0000-4000-8000-000000009202', 'daily-ig-creator-b@example.test', now(), now());

insert into public.profiles (id, kind, handle, display_name, owner_user_id, published_at) values
  ('72000000-0000-4000-8000-000000009201', 'creator', 'daily-ig-a', 'Daily IG A', '71000000-0000-4000-8000-000000009201', now()),
  ('72000000-0000-4000-8000-000000009202', 'creator', 'daily-ig-b', 'Daily IG B', '71000000-0000-4000-8000-000000009202', now());

insert into public.creator_accounts (user_id, profile_id, onboarding_state, time_zone, time_zone_initialized) values
  ('71000000-0000-4000-8000-000000009201', '72000000-0000-4000-8000-000000009201', 'complete', 'UTC', true),
  ('71000000-0000-4000-8000-000000009202', '72000000-0000-4000-8000-000000009202', 'complete', 'UTC', true);

insert into public.creator_social_connections
  (id, creator_user_id, platform, provider_account_id, display_handle, state, ownership_verified_at) values
  ('73000000-0000-4000-8000-000000009201', '71000000-0000-4000-8000-000000009201', 'youtube', 'ig-test-yt-a', 'ig_test_yt_a', 'connected', now()),
  ('73000000-0000-4000-8000-000000009202', '71000000-0000-4000-8000-000000009201', 'tiktok', 'ig-test-tt-a', 'ig_test_tt_a', 'connected', now()),
  ('73000000-0000-4000-8000-000000009203', '71000000-0000-4000-8000-000000009201', 'instagram', 'ig-test-ig-a', 'ig_test_ig_a', 'connected', now()),
  ('73000000-0000-4000-8000-000000009204', '71000000-0000-4000-8000-000000009201', 'instagram', 'ig-test-ig-disconnected', 'ig_test_ig_disc', 'disconnected', now()),
  ('73000000-0000-4000-8000-000000009205', '71000000-0000-4000-8000-000000009202', 'instagram', 'ig-test-ig-b', 'ig_test_ig_b', 'healthy', now());

-- 1. Verify cross-provider evidence union, prefix isolation, owner scoping, window bounds, and connection state filtering.
insert into cosign_private.youtube_campaign_media_snapshots
  (connection_id, creator_user_id, video_id, video_url, title, published_at, retrieved_at, verified) values
  ('73000000-0000-4000-8000-000000009201', '71000000-0000-4000-8000-000000009201',
   '12345678901', 'https://www.youtube.com/watch?v=12345678901', 'Synthetic YT',
   '2040-01-01 00:00+00', '2040-01-01 01:00+00', true);

insert into cosign_private.creator_performance_snapshots
  (creator_user_id, connection_id, provider, provider_account_id, content_id, content_url, content_created_at,
   period_start_at, period_end_at, view_count, like_count, comment_count, share_count, retrieved_at, granted_scopes, verified) values
  ('71000000-0000-4000-8000-000000009201', '73000000-0000-4000-8000-000000009202', 'tiktok', 'ig-test-tt-a',
   '12345678901', 'https://www.tiktok.com/@a/video/12345678901', '2040-01-01 00:00+00',
   '2040-01-01 00:00+00', '2040-01-01 02:00+00', 0, 0, 0, 0, '2040-01-01 02:00+00', array['video.list'], true);

insert into cosign_private.instagram_campaign_media_snapshots
  (connection_id, creator_user_id, content_id, content_url, media_type, content_created_at, retrieved_at, verified) values
  -- Same numeric ID as YouTube & TikTok to prove provider prefixing prevents collisions.
  ('73000000-0000-4000-8000-000000009203', '71000000-0000-4000-8000-000000009201',
   '12345678901', 'https://www.instagram.com/reel/AbCdEf12345/', 'VIDEO',
   '2040-01-01 00:30+00', '2040-01-01 01:30+00', true),
  -- Outside the 2040-01-01 UTC day window (must be excluded).
  ('73000000-0000-4000-8000-000000009203', '71000000-0000-4000-8000-000000009201',
   '22222222222', 'https://www.instagram.com/p/NextDayPost/', 'IMAGE',
   '2040-01-02 00:00+00', '2040-01-02 00:30+00', true),
  -- Disconnected Instagram account (must be excluded).
  ('73000000-0000-4000-8000-000000009204', '71000000-0000-4000-8000-000000009201',
   '33333333333', 'https://www.instagram.com/p/DisconnectedPost/', 'IMAGE',
   '2040-01-01 00:15+00', '2040-01-01 01:00+00', true),
  -- Different creator's healthy Instagram account (must be excluded from Creator A, included for Creator B).
  ('73000000-0000-4000-8000-000000009205', '71000000-0000-4000-8000-000000009202',
   '44444444444', 'https://www.instagram.com/reel/CreatorBReel/', 'VIDEO',
   '2040-01-01 00:15+00', '2040-01-01 01:00+00', true);

do $$ begin
  -- Before Instagram retrieved_at (01:00), only YouTube is visible.
  if cosign_private.daily_quest_public_post_evidence(
       '71000000-0000-4000-8000-000000009201', '2040-01-01 00:00+00', '2040-01-02 00:00+00', '2040-01-01 01:00+00'
     ) <> array['youtube:12345678901'] then
    raise exception 'expected only youtube evidence at 01:00';
  end if;
  -- At 01:30, Instagram + YouTube are visible (disconnected & next-day & Creator B posts excluded).
  if cosign_private.daily_quest_public_post_evidence(
       '71000000-0000-4000-8000-000000009201', '2040-01-01 00:00+00', '2040-01-02 00:00+00', '2040-01-01 01:30+00'
     ) <> array['instagram:12345678901', 'youtube:12345678901'] then
    raise exception 'expected instagram + youtube evidence at 01:30';
  end if;
  -- At 03:00, all three providers are visible with distinct prefixes.
  if cosign_private.daily_quest_public_post_evidence(
       '71000000-0000-4000-8000-000000009201', '2040-01-01 00:00+00', '2040-01-02 00:00+00', '2040-01-01 03:00+00'
     ) <> array['instagram:12345678901', 'tiktok:12345678901', 'youtube:12345678901'] then
    raise exception 'expected instagram + tiktok + youtube evidence at 03:00';
  end if;
  -- Creator B sees only their own Instagram post.
  if cosign_private.daily_quest_public_post_evidence(
       '71000000-0000-4000-8000-000000009202', '2040-01-01 00:00+00', '2040-01-02 00:00+00', '2040-01-01 03:00+00'
     ) <> array['instagram:44444444444'] then
    raise exception 'expected creator B instagram evidence only';
  end if;
  if has_function_privilege('authenticated', 'cosign_private.process_daily_quest_instagram_snapshot()', 'execute') then
    raise exception 'instagram snapshot trigger function must not be executable by authenticated';
  end if;
end $$;

-- 2. End-to-end trigger completion & snapshot progress for Instagram public post.
insert into cosign_private.daily_quest_rules
  (task_key, category, title, target, reward_credits, sort_order, enabled)
values
  ('public_posts', 'recurring', 'Publish a public post', 1, 15, 3, true)
on conflict (task_key) do update
  set category = excluded.category,
      target = excluded.target,
      reward_credits = excluded.reward_credits,
      enabled = true;

update cosign_private.daily_quest_configuration
  set enabled = true, awards_enabled = true
  where singleton;

insert into cosign_private.instagram_campaign_media_snapshots
  (connection_id, creator_user_id, content_id, content_url, media_type, content_created_at, retrieved_at, verified) values
  ('73000000-0000-4000-8000-000000009203', '71000000-0000-4000-8000-000000009201',
   '99988877766', 'https://www.instagram.com/reel/TodayQuestReel/', 'VIDEO',
   date_trunc('day', now() at time zone 'UTC') at time zone 'UTC', now(), true);

do $$ begin
  if not exists (
    select 1
    from cosign_private.daily_quest_completions c
    join cosign_private.creator_credit_ledger_entries l
      on l.source_type = 'daily_quest_completion' and l.source_event_id = c.completion_id
    where c.creator_user_id = '71000000-0000-4000-8000-000000009201'
      and c.task_key = 'public_posts'
      and c.evidence_ids = array['instagram:99988877766']
      and l.amount = 15
  ) then
    raise exception 'instagram snapshot trigger did not complete public_posts quest and award credits';
  end if;
end $$;

-- Verify idempotency: re-running evidence processing must not duplicate ledger awards.
select cosign_private.process_daily_quest_evidence('71000000-0000-4000-8000-000000009201', 'public_posts');
do $$ begin
  if (select count(*) from cosign_private.creator_credit_ledger_entries
      where creator_user_id = '71000000-0000-4000-8000-000000009201'
        and source_type = 'daily_quest_completion') <> 1 then
    raise exception 'instagram public_posts reward was duplicated';
  end if;
end $$;

select set_config('request.jwt.claim.sub', '71000000-0000-4000-8000-000000009201', true);
set local role authenticated;
do $$ declare row jsonb; begin
  select q into row
  from jsonb_array_elements(public.get_my_daily_quest_snapshot()->'quests') q
  where q->>'task_key' = 'public_posts';
  if row->>'progress' <> '1' or row->>'completed' <> 'true' then
    raise exception 'instagram public_posts completion missing from owner snapshot: %', row;
  end if;
end $$;
reset role;

rollback;
select 'daily_quest_instagram_public_posts PASS' as result;
