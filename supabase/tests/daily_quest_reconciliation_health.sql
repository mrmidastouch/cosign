begin;
insert into auth.users (id, email, created_at, updated_at, confirmed_at) values
 ('71000000-0000-4000-8000-000000000951', 'daily-health@example.test', now(), now(), now());
insert into cosign_private.daily_quest_reconciliation_failures
 (creator_user_id, task_key, local_date, evidence_ids, failed_at, sqlstate_code, next_attempt_at) values
 ('71000000-0000-4000-8000-000000000951', 'public_youtube_posts', '2020-01-01', array['one'], now(), 'P0001', now() - interval '1 minute'),
 ('71000000-0000-4000-8000-000000000951', 'public_youtube_posts', '2020-01-02', array['two'], now(), 'P0001', now() + interval '1 hour'),
 ('71000000-0000-4000-8000-000000000951', 'approved_deliverables', null, null, now(), 'P0001', now());
select set_config('request.jwt.claim.role', 'service_role', true);
set local role service_role;
do $$ declare status jsonb; begin
 status := public.get_daily_quest_reconciliation_health();
 if status <> '{"due":1,"deferred":1,"review":1}'::jsonb then raise exception 'queue health counts incorrect: %', status; end if;
end $$;
reset role;
do $$ begin
 if has_function_privilege('anon', 'public.get_daily_quest_reconciliation_health()', 'execute')
   or has_function_privilege('authenticated', 'public.get_daily_quest_reconciliation_health()', 'execute') then
   raise exception 'queue health exposed to client'; end if;
end $$;
rollback;
select 'daily_quest_reconciliation_health PASS' as result;
