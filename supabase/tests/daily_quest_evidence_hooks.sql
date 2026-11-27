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
drop trigger fail_daily_award_test on cosign_private.creator_credit_ledger_entries;
select cosign_private.process_daily_quest_evidence('71000000-0000-4000-8000-000000000801', 'public_youtube_posts');
update cosign_private.youtube_campaign_media_snapshots set title = 'Updated synthetic' where video_id = 'hookvideo02';
do $$ begin
 if (select count(*) from cosign_private.daily_quest_completions where creator_user_id = '71000000-0000-4000-8000-000000000801') <> 1
   or (select count(*) from cosign_private.creator_credit_ledger_entries where creator_user_id = '71000000-0000-4000-8000-000000000801' and source_type = 'daily_quest_completion' and amount = 5) <> 1
   or exists (select 1 from cosign_private.daily_quest_reconciliation_failures where creator_user_id = '71000000-0000-4000-8000-000000000801') then
   raise exception 'evidence retry failed or duplicated the award'; end if;
 if has_function_privilege('authenticated', 'cosign_private.process_daily_quest_evidence(uuid,text)', 'execute')
   or has_table_privilege('authenticated', 'cosign_private.daily_quest_reconciliation_failures', 'select') then
   raise exception 'private reconciliation exposed'; end if;
end $$;
-- A separate Creator receives the award directly from the second provider row.
insert into auth.users (id, email, created_at, updated_at, confirmed_at) values
 ('71000000-0000-4000-8000-000000000802', 'daily-hooks-b@example.test', now(), now(), now());
insert into public.profiles (id, kind, handle, display_name, owner_user_id, published_at) values
 ('72000000-0000-4000-8000-000000000802', 'creator', 'daily-hooks-b', 'Daily Hooks B', '71000000-0000-4000-8000-000000000802', now());
insert into public.creator_accounts (user_id, profile_id, onboarding_state, time_zone, time_zone_initialized) values
 ('71000000-0000-4000-8000-000000000802', '72000000-0000-4000-8000-000000000802', 'complete', 'UTC', true);
insert into public.creator_social_connections (id, creator_user_id, platform, provider_account_id, display_handle, state, ownership_verified_at) values
 ('73000000-0000-4000-8000-000000000802', '71000000-0000-4000-8000-000000000802', 'youtube', 'daily_hooks_channel_b', 'daily_hooks_b', 'connected', now());
insert into cosign_private.youtube_campaign_media_snapshots (connection_id, creator_user_id, video_id, video_url, title, published_at, retrieved_at, verified) values
 ('73000000-0000-4000-8000-000000000802', '71000000-0000-4000-8000-000000000802', 'hookvideo03', 'https://www.youtube.com/watch?v=hookvideo03', 'Synthetic', date_trunc('day', now() at time zone 'UTC') at time zone 'UTC', now(), true);
do $$ begin
 if exists (select 1 from cosign_private.daily_quest_completions where creator_user_id = '71000000-0000-4000-8000-000000000802') then
   raise exception 'YouTube hook awarded before the target'; end if;
end $$;
insert into cosign_private.youtube_campaign_media_snapshots (connection_id, creator_user_id, video_id, video_url, title, published_at, retrieved_at, verified) values
 ('73000000-0000-4000-8000-000000000802', '71000000-0000-4000-8000-000000000802', 'hookvideo04', 'https://www.youtube.com/watch?v=hookvideo04', 'Synthetic', date_trunc('day', now() at time zone 'UTC') at time zone 'UTC', now(), true);
do $$ begin
 if (select count(*) from cosign_private.daily_quest_completions where creator_user_id = '71000000-0000-4000-8000-000000000802') <> 1
   or (select count(*) from cosign_private.creator_credit_ledger_entries where creator_user_id = '71000000-0000-4000-8000-000000000802' and source_type = 'daily_quest_completion') <> 1 then
   raise exception 'YouTube hook did not award exactly once on target'; end if;
end $$;
-- Exercise the approval hook using an existing synthetic approved review from
-- the ordered fixture, with all account and ledger changes rolled back.
do $$ declare v_review uuid; v_creator uuid; begin
 select r.id, deal.creator_user_id into v_review, v_creator
 from public.deal_deliverable_review_events r
 join public.deal_deliverables d on d.id = r.deliverable_id
 join public.deals deal on deal.id = d.deal_id
 join public.creator_accounts a on a.user_id = deal.creator_user_id and a.onboarding_state = 'complete'
 left join cosign_private.creator_verified_progress_events e on e.source_type = 'deal_deliverable_approved' and e.source_event_id = r.id
 where r.event_type = 'approved' and e.source_event_id is null limit 1;
 if v_review is null then raise exception 'approved review fixture is unavailable'; end if;
 update public.creator_accounts set time_zone = 'UTC', time_zone_initialized = true where user_id = v_creator;
 insert into cosign_private.creator_verified_progress_events (source_type, source_event_id, creator_user_id, occurred_at)
 values ('deal_deliverable_approved', v_review, v_creator, now());
 if not exists (select 1 from cosign_private.daily_quest_completions c
   join cosign_private.creator_credit_ledger_entries l on l.source_type = 'daily_quest_completion' and l.source_event_id = c.completion_id
   where c.creator_user_id = v_creator and c.task_key = 'approved_deliverables' and l.amount = 5) then
   raise exception 'verified approval did not trigger daily completion'; end if;
end $$;
rollback;
select 'daily_quest_evidence_hooks PASS' as result;
