-- Disposable database only; all test awards and configuration are rolled back.
begin;
insert into auth.users (id, email, created_at, updated_at, confirmed_at) values
  ('71000000-0000-4000-8000-000000000501', 'daily-completion@example.test', now(), now(), now());
insert into public.profiles (id, kind, handle, display_name, owner_user_id, published_at) values
  ('72000000-0000-4000-8000-000000000501', 'creator', 'daily-completion', 'Daily Completion', '71000000-0000-4000-8000-000000000501', now());
insert into public.creator_accounts (user_id, profile_id, onboarding_state, time_zone, time_zone_initialized) values
  ('71000000-0000-4000-8000-000000000501', '72000000-0000-4000-8000-000000000501', 'complete', 'UTC', true);
insert into public.creator_social_connections (id, creator_user_id, platform, provider_account_id, display_handle, state, ownership_verified_at) values
  ('73000000-0000-4000-8000-000000000501', '71000000-0000-4000-8000-000000000501', 'youtube', 'daily_completion_channel', 'daily_completion', 'connected', now());
insert into cosign_private.daily_quest_days (creator_user_id, local_date, time_zone, starts_at, ends_at) values
  ('71000000-0000-4000-8000-000000000501', '2040-01-01', 'UTC', '2040-01-01 00:00+00', '2040-01-02 00:00+00');
insert into cosign_private.daily_quest_assignments (creator_user_id, local_date, task_key, category, title, target, reward_credits, position) values
  ('71000000-0000-4000-8000-000000000501', '2040-01-01', 'public_youtube_posts', 'side', 'Publish', 1, 5, 1),
  ('71000000-0000-4000-8000-000000000501', '2040-01-01', 'distinct_brand_replies', 'recurring', 'Reply', 1, 10, 2);
insert into cosign_private.youtube_campaign_media_snapshots (connection_id, creator_user_id, video_id, video_url, title, published_at, retrieved_at, verified) values
  ('73000000-0000-4000-8000-000000000501', '71000000-0000-4000-8000-000000000501', 'dailycomp01', 'https://www.youtube.com/watch?v=dailycomp01', 'Synthetic', '2040-01-01 01:00+00', '2040-01-01 02:00+00', true);
do $$
declare c uuid; retry uuid;
begin
  if cosign_private.complete_daily_quest_internal('71000000-0000-4000-8000-000000000501', '2040-01-01', 'public_youtube_posts', '2040-01-01 03:00+00') is not null then
    raise exception 'default-off configuration awarded Credits';
  end if;
  update cosign_private.daily_quest_configuration set enabled = true where singleton;
  if cosign_private.complete_daily_quest_internal('71000000-0000-4000-8000-000000000501', '2040-01-01', 'public_youtube_posts', '2040-01-01 03:00+00') is not null then
    raise exception 'disabled awards switch awarded Credits';
  end if;
  update cosign_private.daily_quest_configuration set awards_enabled = true where singleton;
  if cosign_private.complete_daily_quest_internal('71000000-0000-4000-8000-000000000501', '2040-01-01', 'public_youtube_posts', '2040-01-01 01:30+00') is not null
    or cosign_private.complete_daily_quest_internal('71000000-0000-4000-8000-000000000501', '2040-01-01', 'public_youtube_posts', '2040-01-02 00:00+00') is not null
    or cosign_private.complete_daily_quest_internal('71000000-0000-4000-8000-000000000501', '2040-01-01', 'distinct_brand_replies', '2040-01-01 03:00+00') is not null then
    raise exception 'unavailable evidence or out-of-window completion awarded Credits';
  end if;
  update cosign_private.daily_quest_assignments set target = 2 where creator_user_id = '71000000-0000-4000-8000-000000000501' and task_key = 'public_youtube_posts';
  if cosign_private.complete_daily_quest_internal('71000000-0000-4000-8000-000000000501', '2040-01-01', 'public_youtube_posts', '2040-01-01 03:00+00') is not null
    or cosign_private.complete_daily_quest_internal('71000000-0000-4000-8000-000000000999', '2040-01-01', 'public_youtube_posts', '2040-01-01 03:00+00') is not null then
    raise exception 'unmet target or different owner awarded Credits';
  end if;
  update cosign_private.daily_quest_assignments set target = 1 where creator_user_id = '71000000-0000-4000-8000-000000000501' and task_key = 'public_youtube_posts';
  c := cosign_private.complete_daily_quest_internal('71000000-0000-4000-8000-000000000501', '2040-01-01', 'public_youtube_posts', '2040-01-01 03:00+00');
  delete from cosign_private.youtube_campaign_media_snapshots where video_id = 'dailycomp01';
  retry := cosign_private.complete_daily_quest_internal('71000000-0000-4000-8000-000000000501', '2040-01-01', 'public_youtube_posts', '2040-01-03 00:00+00');
  if c is null or retry is distinct from c or not exists (select 1 from cosign_private.daily_quest_completions where completion_id = c and evidence_ids = array['dailycomp01'] and reward_credits = 5)
    or (select count(*) from cosign_private.creator_credit_ledger_entries where source_type = 'daily_quest_completion' and source_event_id = c and amount = 5) <> 1
    or (select count(*) from cosign_private.creator_credit_ledger_events e join cosign_private.creator_credit_ledger_entries l using (entry_id) where l.source_event_id = c and e.state = 'posted') <> 1 then
    raise exception 'completion receipt, frozen evidence, retry, or posted Credit is incorrect';
  end if;
  begin
    update cosign_private.daily_quest_completions set reward_credits = 10 where completion_id = c;
    raise exception 'completion allowed mutation';
  exception when object_not_in_prerequisite_state then null;
  end;
  if has_function_privilege('authenticated', 'cosign_private.complete_daily_quest_internal(uuid,date,text,timestamptz)', 'execute')
    or has_function_privilege('service_role', 'cosign_private.complete_daily_quest_internal(uuid,date,text,timestamptz)', 'execute')
    or has_table_privilege('authenticated', 'cosign_private.daily_quest_completions', 'select') then
    raise exception 'completion internals are exposed';
  end if;
  delete from cosign_private.daily_quest_days where creator_user_id = '71000000-0000-4000-8000-000000000501';
  if exists (select 1 from cosign_private.daily_quest_completions where completion_id = c) then
    raise exception 'account-owned completion did not cascade with its day';
  end if;
end $$;
rollback;
