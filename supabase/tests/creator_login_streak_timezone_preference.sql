-- Run after 20261016000100_creator_login_streaks.sql and
-- 20261017000300_creator_timezone_preference.sql in a disposable database.
insert into auth.users (id) values
  ('c0000000-0000-0000-0000-000000000064'),
  ('c0000000-0000-0000-0000-000000000065'),
  ('c0000000-0000-0000-0000-000000000066');
insert into public.profiles (id, kind, handle, display_name, owner_user_id) values
  ('c1000000-0000-0000-0000-000000000064','creator','tz_creator_one','Timezone One','c0000000-0000-0000-0000-000000000064'),
  ('c1000000-0000-0000-0000-000000000065','creator','tz_creator_two','Timezone Two','c0000000-0000-0000-0000-000000000065'),
  ('c1000000-0000-0000-0000-000000000066','creator','tz_creator_three','Timezone Three','c0000000-0000-0000-0000-000000000066');
insert into public.creator_accounts (
  user_id, profile_id, onboarding_state, time_zone, time_zone_initialized
) values
  ('c0000000-0000-0000-0000-000000000064','c1000000-0000-0000-0000-000000000064','complete','UTC',false),
  ('c0000000-0000-0000-0000-000000000065','c1000000-0000-0000-0000-000000000065','complete','America/New_York',true),
  ('c0000000-0000-0000-0000-000000000066','c1000000-0000-0000-0000-000000000066','complete','America/New_York',true);

-- Verify one-time initialization, the compatibility RPC, same-day replay, and
-- the rule that a zone change cannot move the reward day within 24 hours.
select set_config('request.jwt.claim.sub','c0000000-0000-0000-0000-000000000064',false);
set role authenticated;
do $$
declare
  v_preference record;
  v_first record;
  v_replay record;
begin
  select * into v_preference
    from public.resolve_my_creator_time_zone('America/New_York');
  if v_preference.time_zone <> 'America/New_York'
      or not v_preference.is_initialized then
    raise exception 'initial time zone preference was not saved';
  end if;

  select * into v_preference
    from public.resolve_my_creator_time_zone('America/Los_Angeles');
  if v_preference.time_zone <> 'America/New_York' then
    raise exception 'device time zone replaced the saved preference';
  end if;

  select * into v_first from public.check_in_creator_streak();
  select * into v_replay
    from public.check_in_creator_streak('America/Los_Angeles');
  if v_first.time_zone <> 'America/New_York'
      or v_replay.time_zone <> 'America/New_York'
      or v_first.local_date <> v_replay.local_date
      or v_first.streak_days <> 1
      or v_replay.streak_days <> 1
      or v_first.daily_credits_awarded <> 5
      or v_replay.daily_credits_awarded <> 5
      or v_first.weekly_bonus_credits_awarded <> 0
      or v_replay.weekly_bonus_credits_awarded <> 0 then
    raise exception 'daily check-in or exact replay changed its saved zone or award';
  end if;

  perform * from public.set_my_creator_time_zone('America/New_York');
  begin
    perform * from public.set_my_creator_time_zone('America/Los_Angeles');
    raise exception 'zone change bypassed the 24-hour check-in window';
  exception when sqlstate 'P0001' then
    if sqlerrm <> 'creator_time_zone_change_wait' then raise; end if;
  end;
end;
$$;
reset role;

do $$
begin
  if (select count(*) from cosign_private.creator_login_streak_checkins
      where creator_user_id = 'c0000000-0000-0000-0000-000000000064') <> 1
      or (select count(*) from cosign_private.creator_credit_ledger_entries
      where creator_user_id = 'c0000000-0000-0000-0000-000000000064'
        and source_type = 'creator_daily_login') <> 1
      or (select count(*) from public.audit_events
      where actor_user_id = 'c0000000-0000-0000-0000-000000000064'
        and action = 'creator_login_streak_checkin') <> 1
      or (select time_zone from public.creator_accounts
      where user_id = 'c0000000-0000-0000-0000-000000000064') <> 'America/New_York' then
    raise exception 'check-in replay or rejected time zone change duplicated history';
  end if;
end;
$$;

-- A seventh consecutive local day posts the configured weekly bonus exactly
-- once. Replaying that date returns the same posted awards without new entries.
do $$
declare
  v_today date := (pg_catalog.clock_timestamp() at time zone 'America/New_York')::date;
begin
  insert into cosign_private.creator_login_streak_checkins (
    creator_user_id, local_date, time_zone, checked_in_at,
    streak_days, longest_streak_days
  )
  select 'c0000000-0000-0000-0000-000000000065', v_today - series.day_offset,
      'America/New_York', pg_catalog.clock_timestamp()
        - pg_catalog.make_interval(days => series.day_offset),
      7 - series.day_offset, 6
    from pg_catalog.generate_series(1, 6) as series(day_offset);
end;
$$;
select set_config('request.jwt.claim.sub','c0000000-0000-0000-0000-000000000065',false);
set role authenticated;
do $$
declare
  v_first record;
  v_replay record;
begin
  select * into v_first from public.check_in_creator_streak();
  select * into v_replay from public.check_in_creator_streak();
  if v_first.streak_days <> 7
      or v_first.longest_streak_days <> 7
      or v_first.daily_credits_awarded <> 5
      or v_first.weekly_bonus_credits_awarded <> 25
      or v_replay.streak_days <> 7
      or v_replay.daily_credits_awarded <> 5
      or v_replay.weekly_bonus_credits_awarded <> 25 then
    raise exception 'seventh-day streak or exact replay changed configured rewards';
  end if;
end;
$$;
reset role;
do $$
begin
  if (select count(*) from cosign_private.creator_login_streak_checkins
      where creator_user_id = 'c0000000-0000-0000-0000-000000000065') <> 7
      or (select count(*) from cosign_private.creator_credit_ledger_entries
      where creator_user_id = 'c0000000-0000-0000-0000-000000000065'
        and source_type in ('creator_daily_login','creator_weekly_streak_bonus')) <> 2 then
    raise exception 'seventh-day replay duplicated its check-in or Credits entries';
  end if;
end;
$$;

-- A zone change succeeds after the rolling 24-hour boundary; the next daily
-- claim uses the new saved zone and still awards only once for that date.
do $$
declare
  v_checked_in_at timestamptz := pg_catalog.clock_timestamp() - interval '25 hours';
  v_local_date date := (v_checked_in_at at time zone 'America/New_York')::date;
begin
  perform pg_catalog.set_config(
    'cosign.test.prior_local_date', v_local_date::text, false
  );
  insert into cosign_private.creator_login_streak_checkins (
    creator_user_id, local_date, time_zone, checked_in_at,
    streak_days, longest_streak_days
  ) values (
    'c0000000-0000-0000-0000-000000000066', v_local_date,
    'America/New_York', v_checked_in_at, 1, 1
  );
end;
$$;
select set_config('request.jwt.claim.sub','c0000000-0000-0000-0000-000000000066',false);
set role authenticated;
do $$
declare
  v_preference record;
  v_first record;
  v_replay record;
  v_prior_local_date date := current_setting('cosign.test.prior_local_date')::date;
  v_expected_streak integer;
begin
  select * into v_preference from public.set_my_creator_time_zone('UTC');
  if v_preference.time_zone <> 'UTC' then
    raise exception 'time zone was not changed after the cooldown';
  end if;

  select * into v_first from public.check_in_creator_streak();
  select * into v_replay
    from public.check_in_creator_streak('America/New_York');
  v_expected_streak := case
    when v_first.local_date = v_prior_local_date + 1 then 2
    else 1
  end;
  if v_first.time_zone <> 'UTC'
      or v_replay.time_zone <> 'UTC'
      or v_first.local_date <> v_replay.local_date
      or v_first.streak_days <> v_expected_streak
      or v_replay.streak_days <> v_expected_streak
      or v_first.daily_credits_awarded <> 5
      or v_replay.daily_credits_awarded <> 5 then
    raise exception 'post-cooldown claim did not use the saved zone and local-date streak cadence';
  end if;
end;
$$;
reset role;
do $$
begin
  if (select count(*) from cosign_private.creator_login_streak_checkins
      where creator_user_id = 'c0000000-0000-0000-0000-000000000066') <> 2
      or (select count(*) from cosign_private.creator_credit_ledger_entries
      where creator_user_id = 'c0000000-0000-0000-0000-000000000066'
        and source_type = 'creator_daily_login') <> 1 then
    raise exception 'post-cooldown exact replay duplicated the award';
  end if;
end;
$$;
