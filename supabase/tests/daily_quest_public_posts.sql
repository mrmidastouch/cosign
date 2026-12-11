begin;
insert into auth.users (id, email, created_at, updated_at, confirmed_at) values
 ('71000000-0000-4000-8000-000000008971', 'daily-posts-joined@example.test', now(), now(), now());
insert into public.profiles (id, kind, handle, display_name, owner_user_id, published_at) values
 ('72000000-0000-4000-8000-000000008971', 'creator', 'daily-posts-joined', 'Daily Posts', '71000000-0000-4000-8000-000000008971', now());
insert into public.creator_accounts (user_id, profile_id, onboarding_state, time_zone, time_zone_initialized) values
 ('71000000-0000-4000-8000-000000008971', '72000000-0000-4000-8000-000000008971', 'complete', 'UTC', true);
insert into public.creator_social_connections (id, creator_user_id, platform, provider_account_id, display_handle, state, ownership_verified_at) values
 ('73000000-0000-4000-8000-000000008971', '71000000-0000-4000-8000-000000008971', 'youtube', 'daily-joined-youtube', 'joined_youtube', 'connected', now()),
 ('73000000-0000-4000-8000-000000008972', '71000000-0000-4000-8000-000000008971', 'tiktok', 'daily-joined-tiktok', 'joined_tiktok', 'connected', now());
insert into cosign_private.daily_quest_rules (task_key, category, title, target, reward_credits, sort_order, enabled) values
 ('campaign_applications', 'recurring', 'Apply', 2, 10, 1, true),
 ('approved_deliverables', 'recurring', 'Approval', 1, 5, 2, true),
 ('public_posts', 'side', 'Post today', 2, 5, 3, true);
do $$ begin
 begin
   insert into cosign_private.daily_quest_rules (task_key, category, title, target, reward_credits, sort_order, enabled)
    values ('public_youtube_posts', 'side', 'YouTube', 1, 5, 4, true);
   raise exception 'duplicate public post reward permitted';
 exception when unique_violation then null; end;
end $$;
update cosign_private.daily_quest_configuration set enabled = true, awards_enabled = true where singleton;
insert into cosign_private.youtube_campaign_media_snapshots (connection_id, creator_user_id, video_id, video_url, title, published_at, retrieved_at, verified) values
 ('73000000-0000-4000-8000-000000008971', '71000000-0000-4000-8000-000000008971', 'joinvideo01', 'https://www.youtube.com/watch?v=joinvideo01', 'Synthetic', date_trunc('day', now() at time zone 'UTC') at time zone 'UTC', now(), true);
select set_config('request.jwt.claim.sub', '71000000-0000-4000-8000-000000008971', true);
set local role authenticated;
do $$ declare row jsonb; begin
 select q into row from jsonb_array_elements(public.get_my_daily_quest_snapshot()->'quests') q where q->>'task_key' = 'public_posts';
 if row->>'progress' <> '1' or row->>'completed' <> 'false' then raise exception 'combined partial progress incorrect'; end if;
end $$;
reset role;
create function pg_temp.reject_joined_post_award() returns trigger language plpgsql as $$
begin if new.source_type = 'daily_quest_completion' then raise exception 'simulated_failure' using errcode = 'P0001'; end if; return new; end $$;
create trigger reject_joined_post_award before insert on cosign_private.creator_credit_ledger_entries
 for each row execute function pg_temp.reject_joined_post_award();
insert into cosign_private.creator_performance_snapshots
 (creator_user_id, connection_id, provider, provider_account_id, content_id, content_url, content_created_at, period_start_at, period_end_at,
  view_count, like_count, comment_count, share_count, retrieved_at, granted_scopes, verified) values
 ('71000000-0000-4000-8000-000000008971', '73000000-0000-4000-8000-000000008972', 'tiktok', 'daily-joined-tiktok', '123', 'https://www.tiktok.com/@a/video/123',
  date_trunc('day', now() at time zone 'UTC') at time zone 'UTC', date_trunc('day', now() at time zone 'UTC') at time zone 'UTC', now(), 0, 0, 0, 0, now(), array['video.list'], true);
do $$ begin
 if not exists (select 1 from cosign_private.daily_quest_reconciliation_failures
   where creator_user_id = '71000000-0000-4000-8000-000000008971' and task_key = 'public_posts'
     and evidence_ids = array['tiktok:123', 'youtube:joinvideo01']) then
   raise exception 'mixed provider proof was not preserved after failure'; end if;
end $$;
drop trigger reject_joined_post_award on cosign_private.creator_credit_ledger_entries;
delete from cosign_private.youtube_campaign_media_snapshots where creator_user_id = '71000000-0000-4000-8000-000000008971';
delete from cosign_private.creator_performance_snapshots where creator_user_id = '71000000-0000-4000-8000-000000008971';
select set_config('request.jwt.claim.role', 'service_role', true);
set local role service_role;
do $$ begin if public.reconcile_daily_quest_awards() <> 1 then raise exception 'mixed provider proof did not recover'; end if; end $$;
reset role;
do $$ begin
 if not exists (select 1 from cosign_private.daily_quest_completions c join cosign_private.creator_credit_ledger_entries l
   on l.source_type = 'daily_quest_completion' and l.source_event_id = c.completion_id
   where c.creator_user_id = '71000000-0000-4000-8000-000000008971' and c.task_key = 'public_posts'
     and c.evidence_ids = array['tiktok:123', 'youtube:joinvideo01'] and l.amount = 5) then
   raise exception 'mixed provider post completion missing'; end if;
end $$;
select cosign_private.process_daily_quest_evidence('71000000-0000-4000-8000-000000008971', 'public_posts');
do $$ begin
 if (select count(*) from cosign_private.creator_credit_ledger_entries where creator_user_id = '71000000-0000-4000-8000-000000008971' and source_type = 'daily_quest_completion') <> 1 then
   raise exception 'post reward duplicated'; end if;
end $$;
set local role authenticated;
do $$ declare row jsonb; begin
 select q into row from jsonb_array_elements(public.get_my_daily_quest_snapshot()->'quests') q where q->>'task_key' = 'public_posts';
 if row->>'progress' <> '2' or row->>'completed' <> 'true' then raise exception 'combined completion missing from snapshot'; end if;
end $$;
reset role;
rollback;
select 'daily_quest_public_posts PASS' as result;
