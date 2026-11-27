-- Disposable-only: a bounded batch drains 101 synthetic frozen receipts.
begin;
insert into auth.users (id, email, created_at, updated_at, confirmed_at) values
 ('71000000-0000-4000-8000-000000000961', 'daily-batch@example.test', now(), now(), now());
insert into public.profiles (id, kind, handle, display_name, owner_user_id, published_at) values
 ('72000000-0000-4000-8000-000000000961', 'creator', 'daily-batch', 'Daily Batch', '71000000-0000-4000-8000-000000000961', now());
insert into public.creator_accounts (user_id, profile_id, onboarding_state, time_zone, time_zone_initialized) values
 ('71000000-0000-4000-8000-000000000961', '72000000-0000-4000-8000-000000000961', 'complete', 'UTC', true);
insert into cosign_private.daily_quest_days (creator_user_id, local_date, time_zone, starts_at, ends_at)
select '71000000-0000-4000-8000-000000000961', date '2020-01-01' + n, 'UTC',
  (date '2020-01-01' + n)::timestamp at time zone 'UTC', (date '2020-01-02' + n)::timestamp at time zone 'UTC'
from generate_series(0,100) n;
insert into cosign_private.daily_quest_assignments (creator_user_id, local_date, task_key, category, title, target, reward_credits, position)
select '71000000-0000-4000-8000-000000000961', date '2020-01-01' + n, 'public_youtube_posts', 'side', 'Publish', 1, 5, 1
from generate_series(0,100) n;
insert into cosign_private.daily_quest_reconciliation_failures (creator_user_id, task_key, local_date, evidence_ids, failed_at, sqlstate_code)
select '71000000-0000-4000-8000-000000000961', 'public_youtube_posts', date '2020-01-01' + n,
 array['synthetic-' || n::text], (date '2020-01-01' + n)::timestamp at time zone 'UTC' + interval '1 hour', 'P0001'
from generate_series(0,100) n;
update cosign_private.daily_quest_configuration set enabled = true, awards_enabled = true where singleton;
select set_config('request.jwt.claim.role', 'service_role', true);
set local role service_role;
do $$ begin
 if public.reconcile_daily_quest_awards() <> 100 then raise exception 'first batch did not respect the 100-row bound'; end if;
 if public.get_daily_quest_reconciliation_health() <> '{"due":1,"deferred":0,"review":0}'::jsonb then raise exception 'remaining due count was wrong'; end if;
 if public.reconcile_daily_quest_awards() <> 1 or public.reconcile_daily_quest_awards() <> 0 then
   raise exception 'subsequent bounded retries are not idempotent'; end if;
end $$;
reset role;
do $$ begin
 if (select count(*) from cosign_private.daily_quest_completions where creator_user_id = '71000000-0000-4000-8000-000000000961') <> 101
   or (select count(*) from cosign_private.creator_credit_ledger_entries where creator_user_id = '71000000-0000-4000-8000-000000000961' and source_type = 'daily_quest_completion') <> 101
   or (select count(*) from cosign_private.creator_credit_ledger_events e join cosign_private.creator_credit_ledger_entries l using (entry_id)
       where l.creator_user_id = '71000000-0000-4000-8000-000000000961' and l.source_type = 'daily_quest_completion' and e.state = 'posted') <> 101 then
   raise exception 'batch did not produce one receipt and one posted entry per day'; end if;
end $$;
rollback;
select 'daily_quest_reconciliation_batch PASS' as result;
