-- All fixtures and test-only switches are rolled back.
begin;
insert into auth.users (id, email, created_at, updated_at, confirmed_at) values
 ('71000000-0000-4000-8000-000000000801', 'daily-hooks@example.test', now(), now(), now());
insert into public.profiles (id, kind, handle, display_name, owner_user_id, published_at) values
 ('72000000-0000-4000-8000-000000000801', 'creator', 'daily-hooks', 'Daily Hooks', '71000000-0000-4000-8000-000000000801', now());
insert into public.creator_accounts (user_id, profile_id, onboarding_state, time_zone, time_zone_initialized) values
 ('71000000-0000-4000-8000-000000000801', '72000000-0000-4000-8000-000000000801', 'complete', 'UTC', true);
insert into public.creator_social_connections (id, creator_user_id, platform, provider_account_id, display_handle, state, ownership_verified_at) values
 ('73000000-0000-4000-8000-000000000801', '71000000-0000-4000-8000-000000000801', 'youtube', 'daily_hooks_channel', 'daily_hooks', 'connected', now());
insert into cosign_private.daily_quest_rules (task_key, category, title, target, reward_credits, sort_order, enabled) values
 ('campaign_applications', 'recurring', 'Apply', 2, 10, 1, true),
 ('approved_deliverables', 'recurring', 'Approval', 1, 5, 2, true),
 ('public_youtube_posts', 'side', 'Publish', 2, 5, 3, true);
insert into cosign_private.youtube_campaign_media_snapshots (connection_id, creator_user_id, video_id, video_url, title, published_at, retrieved_at, verified) values
 ('73000000-0000-4000-8000-000000000801', '71000000-0000-4000-8000-000000000801', 'hookvideo01', 'https://www.youtube.com/watch?v=hookvideo01', 'Synthetic', date_trunc('day', now() at time zone 'UTC') at time zone 'UTC', now(), true);
do $$ begin
 if exists (select 1 from cosign_private.daily_quest_days where creator_user_id = '71000000-0000-4000-8000-000000000801') then
   raise exception 'disabled hooks assigned a day'; end if;
end $$;
update cosign_private.daily_quest_configuration set enabled = true, awards_enabled = true where singleton;
-- Simulate a ledger failure; the provider write must still succeed and leave a
-- retry marker instead of losing the underlying verified media.
create function pg_temp.reject_daily_award_for_test() returns trigger language plpgsql as $$
begin if new.source_type = 'daily_quest_completion' then raise exception 'simulated_failure' using errcode = 'P0001'; end if; return new; end $$;
create trigger fail_daily_award_test before insert on cosign_private.creator_credit_ledger_entries
 for each row execute function pg_temp.reject_daily_award_for_test();
insert into cosign_private.youtube_campaign_media_snapshots (connection_id, creator_user_id, video_id, video_url, title, published_at, retrieved_at, verified) values
 ('73000000-0000-4000-8000-000000000801', '71000000-0000-4000-8000-000000000801', 'hookvideo02', 'https://www.youtube.com/watch?v=hookvideo02', 'Synthetic', date_trunc('day', now() at time zone 'UTC') at time zone 'UTC', now(), true);
do $$ begin
 if not exists (select 1 from cosign_private.youtube_campaign_media_snapshots where video_id = 'hookvideo02')
   or not exists (select 1 from cosign_private.daily_quest_reconciliation_failures where creator_user_id = '71000000-0000-4000-8000-000000000801' and sqlstate_code = 'P0001')
   or exists (select 1 from cosign_private.daily_quest_completions where creator_user_id = '71000000-0000-4000-8000-000000000801') then
   raise exception 'evidence failure was not isolated and recorded'; end if;
end $$;
do $$ begin
 if not exists (select 1 from cosign_private.daily_quest_reconciliation_failures f
   join cosign_private.daily_quest_assignments a on a.creator_user_id = f.creator_user_id and a.local_date = f.local_date and a.task_key = f.task_key
   where f.creator_user_id = '71000000-0000-4000-8000-000000000801'
     and f.evidence_ids = array['hookvideo01','hookvideo02'] and a.target = 2 and a.reward_credits = 5) then
   raise exception 'failure did not freeze assignment and verified proof'; end if;
end $$;
drop trigger fail_daily_award_test on cosign_private.creator_credit_ledger_entries;
delete from cosign_private.youtube_campaign_media_snapshots where creator_user_id = '71000000-0000-4000-8000-000000000801';
select set_config('request.jwt.claim.role', 'service_role', true);
set local role service_role;
do $$ begin if public.reconcile_daily_quest_awards() <> 1 then raise exception 'captured proof did not recover'; end if; end $$;
reset role;
do $$ begin
 if not exists (select 1 from cosign_private.daily_quest_completions c join cosign_private.creator_credit_ledger_entries l
    on l.source_event_id = c.completion_id and l.source_type = 'daily_quest_completion'
    where c.creator_user_id = '71000000-0000-4000-8000-000000000801' and c.evidence_ids = array['hookvideo01','hookvideo02'] and l.amount = 5)
   or exists (select 1 from cosign_private.daily_quest_reconciliation_failures where creator_user_id = '71000000-0000-4000-8000-000000000801') then
   raise exception 'captured proof recovery changed or duplicated the reward'; end if;
end $$;
rollback;
select 'daily_quest_retry_capture PASS' as result;
