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
-- A prior undated failure remains a review item; it must not absorb the
-- current frozen day's capture failure or prevent its eventual award.
insert into cosign_private.daily_quest_reconciliation_failures (creator_user_id, task_key, failed_at, sqlstate_code)
 values ('71000000-0000-4000-8000-000000000951', 'public_youtube_posts', clock_timestamp() - interval '2 days', 'P0001');
alter table cosign_private.youtube_campaign_media_snapshots rename to youtube_campaign_media_snapshots_unavailable;
select cosign_private.process_daily_quest_evidence('71000000-0000-4000-8000-000000000951', 'public_youtube_posts');
select cosign_private.process_daily_quest_evidence('71000000-0000-4000-8000-000000000951', 'public_youtube_posts');
alter table cosign_private.youtube_campaign_media_snapshots_unavailable rename to youtube_campaign_media_snapshots;
do $$ begin
 if (select count(*) from cosign_private.daily_quest_reconciliation_failures
   where creator_user_id = '71000000-0000-4000-8000-000000000951' and task_key = 'public_youtube_posts') <> 2
   or not exists (select 1 from cosign_private.daily_quest_reconciliation_failures f
      join cosign_private.daily_quest_days d on d.creator_user_id = f.creator_user_id and d.local_date = f.local_date
      where f.creator_user_id = '71000000-0000-4000-8000-000000000951' and f.evidence_ids is null
        and f.failed_at >= d.starts_at and f.failed_at < d.ends_at) then
   raise exception 'current failure was lost or duplicated'; end if;
end $$;
create function pg_temp.reject_daily_award_for_isolation() returns trigger language plpgsql as $$
begin if new.source_type = 'daily_quest_completion' then raise exception 'simulated_failure'; end if; return new; end $$;
create trigger fail_daily_award_isolation before insert on cosign_private.creator_credit_ledger_entries
 for each row execute function pg_temp.reject_daily_award_for_isolation();
select cosign_private.process_daily_quest_evidence('71000000-0000-4000-8000-000000000951', 'public_youtube_posts');
do $$ begin
 if not exists (select 1 from cosign_private.daily_quest_reconciliation_failures
   where creator_user_id = '71000000-0000-4000-8000-000000000951' and local_date is not null
     and evidence_ids = array['recovideo01']) then
   raise exception 'later ledger failure did not freeze available proof'; end if;
end $$;
drop trigger fail_daily_award_isolation on cosign_private.creator_credit_ledger_entries;
-- Separately exercise the recovery of an uncaptured dated marker.
update cosign_private.daily_quest_reconciliation_failures set evidence_ids = null
 where creator_user_id = '71000000-0000-4000-8000-000000000951' and local_date is not null;
select set_config('request.jwt.claim.role', 'service_role', true);
set local role service_role;
do $$ begin
 if public.reconcile_daily_quest_uncaptured() <> 1 or public.reconcile_daily_quest_uncaptured() <> 0 then
   raise exception 'current-day evidence was not recovered exactly once'; end if;
 if public.reconcile_daily_quest_awards() <> 1 or public.reconcile_daily_quest_awards() <> 0 then
   raise exception 'current-day award was not recovered exactly once'; end if;
end $$;
reset role;
do $$ begin
 if (select count(*) from cosign_private.daily_quest_completions where creator_user_id = '71000000-0000-4000-8000-000000000951') <> 1
   or (select count(*) from cosign_private.creator_credit_ledger_entries where creator_user_id = '71000000-0000-4000-8000-000000000951' and source_type = 'daily_quest_completion') <> 1
   or not exists (select 1 from cosign_private.daily_quest_reconciliation_failures where creator_user_id = '71000000-0000-4000-8000-000000000951' and local_date is null)
   then raise exception 'award duplicated or old review item lost'; end if;
end $$;
rollback;
select 'daily_quest_uncaptured_day_isolation PASS' as result;
