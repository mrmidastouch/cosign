begin;
insert into auth.users (id, email, created_at, updated_at, confirmed_at) values
 ('71000000-0000-4000-8000-000000000951', 'daily-recovery@example.test', now(), now(), now()),
 ('71000000-0000-4000-8000-000000000952', 'daily-expired@example.test', now(), now(), now());
insert into public.profiles (id, kind, handle, display_name, owner_user_id, published_at) values
 ('72000000-0000-4000-8000-000000000951', 'creator', 'daily-recovery', 'Daily Recovery', '71000000-0000-4000-8000-000000000951', now()),
 ('72000000-0000-4000-8000-000000000952', 'creator', 'daily-expired', 'Daily Expired', '71000000-0000-4000-8000-000000000952', now());
insert into public.creator_accounts (user_id, profile_id, onboarding_state, time_zone, time_zone_initialized) values
 ('71000000-0000-4000-8000-000000000951', '72000000-0000-4000-8000-000000000951', 'complete', 'UTC', true),
 ('71000000-0000-4000-8000-000000000952', '72000000-0000-4000-8000-000000000952', 'complete', 'UTC', true);
insert into public.creator_social_connections (id, creator_user_id, platform, provider_account_id, display_handle, state, ownership_verified_at) values
 ('73000000-0000-4000-8000-000000000951', '71000000-0000-4000-8000-000000000951', 'youtube', 'daily_recovery_channel', 'daily_recovery', 'connected', now());
insert into cosign_private.daily_quest_rules (task_key, category, title, target, reward_credits, sort_order, enabled) values
 ('campaign_applications', 'recurring', 'Apply', 2, 10, 1, true),
 ('approved_deliverables', 'recurring', 'Approval', 1, 5, 2, true),
 ('public_youtube_posts', 'side', 'Publish', 1, 5, 3, true);
insert into cosign_private.youtube_campaign_media_snapshots (connection_id, creator_user_id, video_id, video_url, title, published_at, retrieved_at, verified) values
 ('73000000-0000-4000-8000-000000000951', '71000000-0000-4000-8000-000000000951', 'recovideo01', 'https://www.youtube.com/watch?v=recovideo01', 'Synthetic', date_trunc('day', now() at time zone 'UTC') at time zone 'UTC', now(), true);
update cosign_private.daily_quest_configuration set enabled = true, awards_enabled = true where singleton;
select cosign_private.ensure_daily_quest_day('71000000-0000-4000-8000-000000000951', clock_timestamp());
insert into cosign_private.daily_quest_reconciliation_failures (creator_user_id, task_key, failed_at, sqlstate_code) values
 ('71000000-0000-4000-8000-000000000951', 'public_youtube_posts', clock_timestamp(), 'P0001'),
 ('71000000-0000-4000-8000-000000000951', 'approved_deliverables', clock_timestamp(), 'P0001'),
 ('71000000-0000-4000-8000-000000000952', 'public_youtube_posts', clock_timestamp() - interval '2 days', 'P0001');
-- More than one batch of older, unrecoverable markers must not starve the
-- still-current assignment. These owners have no frozen day.
insert into auth.users (id, email, created_at, updated_at, confirmed_at)
 select ('74000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid,
   'expired-' || n || '@example.test', now(), now(), now() from generate_series(1, 101) n;
insert into cosign_private.daily_quest_reconciliation_failures (creator_user_id, task_key, failed_at, sqlstate_code)
 select ('74000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid,
   'public_youtube_posts', clock_timestamp() - interval '3 days', 'P0001' from generate_series(1, 101) n;
select set_config('request.jwt.claim.role', 'service_role', true);
set local role service_role;
do $$ begin
 if public.reconcile_daily_quest_uncaptured() <> 1 or public.reconcile_daily_quest_uncaptured() <> 0 then
   raise exception 'expected one idempotent recovery'; end if;
end $$;
reset role;
do $$ begin
 if not exists (select 1 from cosign_private.daily_quest_reconciliation_failures
   where creator_user_id = '71000000-0000-4000-8000-000000000951'
     and local_date is not null and evidence_ids = array['recovideo01']) then
   raise exception 'verified proof was not frozen before award retry'; end if;
end $$;
create function pg_temp.reject_daily_award_for_test() returns trigger language plpgsql as $$
begin if new.source_type = 'daily_quest_completion' then raise exception 'simulated_failure' using errcode = 'P0001'; end if; return new; end $$;
create trigger fail_daily_award_test before insert on cosign_private.creator_credit_ledger_entries
 for each row execute function pg_temp.reject_daily_award_for_test();
set local role service_role;
do $$ begin if public.reconcile_daily_quest_awards() <> 0 then raise exception 'failed award reported as posted'; end if; end $$;
reset role;
drop trigger fail_daily_award_test on cosign_private.creator_credit_ledger_entries;
delete from cosign_private.youtube_campaign_media_snapshots where creator_user_id = '71000000-0000-4000-8000-000000000951';
update cosign_private.daily_quest_reconciliation_failures set next_attempt_at = clock_timestamp() - interval '1 second'
 where creator_user_id = '71000000-0000-4000-8000-000000000951' and local_date is not null;
set local role service_role;
do $$ begin if public.reconcile_daily_quest_awards() <> 1 then raise exception 'frozen proof did not recover'; end if; end $$;
reset role;
do $$ begin
 if (select count(*) from cosign_private.daily_quest_completions where creator_user_id = '71000000-0000-4000-8000-000000000951') <> 1
   or (select count(*) from cosign_private.creator_credit_ledger_entries where creator_user_id = '71000000-0000-4000-8000-000000000951' and source_type = 'daily_quest_completion' and amount = 5) <> 1
   or (select count(*) from cosign_private.daily_quest_reconciliation_failures) <> 103
   or exists (select 1 from cosign_private.daily_quest_days where creator_user_id = '71000000-0000-4000-8000-000000000952')
   or has_function_privilege('authenticated', 'public.reconcile_daily_quest_uncaptured()', 'execute') then
   raise exception 'recovery changed unresolved cases, duplicated the award or widened access'; end if;
end $$;
rollback;
select 'daily_quest_uncaptured_recovery PASS' as result;
