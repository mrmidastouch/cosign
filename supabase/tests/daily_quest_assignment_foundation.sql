-- Disposable database only: enable test rules inside a rolled-back transaction.
begin;
insert into auth.users (id, email, created_at, updated_at, confirmed_at)
values ('71000000-0000-4000-8000-000000000401', 'daily-assignment@example.test', now(), now(), now());
insert into public.profiles (id, kind, handle, display_name, owner_user_id, published_at)
values ('72000000-0000-4000-8000-000000000401', 'creator', 'daily-assignment', 'Daily Assignment', '71000000-0000-4000-8000-000000000401', now());
insert into public.creator_accounts (user_id, profile_id, onboarding_state, time_zone, time_zone_initialized)
values ('71000000-0000-4000-8000-000000000401', '72000000-0000-4000-8000-000000000401', 'complete', 'America/New_York', true);
do $$ begin
  if cosign_private.ensure_daily_quest_day('71000000-0000-4000-8000-000000000401', '2026-03-08 12:00+00') is not null then
    raise exception 'default-off daily quest configuration assigned tasks';
  end if;
end $$;
update cosign_private.daily_quest_configuration set enabled = true where singleton;
insert into cosign_private.daily_quest_rules (task_key, category, title, target, reward_credits, sort_order, enabled)
values ('campaign_applications', 'recurring', 'Apply to campaigns', 2, 10, 1, true);
do $$ begin
  if cosign_private.ensure_daily_quest_day('71000000-0000-4000-8000-000000000401', '2026-03-08 12:00+00') is not null then
    raise exception 'incomplete quest pool created an assignment';
  end if;
end $$;
insert into cosign_private.daily_quest_rules (task_key, category, title, target, reward_credits, sort_order, enabled) values
  ('distinct_brand_replies', 'recurring', 'Reply to Brands', 2, 10, 2, true),
  ('public_youtube_posts', 'side', 'Publish a public video', 1, 5, 3, true),
  ('approved_deliverables', 'side', 'Get work approved', 1, 5, 4, true);
update public.creator_accounts set time_zone_initialized = false where user_id = '71000000-0000-4000-8000-000000000401';
do $$ begin
  if cosign_private.ensure_daily_quest_day('71000000-0000-4000-8000-000000000401', '2026-03-08 12:00+00') is not null then
    raise exception 'assignment used an uninitialized time zone';
  end if;
end $$;
update public.creator_accounts set time_zone_initialized = true where user_id = '71000000-0000-4000-8000-000000000401';
do $$ declare first_side text; second_side text; assigned date; ledger_before bigint; begin
  select count(*) into ledger_before from cosign_private.creator_credit_ledger_entries
    where creator_user_id = '71000000-0000-4000-8000-000000000401';
  assigned := cosign_private.ensure_daily_quest_day('71000000-0000-4000-8000-000000000401', '2026-03-08 12:00+00');
  if assigned is distinct from date '2026-03-08'
      or (select count(*) from cosign_private.daily_quest_assignments where creator_user_id = '71000000-0000-4000-8000-000000000401' and local_date = '2026-03-08') <> 3
      or not exists (select 1 from cosign_private.daily_quest_days where creator_user_id = '71000000-0000-4000-8000-000000000401'
        and local_date = '2026-03-08' and time_zone = 'America/New_York' and ends_at - starts_at = interval '23 hours') then
    raise exception 'daily assignment or spring DST window is incorrect';
  end if;
  select task_key into strict first_side from cosign_private.daily_quest_assignments
    where creator_user_id = '71000000-0000-4000-8000-000000000401' and local_date = '2026-03-08' and category = 'side';
  update cosign_private.daily_quest_rules set title = 'Changed later', reward_credits = 99 where task_key = 'campaign_applications';
  assigned := cosign_private.ensure_daily_quest_day('71000000-0000-4000-8000-000000000401', '2026-03-08 13:00+00');
  if assigned is distinct from date '2026-03-08'
      or not exists (select 1 from cosign_private.daily_quest_assignments where creator_user_id = '71000000-0000-4000-8000-000000000401'
        and local_date = '2026-03-08' and task_key = 'campaign_applications' and title = 'Apply to campaigns' and reward_credits = 10) then
    raise exception 'same-day retry changed frozen task terms';
  end if;
  update public.creator_accounts set time_zone = 'Asia/Tokyo' where user_id = '71000000-0000-4000-8000-000000000401';
  if cosign_private.ensure_daily_quest_day('71000000-0000-4000-8000-000000000401', '2026-03-09 02:00+00') is not null then
    raise exception 'overlapping time-zone window created another assignment';
  end if;
  update public.creator_accounts set time_zone = 'America/New_York' where user_id = '71000000-0000-4000-8000-000000000401';
  if cosign_private.ensure_daily_quest_day('71000000-0000-4000-8000-000000000401', '2026-03-09 12:00+00') is distinct from date '2026-03-09' then
    raise exception 'next local day did not receive assignments';
  end if;
  select task_key into strict second_side from cosign_private.daily_quest_assignments
    where creator_user_id = '71000000-0000-4000-8000-000000000401' and local_date = '2026-03-09' and category = 'side';
  if first_side = second_side then raise exception 'side quest did not rotate'; end if;
  assigned := cosign_private.ensure_daily_quest_day('71000000-0000-4000-8000-000000000401', '2026-11-01 12:00+00');
  if assigned is distinct from date '2026-11-01'
      or not exists (select 1 from cosign_private.daily_quest_days where creator_user_id = '71000000-0000-4000-8000-000000000401'
        and local_date = '2026-11-01' and ends_at - starts_at = interval '25 hours') then
    raise exception 'fall DST window is incorrect';
  end if;
  if has_function_privilege('authenticated', 'cosign_private.ensure_daily_quest_day(uuid,timestamptz)', 'execute')
      or has_function_privilege('anon', 'cosign_private.ensure_daily_quest_day(uuid,timestamptz)', 'execute')
      or has_table_privilege('authenticated', 'cosign_private.daily_quest_assignments', 'select,insert,update,delete') then
    raise exception 'daily assignment internals exposed to a client';
  end if;
  if (select count(*) from cosign_private.creator_credit_ledger_entries
      where creator_user_id = '71000000-0000-4000-8000-000000000401') <> ledger_before then
    raise exception 'assignment unexpectedly wrote a Credit award';
  end if;
end $$;
rollback;
