-- Disposable-only: recovery uses a frozen day even after a time-zone change.
begin;
insert into auth.users (id, email, created_at, updated_at, confirmed_at) values
 ('71000000-0000-4000-8000-000000000971', 'daily-rollover@example.test', now(), now(), now());
insert into public.profiles (id, kind, handle, display_name, owner_user_id, published_at) values
 ('72000000-0000-4000-8000-000000000971', 'creator', 'daily-rollover', 'Daily Rollover', '71000000-0000-4000-8000-000000000971', now());
insert into public.creator_accounts (user_id, profile_id, onboarding_state, time_zone, time_zone_initialized) values
 ('71000000-0000-4000-8000-000000000971', '72000000-0000-4000-8000-000000000971', 'complete', 'Asia/Tokyo', true);
insert into cosign_private.daily_quest_days (creator_user_id, local_date, time_zone, starts_at, ends_at) values
 ('71000000-0000-4000-8000-000000000971', '2020-01-01', 'America/New_York', '2020-01-01 05:00+00', '2020-01-02 05:00+00'),
 ('71000000-0000-4000-8000-000000000971', '2020-01-03', 'Asia/Tokyo', '2020-01-02 15:00+00', '2020-01-03 15:00+00');
insert into cosign_private.daily_quest_assignments (creator_user_id, local_date, task_key, category, title, target, reward_credits, position) values
 ('71000000-0000-4000-8000-000000000971', '2020-01-01', 'public_youtube_posts', 'side', 'Publish', 1, 5, 1),
 ('71000000-0000-4000-8000-000000000971', '2020-01-03', 'public_youtube_posts', 'side', 'Publish', 1, 5, 1),
 ('71000000-0000-4000-8000-000000000971', '2020-01-01', 'approved_deliverables', 'recurring', 'Approval', 1, 5, 2);
insert into cosign_private.daily_quest_reconciliation_failures (creator_user_id, task_key, local_date, evidence_ids, failed_at, sqlstate_code) values
 ('71000000-0000-4000-8000-000000000971', 'public_youtube_posts', '2020-01-01', array['synthetic-proof'], '2020-01-02 04:59+00', 'P0001'),
 ('71000000-0000-4000-8000-000000000971', 'approved_deliverables', '2020-01-01', null, '2020-01-02 04:59+00', 'P0001');
update cosign_private.daily_quest_configuration set enabled = true, awards_enabled = true where singleton;
select set_config('request.jwt.claim.role', 'service_role', true);
set local role service_role;
do $$ begin
 if public.reconcile_daily_quest_uncaptured() <> 0 then raise exception 'expired uncaptured failure was recovered without proof'; end if;
 if public.reconcile_daily_quest_awards() <> 1 or public.reconcile_daily_quest_awards() <> 0 then
   raise exception 'frozen prior-day evidence was not recovered exactly once'; end if;
end $$;
reset role;
do $$ begin
 if (select count(*) from cosign_private.daily_quest_completions where creator_user_id = '71000000-0000-4000-8000-000000000971' and local_date = '2020-01-01') <> 1
   or exists (select 1 from cosign_private.daily_quest_completions where creator_user_id = '71000000-0000-4000-8000-000000000971' and local_date = '2020-01-03')
   or (select count(*) from cosign_private.creator_credit_ledger_entries where creator_user_id = '71000000-0000-4000-8000-000000000971' and source_type = 'daily_quest_completion') <> 1
   or not exists (select 1 from cosign_private.daily_quest_reconciliation_failures where creator_user_id = '71000000-0000-4000-8000-000000000971' and task_key = 'approved_deliverables' and evidence_ids is null)
   then raise exception 'rollover changed the frozen award or lost the review item'; end if;
end $$;
rollback;
select 'daily_quest_rollover_reconciliation PASS' as result;
