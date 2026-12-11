-- Disposable regression: retry verified proof after the local day has ended.
begin;
insert into auth.users (id, email, created_at, updated_at, confirmed_at) values
 ('71000000-0000-4000-8000-000000000901', 'daily-retry@example.test', now(), now(), now());
insert into public.profiles (id, kind, handle, display_name, owner_user_id, published_at) values
 ('72000000-0000-4000-8000-000000000901', 'creator', 'daily-retry', 'Daily Retry', '71000000-0000-4000-8000-000000000901', now());
insert into public.creator_accounts (user_id, profile_id, onboarding_state, time_zone, time_zone_initialized) values
 ('71000000-0000-4000-8000-000000000901', '72000000-0000-4000-8000-000000000901', 'complete', 'UTC', true);
insert into cosign_private.daily_quest_days (creator_user_id, local_date, time_zone, starts_at, ends_at) values
 ('71000000-0000-4000-8000-000000000901', '2020-01-01', 'UTC', '2020-01-01 00:00+00', '2020-01-02 00:00+00');
insert into cosign_private.daily_quest_assignments (creator_user_id, local_date, task_key, category, title, target, reward_credits, position) values
 ('71000000-0000-4000-8000-000000000901', '2020-01-01', 'public_youtube_posts', 'side', 'Publish', 2, 5, 1);
insert into cosign_private.daily_quest_reconciliation_failures (creator_user_id, task_key, local_date, evidence_ids, failed_at, sqlstate_code) values
 ('71000000-0000-4000-8000-000000000901', 'public_youtube_posts', '2020-01-01', array['retryvid001', 'retryvid002'], '2020-01-01 23:59:59+00', 'P0001'),
 ('71000000-0000-4000-8000-000000000901', 'approved_deliverables', null, null, '2020-01-01 23:59:59+00', 'P0001'),
 ('71000000-0000-4000-8000-000000000901', 'approved_deliverables', '2020-01-01', array['missing-assignment'], '2020-01-01 23:59:59+00', 'P0001');
select set_config('request.jwt.claim.role', 'service_role', true);
set local role service_role;
do $$ begin if public.reconcile_daily_quest_awards() <> 0 then raise exception 'disabled reconciliation awarded Credits'; end if; end $$;
reset role;
update cosign_private.daily_quest_configuration set enabled = true, awards_enabled = true where singleton;
set local role service_role;
do $$ begin
 if public.reconcile_daily_quest_awards() <> 1 or public.reconcile_daily_quest_awards() <> 0 then
   raise exception 'late retry did not award exactly once'; end if;
end $$;
reset role;
do $$ begin
 if not exists (select 1 from cosign_private.daily_quest_completions c
   join cosign_private.creator_credit_ledger_entries l on l.source_event_id = c.completion_id and l.source_type = 'daily_quest_completion'
   join cosign_private.creator_credit_ledger_events e on e.entry_id = l.entry_id and e.state = 'posted'
   where c.creator_user_id = '71000000-0000-4000-8000-000000000901' and c.evidence_ids = array['retryvid001','retryvid002']
     and c.completed_at = '2020-01-01 23:59:59+00' and l.amount = 5)
   or exists (select 1 from cosign_private.daily_quest_reconciliation_failures where creator_user_id = '71000000-0000-4000-8000-000000000901' and task_key = 'public_youtube_posts')
   or not exists (select 1 from cosign_private.daily_quest_reconciliation_failures where creator_user_id = '71000000-0000-4000-8000-000000000901' and local_date is not null and attempts = 1 and next_attempt_at > clock_timestamp())
   or not exists (select 1 from cosign_private.daily_quest_reconciliation_failures where creator_user_id = '71000000-0000-4000-8000-000000000901' and local_date is null)
   or has_function_privilege('authenticated', 'public.reconcile_daily_quest_awards()', 'execute')
   or has_function_privilege('anon', 'public.reconcile_daily_quest_awards()', 'execute') then
   raise exception 'retry receipt, review-only marker, or access boundary is incorrect'; end if;
end $$;
rollback;
select 'daily_quest_retry_evidence PASS' as result;
