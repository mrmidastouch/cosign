-- Disposable database only; all test awards and configuration are rolled back.
begin;
insert into auth.users (id, email, created_at, updated_at, confirmed_at) values
  ('71000000-0000-4000-8000-000000000601', 'daily-erasure@example.test', now(), now(), now());
insert into public.profiles (id, kind, handle, display_name, owner_user_id, published_at) values
  ('72000000-0000-4000-8000-000000000601', 'creator', 'daily-erasure', 'Daily Completion', '71000000-0000-4000-8000-000000000601', now());
insert into public.creator_accounts (user_id, profile_id, onboarding_state, time_zone, time_zone_initialized) values
  ('71000000-0000-4000-8000-000000000601', '72000000-0000-4000-8000-000000000601', 'complete', 'UTC', true);
insert into public.creator_social_connections (id, creator_user_id, platform, provider_account_id, display_handle, state, ownership_verified_at) values
  ('73000000-0000-4000-8000-000000000601', '71000000-0000-4000-8000-000000000601', 'youtube', 'daily_erasure_channel', 'daily_erasure', 'connected', now());
insert into cosign_private.daily_quest_days (creator_user_id, local_date, time_zone, starts_at, ends_at) values
  ('71000000-0000-4000-8000-000000000601', '2040-01-01', 'UTC', '2040-01-01 00:00+00', '2040-01-02 00:00+00');
insert into cosign_private.daily_quest_assignments (creator_user_id, local_date, task_key, category, title, target, reward_credits, position) values
  ('71000000-0000-4000-8000-000000000601', '2040-01-01', 'public_youtube_posts', 'side', 'Publish', 1, 5, 1),
  ('71000000-0000-4000-8000-000000000601', '2040-01-01', 'distinct_brand_replies', 'recurring', 'Reply', 1, 10, 2);
insert into cosign_private.youtube_campaign_media_snapshots (connection_id, creator_user_id, video_id, video_url, title, published_at, retrieved_at, verified) values
  ('73000000-0000-4000-8000-000000000601', '71000000-0000-4000-8000-000000000601', 'dailycomp01', 'https://www.youtube.com/watch?v=dailycomp01', 'Synthetic', '2040-01-01 01:00+00', '2040-01-01 02:00+00', true);

insert into auth.users (id, email, created_at, updated_at, confirmed_at) values
 ('71000000-0000-4000-8000-000000000602', 'daily-other@example.test', now(), now(), now());
insert into cosign_private.daily_quest_days (creator_user_id, local_date, time_zone, starts_at, ends_at) values
 ('71000000-0000-4000-8000-000000000602', '2040-01-01', 'UTC', '2040-01-01 00:00+00', '2040-01-02 00:00+00');
insert into cosign_private.daily_quest_assignments (creator_user_id, local_date, task_key, category, title, target, reward_credits, position) values
 ('71000000-0000-4000-8000-000000000602', '2040-01-01', 'public_youtube_posts', 'side', 'Publish', 1, 5, 1);
insert into cosign_private.daily_quest_completions (creator_user_id, local_date, task_key, target, reward_credits, evidence_ids, completed_at) values
 ('71000000-0000-4000-8000-000000000602', '2040-01-01', 'public_youtube_posts', 1, 5, array['other'], '2040-01-01 03:00+00');
insert into cosign_private.creator_credit_ledger_entries (entry_id, creator_user_id, entry_type, source_type, source_event_id, amount, reason_code) values
 ('76000000-0000-4000-8000-000000000602', '71000000-0000-4000-8000-000000000602', 'award', 'daily_quest_completion', '77000000-0000-4000-8000-000000000602', 5, 'daily_quest_completed');
insert into cosign_private.creator_credit_ledger_events (entry_id, state, reason_code) values
 ('76000000-0000-4000-8000-000000000602', 'pending', 'daily_quest_award_pending');
update cosign_private.daily_quest_configuration set enabled = true, awards_enabled = true where singleton;
select cosign_private.complete_daily_quest_internal('71000000-0000-4000-8000-000000000601', '2040-01-01', 'public_youtube_posts', '2040-01-01 03:00+00');
do $$ begin
  begin
    delete from cosign_private.creator_credit_ledger_events where entry_id in
      (select entry_id from cosign_private.creator_credit_ledger_entries where creator_user_id = '71000000-0000-4000-8000-000000000601');
    raise exception 'Credit event deletion without erasure context was accepted';
  exception when object_not_in_prerequisite_state then
    if sqlerrm <> 'creator_credit_history_is_immutable' then raise; end if;
  end;
end $$;
do $test$ begin
 if to_regclass('cosign_private.daily_quest_reconciliation_failures') is not null then
   execute $$insert into cosign_private.daily_quest_reconciliation_failures (creator_user_id, task_key, failed_at, sqlstate_code)
     values ('71000000-0000-4000-8000-000000000601', 'public_youtube_posts', now(), 'P0001')$$;
 end if;
end $test$;
update public.creator_social_connections set state = 'disconnected', disconnected_at = now() where id = '73000000-0000-4000-8000-000000000601';
insert into cosign_private.account_deletion_requests
 (request_id, owner_user_id, status, requested_at, confirmed_at, scheduled_at, cancellation_deadline_at,
  deletion_started_at, worker_lease_until, erasure_phase, worker_lease_token, storage_cleanup_completed_at)
values ('74000000-0000-4000-8000-000000000601', '71000000-0000-4000-8000-000000000601',
 'processing', now() - interval '40 days', now() - interval '40 days', now() - interval '9 days',
 now() - interval '10 days', now() - interval '1 hour', now() + interval '5 minutes', 'relational',
 '75000000-0000-4000-8000-000000000601', now());
update cosign_private.account_lifecycle_policy_gates set disposition = 'not_applicable', reviewer_reference = 'disposable regression', approved_at = now();
update cosign_private.account_lifecycle_policy_control set deletion_execution_enabled = true, deletion_worker_ready = true,
 deletion_erasure_ready = true, policy_version = 'disposable-regression';
select pg_catalog.set_config('request.jwt.claim.role', 'service_role', true);
select pg_catalog.set_config('cosign.account_deletion_request_id', '74000000-0000-4000-8000-000000000601', true);
select pg_catalog.set_config('cosign.account_deletion_owner_user_id', '71000000-0000-4000-8000-000000000601', true);
do $$ begin
  begin
    delete from cosign_private.creator_credit_ledger_events where entry_id = '76000000-0000-4000-8000-000000000602';
    raise exception 'cross-owner Credit event deletion was accepted';
  exception when object_not_in_prerequisite_state then
    if sqlerrm <> 'creator_credit_history_is_immutable' then raise; end if;
  end;
end $$;
set local role service_role;
select public.prepare_account_deletion_relational_erasure('74000000-0000-4000-8000-000000000601',
 '75000000-0000-4000-8000-000000000601', '71000000-0000-4000-8000-000000000601');
reset role;
do $$ begin
 if exists (select 1 from cosign_private.daily_quest_days where creator_user_id = '71000000-0000-4000-8000-000000000601')
   or exists (select 1 from cosign_private.daily_quest_assignments where creator_user_id = '71000000-0000-4000-8000-000000000601')
   or exists (select 1 from cosign_private.daily_quest_completions where creator_user_id = '71000000-0000-4000-8000-000000000601')
   or exists (select 1 from cosign_private.creator_credit_ledger_entries where creator_user_id = '71000000-0000-4000-8000-000000000601')
   or not exists (select 1 from cosign_private.daily_quest_completions where creator_user_id = '71000000-0000-4000-8000-000000000602')
   or not exists (select 1 from cosign_private.creator_credit_ledger_events where entry_id = '76000000-0000-4000-8000-000000000602')
   or not exists (select 1 from cosign_private.account_deletion_requests where request_id = '74000000-0000-4000-8000-000000000601' and erasure_phase = 'auth') then
   raise exception 'relational erasure did not clean only the subject daily quest data';
 end if;
end $$;
do $test$ declare v_left bigint; begin
 if to_regclass('cosign_private.daily_quest_reconciliation_failures') is not null then
   execute $$select count(*) from cosign_private.daily_quest_reconciliation_failures
     where creator_user_id = '71000000-0000-4000-8000-000000000601'$$ into v_left;
   if v_left <> 0 then raise exception 'quest retry marker survived account erasure'; end if;
 end if;
end $test$;
rollback;
select 'daily_quest_account_erasure PASS' as result;
