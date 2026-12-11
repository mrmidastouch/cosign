-- Keep a Creator's check-in calendar tied to one saved IANA time zone. The
-- client may initialize an unset preference once, then changes it only through
-- the explicit settings RPC. Check-ins always read the stored value.

alter table public.creator_accounts
  add column time_zone_initialized boolean not null default false;

-- Existing check-ins already persisted the Creator's zone. Preserve it as a
-- saved preference so the new app does not replace it with the device zone.
update public.creator_accounts account
  set time_zone_initialized = true
  where exists (
    select 1
      from cosign_private.creator_login_streak_checkins checkin
      where checkin.creator_user_id = account.user_id
  );

create function public.resolve_my_creator_time_zone(p_initial_time_zone text)
returns table (time_zone text, is_initialized boolean)
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_saved_time_zone text;
  v_initialized boolean;
begin
  perform cosign_private.require_complete_creator(v_actor);

  if p_initial_time_zone is null
      or p_initial_time_zone <> pg_catalog.btrim(p_initial_time_zone)
      or not exists (
        select 1 from pg_catalog.pg_timezone_names zone
        where zone.name = p_initial_time_zone
      ) then
    raise exception 'creator_time_zone_invalid' using errcode = '22023';
  end if;

  select account.time_zone, account.time_zone_initialized
    into v_saved_time_zone, v_initialized
    from public.creator_accounts account
    where account.user_id = v_actor
    for update;
  if not found then
    raise exception 'creator_account_unavailable' using errcode = '42501';
  end if;

  if not v_initialized then
    update public.creator_accounts account
      set time_zone = p_initial_time_zone,
          time_zone_initialized = true
      where account.user_id = v_actor
      returning account.time_zone, account.time_zone_initialized
        into v_saved_time_zone, v_initialized;
  end if;

  time_zone := v_saved_time_zone;
  is_initialized := v_initialized;
  return next;
end;
$$;
revoke all on function public.resolve_my_creator_time_zone(text)
  from public, anon, authenticated;
grant execute on function public.resolve_my_creator_time_zone(text) to authenticated;

create function public.set_my_creator_time_zone(p_time_zone text)
returns table (time_zone text, is_initialized boolean)
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_now timestamptz;
  v_saved_time_zone text;
  v_initialized boolean;
  v_latest_checkin_at timestamptz;
  v_latest_local_date date;
  v_new_local_date date;
begin
  perform cosign_private.require_complete_creator(v_actor);
  if p_time_zone is null
      or p_time_zone <> pg_catalog.btrim(p_time_zone)
      or not exists (
        select 1 from pg_catalog.pg_timezone_names zone
        where zone.name = p_time_zone
      ) then
    raise exception 'creator_time_zone_invalid' using errcode = '22023';
  end if;

  select account.time_zone, account.time_zone_initialized
    into v_saved_time_zone, v_initialized
    from public.creator_accounts account
    where account.user_id = v_actor
    for update;
  if not found then
    raise exception 'creator_account_unavailable' using errcode = '42501';
  end if;
  v_now := pg_catalog.clock_timestamp();

  if p_time_zone is distinct from v_saved_time_zone then
    select checkin.checked_in_at, checkin.local_date
      into v_latest_checkin_at, v_latest_local_date
      from cosign_private.creator_login_streak_checkins checkin
      where checkin.creator_user_id = v_actor
      order by checkin.checked_in_at desc, checkin.local_date desc
      limit 1;

    -- Explicit zone changes wait until the prior check-in is at least 24
    -- hours old. This prevents moving the local calendar across midnight to
    -- claim twice in one rolling 24-hour period. Same-zone claims remain on
    -- the local calendar and can occur after a 23-hour DST day.
    if v_latest_checkin_at > v_now - interval '24 hours' then
      raise exception 'creator_time_zone_change_wait' using errcode = 'P0001';
    end if;

    -- Do not move the streak calendar backward. An east/west zone change can
    -- be saved once the new zone's date has reached the most recent check-in.
    if v_latest_local_date is not null then
      v_new_local_date := (v_now at time zone p_time_zone)::date;
      if v_new_local_date < v_latest_local_date then
        raise exception 'creator_time_zone_change_date_wait' using errcode = 'P0001';
      end if;
    end if;
  end if;

  update public.creator_accounts account
    set time_zone = p_time_zone,
        time_zone_initialized = true
    where account.user_id = v_actor
    returning account.time_zone, account.time_zone_initialized
      into v_saved_time_zone, v_initialized;

  time_zone := v_saved_time_zone;
  is_initialized := v_initialized;
  return next;
end;
$$;
revoke all on function public.set_my_creator_time_zone(text)
  from public, anon, authenticated;
grant execute on function public.set_my_creator_time_zone(text) to authenticated;

create function cosign_private.record_creator_streak_checkin(
  p_creator_user_id uuid,
  p_time_zone text
)
returns table (
  local_date date,
  time_zone text,
  streak_days integer,
  longest_streak_days integer,
  checkins_this_week integer,
  daily_credits_awarded integer,
  weekly_bonus_credits_awarded integer
)
language plpgsql security definer set search_path = ''
as $$
declare
  v_now timestamptz;
  v_local_date date;
  v_checkin_id uuid;
  v_checkin_time_zone text;
  v_previous_date date;
  v_previous_streak integer;
  v_streak integer;
  v_longest integer;
  v_week_start date;
  v_existing cosign_private.creator_login_streak_checkins%rowtype;
begin
  if p_creator_user_id is null or p_time_zone is null
      or not exists (
        select 1 from pg_catalog.pg_timezone_names zone
        where zone.name = p_time_zone
      ) then
    raise exception 'creator_time_zone_invalid' using errcode = '22023';
  end if;

  perform 1 from public.creator_accounts account
    where account.user_id = p_creator_user_id for update;
  if not found then
    raise exception 'creator_account_unavailable' using errcode = '42501';
  end if;

  v_now := pg_catalog.clock_timestamp();
  v_local_date := (v_now at time zone p_time_zone)::date;

  select * into v_existing
    from cosign_private.creator_login_streak_checkins checkin
    where checkin.creator_user_id = p_creator_user_id
      and checkin.local_date = v_local_date;

  if found then
    v_checkin_id := v_existing.checkin_id;
    v_checkin_time_zone := v_existing.time_zone;
    v_streak := v_existing.streak_days;
    v_longest := v_existing.longest_streak_days;
  else
    select checkin.local_date, checkin.streak_days
      into v_previous_date, v_previous_streak
      from cosign_private.creator_login_streak_checkins checkin
      where checkin.creator_user_id = p_creator_user_id
      order by checkin.local_date desc
      limit 1;

    if found and v_previous_date = v_local_date - 1 then
      v_streak := v_previous_streak + 1;
    else
      v_streak := 1;
    end if;

    select coalesce(max(checkin.longest_streak_days), 0)
      into v_longest
      from cosign_private.creator_login_streak_checkins checkin
      where checkin.creator_user_id = p_creator_user_id;
    v_longest := greatest(v_longest, v_streak);

    insert into cosign_private.creator_login_streak_checkins (
      creator_user_id, local_date, time_zone, checked_in_at,
      streak_days, longest_streak_days
    ) values (
      p_creator_user_id, v_local_date, p_time_zone, v_now,
      v_streak, v_longest
    ) returning checkin_id into v_checkin_id;
    v_checkin_time_zone := p_time_zone;

    perform cosign_private.award_creator_login_streak_credit_internal(
      p_creator_user_id, 'creator_daily_login', v_checkin_id
    );
    if v_streak % 7 = 0 then
      perform cosign_private.award_creator_login_streak_credit_internal(
        p_creator_user_id, 'creator_weekly_streak_bonus', v_checkin_id
      );
    end if;

    insert into public.audit_events (
      actor_user_id, action, subject_type, subject_id, details
    ) values (
      p_creator_user_id, 'creator_login_streak_checkin', 'creator_streak_checkin',
      v_checkin_id, pg_catalog.jsonb_build_object(
        'local_date', v_local_date,
        'time_zone', p_time_zone,
        'streak_days', v_streak
      )
    );
  end if;

  local_date := v_local_date;
  time_zone := v_checkin_time_zone;
  streak_days := v_streak;
  longest_streak_days := v_longest;
  v_week_start := v_local_date - (extract(isodow from v_local_date)::integer - 1);
  select count(*)::integer into checkins_this_week
    from cosign_private.creator_login_streak_checkins checkin
    where checkin.creator_user_id = p_creator_user_id
      and checkin.local_date >= v_week_start
      and checkin.local_date <= v_local_date
      and checkin.local_date < v_week_start + 7;

  select coalesce(sum(entry.amount), 0)::integer into daily_credits_awarded
    from cosign_private.creator_credit_ledger_entries entry
    join lateral (
      select event.state from cosign_private.creator_credit_ledger_events event
        where event.entry_id = entry.entry_id
        order by event.event_id desc limit 1
    ) latest on latest.state = 'posted'
    where entry.creator_user_id = p_creator_user_id
      and entry.source_type = 'creator_daily_login'
      and entry.source_event_id = v_checkin_id;

  select coalesce(sum(entry.amount), 0)::integer
    into weekly_bonus_credits_awarded
    from cosign_private.creator_credit_ledger_entries entry
    join lateral (
      select event.state from cosign_private.creator_credit_ledger_events event
        where event.entry_id = entry.entry_id
        order by event.event_id desc limit 1
    ) latest on latest.state = 'posted'
    where entry.creator_user_id = p_creator_user_id
      and entry.source_type = 'creator_weekly_streak_bonus'
      and entry.source_event_id = v_checkin_id;

  return next;
end;
$$;
revoke all on function cosign_private.record_creator_streak_checkin(uuid, text)
  from public, anon, authenticated;

create function public.check_in_creator_streak()
returns table (
  local_date date,
  time_zone text,
  streak_days integer,
  longest_streak_days integer,
  checkins_this_week integer,
  daily_credits_awarded integer,
  weekly_bonus_credits_awarded integer
)
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_time_zone text;
  v_initialized boolean;
begin
  perform cosign_private.require_complete_creator(v_actor);
  select account.time_zone, account.time_zone_initialized
    into v_time_zone, v_initialized
    from public.creator_accounts account
    where account.user_id = v_actor
    for update;
  if not found or not v_initialized then
    raise exception 'creator_time_zone_unavailable' using errcode = 'P0002';
  end if;

  return query
    select * from cosign_private.record_creator_streak_checkin(v_actor, v_time_zone);
end;
$$;
revoke all on function public.check_in_creator_streak()
  from public, anon, authenticated;
grant execute on function public.check_in_creator_streak() to authenticated;
comment on function public.check_in_creator_streak() is
  'Records the signed-in complete Creator’s first check-in for the current day in their saved IANA time zone. The server owns identity, timestamp, streak calculation, idempotency, and configured Credits amounts.';

-- Keep the parameterized signature for older app versions, but use its value
-- only once to initialize an unset preference. It cannot replace a saved zone.
create or replace function public.check_in_creator_streak(p_time_zone text)
returns table (
  local_date date,
  time_zone text,
  streak_days integer,
  longest_streak_days integer,
  checkins_this_week integer,
  daily_credits_awarded integer,
  weekly_bonus_credits_awarded integer
)
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_initialized boolean;
begin
  perform cosign_private.require_complete_creator(v_actor);
  select account.time_zone_initialized into v_initialized
    from public.creator_accounts account
    where account.user_id = v_actor
    for update;
  if not found then
    raise exception 'creator_account_unavailable' using errcode = '42501';
  end if;

  if not v_initialized then
    perform 1 from public.resolve_my_creator_time_zone(p_time_zone);
  end if;

  return query select * from public.check_in_creator_streak();
end;
$$;
revoke all on function public.check_in_creator_streak(text)
  from public, anon, authenticated;
grant execute on function public.check_in_creator_streak(text) to authenticated;
comment on function public.check_in_creator_streak(text) is
  'Backward-compatible signature. The supplied IANA zone is used only to initialize an unset Creator preference; check-in then uses the saved zone.';
