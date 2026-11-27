-- Disposable database only; no real accounts, rewards, or configuration changes.
begin;
insert into auth.users (id, email, created_at, updated_at, confirmed_at) values
 ('71000000-0000-4000-8000-000000000701', 'daily-snapshot-a@example.test', now(), now(), now()),
 ('71000000-0000-4000-8000-000000000702', 'daily-snapshot-b@example.test', now(), now(), now());
insert into public.profiles (id, kind, handle, display_name, owner_user_id, published_at) values
 ('72000000-0000-4000-8000-000000000701', 'creator', 'daily-snapshot-a', 'Daily A', '71000000-0000-4000-8000-000000000701', now()),
 ('72000000-0000-4000-8000-000000000702', 'creator', 'daily-snapshot-b', 'Daily B', '71000000-0000-4000-8000-000000000702', now());
insert into public.creator_accounts (user_id, profile_id, onboarding_state, time_zone, time_zone_initialized) values
 ('71000000-0000-4000-8000-000000000701', '72000000-0000-4000-8000-000000000701', 'complete', 'UTC', true),
 ('71000000-0000-4000-8000-000000000702', '72000000-0000-4000-8000-000000000702', 'complete', 'UTC', true);
insert into public.creator_social_connections (id, creator_user_id, platform, provider_account_id, display_handle, state, ownership_verified_at) values
 ('73000000-0000-4000-8000-000000000701', '71000000-0000-4000-8000-000000000701', 'youtube', 'daily_snapshot_channel', 'daily_snapshot', 'connected', now());
insert into cosign_private.youtube_campaign_media_snapshots (connection_id, creator_user_id, video_id, video_url, title, published_at, retrieved_at, verified) values
 ('73000000-0000-4000-8000-000000000701', '71000000-0000-4000-8000-000000000701', 'snapshot001', 'https://www.youtube.com/watch?v=snapshot001', 'Synthetic', date_trunc('day', now() at time zone 'UTC') at time zone 'UTC', now() - interval '1 second', true);
select set_config('request.jwt.claim.sub', '71000000-0000-4000-8000-000000000701', true);
set local role authenticated;
do $$ begin
 if public.get_my_daily_quest_snapshot() <> '{"state":"unavailable"}'::jsonb then raise exception 'disabled quest snapshot exposed a day'; end if;
end $$;
reset role;
update cosign_private.daily_quest_configuration set enabled = true, awards_enabled = false where singleton;
insert into cosign_private.daily_quest_rules (task_key, category, title, target, reward_credits, sort_order, enabled) values
 ('campaign_applications', 'recurring', 'Apply', 2, 10, 1, true),
 ('approved_deliverables', 'recurring', 'Approval', 1, 5, 2, true),
 ('public_youtube_posts', 'side', 'Publish', 1, 5, 3, true);
set local role authenticated;
do $$ declare result jsonb; task jsonb; begin
 result := public.get_my_daily_quest_snapshot();
 if result ->> 'state' <> 'ready' or jsonb_array_length(result -> 'quests') <> 3
    or (result ->> 'awards_enabled')::boolean then raise exception 'configured snapshot shape is incorrect'; end if;
 select value into task from jsonb_array_elements(result -> 'quests') where value ->> 'task_key' = 'campaign_applications';
 if task -> 'progress' <> 'null'::jsonb or (task ->> 'verification_available')::boolean then
   raise exception 'unresolved application eligibility represented as verified'; end if;
 select value into task from jsonb_array_elements(result -> 'quests') where value ->> 'task_key' = 'public_youtube_posts';
 if (task ->> 'progress')::int <> 1 or (task ->> 'completed')::boolean or task ? 'evidence_ids' then
   raise exception 'verified snapshot progress or receipt privacy incorrect'; end if;
end $$;
select set_config('request.jwt.claim.sub', '71000000-0000-4000-8000-000000000702', true);
do $$ declare result jsonb; task jsonb; begin
 result := public.get_my_daily_quest_snapshot();
 select value into task from jsonb_array_elements(result -> 'quests') where value ->> 'task_key' = 'public_youtube_posts';
 if (task ->> 'progress')::int <> 0 then raise exception 'snapshot leaked another Creator progress'; end if;
end $$;
reset role;
do $$ begin
 if has_function_privilege('anon', 'public.get_my_daily_quest_snapshot()', 'execute')
   or not has_function_privilege('authenticated', 'public.get_my_daily_quest_snapshot()', 'execute')
   or exists (select 1 from cosign_private.creator_credit_ledger_entries where creator_user_id in
      ('71000000-0000-4000-8000-000000000701', '71000000-0000-4000-8000-000000000702')) then
   raise exception 'snapshot privilege or read-only award boundary failed'; end if;
end $$;
rollback;
select 'daily_quest_owner_snapshot PASS' as result;
