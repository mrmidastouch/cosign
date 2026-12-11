-- Ordered disposable database only. These rows are rolled back.
begin;

-- 1. Verify seeded rule pool and safe default configuration.
do $$
declare
  v_recurring integer;
  v_side integer;
  v_enabled boolean;
  v_awards boolean;
begin
  select count(*) into v_recurring
    from cosign_private.daily_quest_rules
    where enabled and category = 'recurring'
      and task_key in ('campaign_applications', 'distinct_brand_replies', 'public_posts');
  select count(*) into v_side
    from cosign_private.daily_quest_rules
    where enabled and category = 'side'
      and task_key in ('approved_deliverables', 'metric_refresh');
  if v_recurring <> 3 or v_side <> 2 then
    raise exception 'expected 3 recurring and 2 side seeded daily quest rules, got % and %', v_recurring, v_side;
  end if;
  select enabled, awards_enabled into v_enabled, v_awards
    from cosign_private.daily_quest_configuration where singleton;
  if v_enabled or v_awards then
    raise exception 'daily_quest_configuration should stay disabled until explicitly enabled';
  end if;
end $$;

-- 2. Create synthetic Creator, two active Brand workspaces, and one revoked Brand workspace.
insert into auth.users (id, email, created_at, updated_at, confirmed_at) values
  ('71000000-0000-4000-8000-000000009101', 'daily-full-creator@example.test', now(), now(), now()),
  ('71000000-0000-4000-8000-000000009102', 'daily-full-brand-a@example.test', now(), now(), now()),
  ('71000000-0000-4000-8000-000000009103', 'daily-full-brand-b@example.test', now(), now(), now()),
  ('71000000-0000-4000-8000-000000009104', 'daily-full-brand-revoked@example.test', now(), now(), now());

insert into public.profiles (id, kind, handle, display_name, owner_user_id, published_at) values
  ('72000000-0000-4000-8000-000000009101', 'creator', 'daily-full-creator', 'Daily Full Creator', '71000000-0000-4000-8000-000000009101', now()),
  ('72000000-0000-4000-8000-000000009102', 'brand', 'daily-full-brand-a', 'Daily Full Brand A', '71000000-0000-4000-8000-000000009102', now()),
  ('72000000-0000-4000-8000-000000009103', 'brand', 'daily-full-brand-b', 'Daily Full Brand B', '71000000-0000-4000-8000-000000009103', now()),
  ('72000000-0000-4000-8000-000000009104', 'brand', 'daily-full-brand-revoked', 'Daily Full Brand Revoked', '71000000-0000-4000-8000-000000009104', now());

insert into public.creator_accounts (user_id, profile_id, onboarding_state, time_zone, time_zone_initialized) values
  ('71000000-0000-4000-8000-000000009101', '72000000-0000-4000-8000-000000009101', 'complete', 'UTC', true);

insert into public.brand_workspaces (id, profile_id, created_by_user_id, contact_email) values
  ('73000000-0000-4000-8000-000000009102', '72000000-0000-4000-8000-000000009102', '71000000-0000-4000-8000-000000009102', 'brand-a@example.test'),
  ('73000000-0000-4000-8000-000000009103', '72000000-0000-4000-8000-000000009103', '71000000-0000-4000-8000-000000009103', 'brand-b@example.test'),
  ('73000000-0000-4000-8000-000000009104', '72000000-0000-4000-8000-000000009104', '71000000-0000-4000-8000-000000009104', 'brand-revoked@example.test');

insert into public.brand_memberships (workspace_id, user_id, role, revoked_at) values
  ('73000000-0000-4000-8000-000000009102', '71000000-0000-4000-8000-000000009102', 'owner', null),
  ('73000000-0000-4000-8000-000000009103', '71000000-0000-4000-8000-000000009103', 'owner', null),
  ('73000000-0000-4000-8000-000000009104', '71000000-0000-4000-8000-000000009104', 'owner', now());

-- Force metric_refresh as the active side quest for deterministic testing of all 3 newly wired tasks.
update cosign_private.daily_quest_rules set enabled = false where task_key = 'approved_deliverables';
update cosign_private.daily_quest_configuration set enabled = true, awards_enabled = true where singleton;

-- 3. Verify snapshot initializes today's quests with verification_available = true for all rows.
select set_config('request.jwt.claim.sub', '71000000-0000-4000-8000-000000009101', true);
set local role authenticated;
do $$
declare
  v_snap jsonb := public.get_my_daily_quest_snapshot();
  v_unverified integer;
begin
  if v_snap->>'state' <> 'ready' or (v_snap->>'awards_enabled')::boolean is not true then
    raise exception 'expected ready snapshot with awards_enabled=true, got %', v_snap;
  end if;
  if jsonb_array_length(v_snap->'quests') <> 4 then
    raise exception 'expected 4 daily quests, got %', jsonb_array_length(v_snap->'quests');
  end if;
  select count(*) into v_unverified
    from jsonb_array_elements(v_snap->'quests') q
    where (q->>'verification_available')::boolean is not true or (q->>'progress')::integer <> 0;
  if v_unverified <> 0 then
    raise exception 'all seeded quests must expose verification_available=true and initial progress=0: %', v_snap;
  end if;
end $$;
reset role;

-- 4. Test campaign_applications trigger, deduplication by campaign_id, and award.
insert into public.campaigns (
  id, brand_workspace_id, kind, visibility, state, application_intake,
  latest_version, created_by_user_id, create_request_id
) values
  ('74000000-0000-4000-8000-000000009101', '73000000-0000-4000-8000-000000009102', 'ugc', 'invite_only', 'draft', 'closed', 2, '71000000-0000-4000-8000-000000009102', '74100000-0000-4000-8000-000000009101'),
  ('74000000-0000-4000-8000-000000009102', '73000000-0000-4000-8000-000000009103', 'ugc', 'invite_only', 'draft', 'closed', 1, '71000000-0000-4000-8000-000000009103', '74100000-0000-4000-8000-000000009102'),
  ('74000000-0000-4000-8000-000000009103', '73000000-0000-4000-8000-000000009104', 'ugc', 'invite_only', 'draft', 'closed', 1, '71000000-0000-4000-8000-000000009104', '74100000-0000-4000-8000-000000009103');

insert into public.campaign_versions (campaign_id, version, kind, title, brief) values
  ('74000000-0000-4000-8000-000000009101', 1, 'ugc', 'Campaign A v1', 'Brief'),
  ('74000000-0000-4000-8000-000000009101', 2, 'ugc', 'Campaign A v2', 'Brief'),
  ('74000000-0000-4000-8000-000000009102', 1, 'ugc', 'Campaign B v1', 'Brief'),
  ('74000000-0000-4000-8000-000000009103', 1, 'ugc', 'Campaign Revoked v1', 'Brief');

insert into public.campaign_applications (id, campaign_id, campaign_version, creator_user_id, creator_profile_id, state) values
  ('75000000-0000-4000-8000-000000009101', '74000000-0000-4000-8000-000000009101', 1, '71000000-0000-4000-8000-000000009101', '72000000-0000-4000-8000-000000009101', 'under_review'),
  ('75000000-0000-4000-8000-000000009102', '74000000-0000-4000-8000-000000009101', 2, '71000000-0000-4000-8000-000000009101', '72000000-0000-4000-8000-000000009101', 'under_review'),
  ('75000000-0000-4000-8000-000000009103', '74000000-0000-4000-8000-000000009102', 1, '71000000-0000-4000-8000-000000009101', '72000000-0000-4000-8000-000000009101', 'under_review'),
  ('75000000-0000-4000-8000-000000009104', '74000000-0000-4000-8000-000000009103', 1, '71000000-0000-4000-8000-000000009101', '72000000-0000-4000-8000-000000009101', 'under_review');

-- Two versions of Campaign A count as progress = 1, not completed.
insert into cosign_private.creator_verified_progress_events (source_type, source_event_id, creator_user_id, occurred_at) values
  ('campaign_application_submitted', '75000000-0000-4000-8000-000000009101', '71000000-0000-4000-8000-000000009101', clock_timestamp()),
  ('campaign_application_submitted', '75000000-0000-4000-8000-000000009102', '71000000-0000-4000-8000-000000009101', clock_timestamp());

set local role authenticated;
do $$
declare v_row jsonb;
begin
  select q into v_row from jsonb_array_elements(public.get_my_daily_quest_snapshot()->'quests') q where q->>'task_key' = 'campaign_applications';
  if v_row->>'progress' <> '1' or v_row->>'completed' <> 'false' then
    raise exception 'duplicate campaign versions should count once: %', v_row;
  end if;
end $$;
reset role;

-- Second distinct campaign completes campaign_applications and awards 10 Credits.
insert into cosign_private.creator_verified_progress_events (source_type, source_event_id, creator_user_id, occurred_at) values
  ('campaign_application_submitted', '75000000-0000-4000-8000-000000009103', '71000000-0000-4000-8000-000000009101', clock_timestamp());

do $$
begin
  if not exists (
    select 1 from cosign_private.daily_quest_completions c
    join cosign_private.creator_credit_ledger_entries l
      on l.source_type = 'daily_quest_completion' and l.source_event_id = c.completion_id
    where c.creator_user_id = '71000000-0000-4000-8000-000000009101'
      and c.task_key = 'campaign_applications'
      and l.amount = 10
  ) then
    raise exception 'campaign_applications completion or credit award missing';
  end if;
end $$;

-- 5. Test distinct_brand_replies active-Brand and active-deal eligibility + trigger.
insert into public.deals (id, application_id, campaign_id, campaign_version, brand_workspace_id, creator_user_id, creator_profile_id, accepted_by_user_id, stage) values
  ('76000000-0000-4000-8000-000000009101', '75000000-0000-4000-8000-000000009101', '74000000-0000-4000-8000-000000009101', 1, '73000000-0000-4000-8000-000000009102', '71000000-0000-4000-8000-000000009101', '72000000-0000-4000-8000-000000009101', '71000000-0000-4000-8000-000000009102', 'in_progress'),
  ('76000000-0000-4000-8000-000000009102', '75000000-0000-4000-8000-000000009103', '74000000-0000-4000-8000-000000009102', 1, '73000000-0000-4000-8000-000000009103', '71000000-0000-4000-8000-000000009101', '72000000-0000-4000-8000-000000009101', '71000000-0000-4000-8000-000000009103', 'read_only_archive'),
  ('76000000-0000-4000-8000-000000009103', '75000000-0000-4000-8000-000000009104', '74000000-0000-4000-8000-000000009103', 1, '73000000-0000-4000-8000-000000009104', '71000000-0000-4000-8000-000000009101', '72000000-0000-4000-8000-000000009101', '71000000-0000-4000-8000-000000009104', 'in_progress');

insert into public.contract_versions (deal_id, version, state, commercial_terms, created_by_user_id) values
  ('76000000-0000-4000-8000-000000009101', 1, 'draft_generated', '{}'::jsonb, '71000000-0000-4000-8000-000000009102'),
  ('76000000-0000-4000-8000-000000009102', 1, 'draft_generated', '{}'::jsonb, '71000000-0000-4000-8000-000000009103'),
  ('76000000-0000-4000-8000-000000009103', 1, 'draft_generated', '{}'::jsonb, '71000000-0000-4000-8000-000000009104');

-- Reply on archived deal and reply on revoked Brand workspace must not count.
insert into public.deal_private_messages (id, deal_id, thread_id, sender_user_id, body, sent_at)
  select '77000000-0000-4000-8000-000000009101', d.id, t.id, d.accepted_by_user_id, 'Archived brand msg', clock_timestamp() - interval '2 minutes'
  from public.deals d join public.deal_private_threads t on t.deal_id = d.id where d.id = '76000000-0000-4000-8000-000000009102';
insert into public.deal_private_messages (id, deal_id, thread_id, sender_user_id, body, sent_at)
  select '77000000-0000-4000-8000-000000009102', d.id, t.id, d.creator_user_id, 'Creator reply on archived deal', clock_timestamp() - interval '1 minute'
  from public.deals d join public.deal_private_threads t on t.deal_id = d.id where d.id = '76000000-0000-4000-8000-000000009102';

insert into public.deal_private_messages (id, deal_id, thread_id, sender_user_id, body, sent_at)
  select '77000000-0000-4000-8000-000000009103', d.id, t.id, d.accepted_by_user_id, 'Revoked brand msg', clock_timestamp() - interval '2 minutes'
  from public.deals d join public.deal_private_threads t on t.deal_id = d.id where d.id = '76000000-0000-4000-8000-000000009103';
insert into public.deal_private_messages (id, deal_id, thread_id, sender_user_id, body, sent_at)
  select '77000000-0000-4000-8000-000000009104', d.id, t.id, d.creator_user_id, 'Creator reply to revoked brand', clock_timestamp() - interval '1 minute'
  from public.deals d join public.deal_private_threads t on t.deal_id = d.id where d.id = '76000000-0000-4000-8000-000000009103';

set local role authenticated;
do $$
declare v_row jsonb;
begin
  select q into v_row from jsonb_array_elements(public.get_my_daily_quest_snapshot()->'quests') q where q->>'task_key' = 'distinct_brand_replies';
  if v_row->>'progress' <> '0' or v_row->>'completed' <> 'false' then
    raise exception 'archived deal or revoked brand reply should not count: %', v_row;
  end if;
end $$;
reset role;

-- Active deal with active Brand A -> progress = 1.
insert into public.deal_private_messages (id, deal_id, thread_id, sender_user_id, body, sent_at)
  select '77000000-0000-4000-8000-000000009105', d.id, t.id, d.accepted_by_user_id, 'Active brand A msg', clock_timestamp() - interval '2 minutes'
  from public.deals d join public.deal_private_threads t on t.deal_id = d.id where d.id = '76000000-0000-4000-8000-000000009101';
insert into public.deal_private_messages (id, deal_id, thread_id, sender_user_id, body, sent_at)
  select '77000000-0000-4000-8000-000000009106', d.id, t.id, d.creator_user_id, 'Creator reply to Brand A', clock_timestamp() - interval '1 minute'
  from public.deals d join public.deal_private_threads t on t.deal_id = d.id where d.id = '76000000-0000-4000-8000-000000009101';

-- Reactivate Deal B so Brand B becomes an active deal, then Creator replies -> completes distinct_brand_replies.
update public.deals set stage = 'in_progress' where id = '76000000-0000-4000-8000-000000009102';
insert into public.deal_private_messages (id, deal_id, thread_id, sender_user_id, body, sent_at)
  select '77000000-0000-4000-8000-000000009107', d.id, t.id, d.creator_user_id, 'Creator reply to active Brand B', clock_timestamp()
  from public.deals d join public.deal_private_threads t on t.deal_id = d.id where d.id = '76000000-0000-4000-8000-000000009102';

do $$
begin
  if not exists (
    select 1 from cosign_private.daily_quest_completions c
    join cosign_private.creator_credit_ledger_entries l
      on l.source_type = 'daily_quest_completion' and l.source_event_id = c.completion_id
    where c.creator_user_id = '71000000-0000-4000-8000-000000009101'
      and c.task_key = 'distinct_brand_replies'
      and l.amount = 10
  ) then
    raise exception 'distinct_brand_replies completion or credit award missing';
  end if;
end $$;

-- 6. Test metric_refresh trigger and completion.
insert into public.creator_social_connections (id, creator_user_id, platform, provider_account_id, display_handle, state, ownership_verified_at) values
  ('78000000-0000-4000-8000-000000009101', '71000000-0000-4000-8000-000000009101', 'tiktok', 'daily-full-tiktok', 'daily_full_tt', 'connected', now());

insert into cosign_private.daily_quest_social_metric_refresh_evidence (creator_user_id, connection_id, platform, observed_at) values
  ('71000000-0000-4000-8000-000000009101', '78000000-0000-4000-8000-000000009101', 'tiktok', clock_timestamp());

do $$
begin
  if not exists (
    select 1 from cosign_private.daily_quest_completions c
    join cosign_private.creator_credit_ledger_entries l
      on l.source_type = 'daily_quest_completion' and l.source_event_id = c.completion_id
    where c.creator_user_id = '71000000-0000-4000-8000-000000009101'
      and c.task_key = 'metric_refresh'
      and l.amount = 10
  ) then
    raise exception 'metric_refresh completion or credit award missing';
  end if;
end $$;

-- 7. Verify reconciliation failure check constraint accepts all newly wired task keys.
insert into cosign_private.daily_quest_reconciliation_failures (creator_user_id, task_key, failed_at, sqlstate_code) values
  ('71000000-0000-4000-8000-000000009101', 'campaign_applications', clock_timestamp(), 'P0001'),
  ('71000000-0000-4000-8000-000000009101', 'distinct_brand_replies', clock_timestamp(), 'P0001'),
  ('71000000-0000-4000-8000-000000009101', 'metric_refresh', clock_timestamp(), 'P0001');

rollback;
select 'daily_quest_full_wiring_and_seed PASS' as result;
