-- Creator-local daily check-ins and Credits rewards. This records the first
-- authenticated app check-in per local date; it is not an auth-provider sign-in
-- event. Starter rewards are configurable in the server-side award rules.

alter table public.creator_accounts
  add column time_zone text not null default 'UTC';

alter table cosign_private.creator_credit_award_rules
  drop constraint creator_credit_award_rules_source_type_check;
alter table cosign_private.creator_credit_award_rules
  add constraint creator_credit_award_rules_source_type_check
  check (source_type in (
    'creator_profile_completed', 'campaign_application_submitted',
    'deal_deliverable_approved', 'creator_daily_login',
    'creator_weekly_streak_bonus'
  ));

alter table cosign_private.creator_credit_ledger_entries
  drop constraint creator_credit_ledger_entries_source_type_check;
alter table cosign_private.creator_credit_ledger_entries
  add constraint creator_credit_ledger_entries_source_type_check
  check (source_type in (
    'creator_profile_completed', 'campaign_application_submitted',
    'deal_deliverable_approved', 'creator_daily_login',
    'creator_weekly_streak_bonus', 'reversal'
  ));

-- Conservative server-configurable starter rewards. Operators can adjust the
-- amounts or deactivate either rule without changing client code.
insert into cosign_private.creator_credit_award_rules (
  source_type, amount, reason_code, active
) values
  ('creator_daily_login', 5, 'daily_login_streak', true),
  ('creator_weekly_streak_bonus', 25, 'weekly_streak_bonus', true)
on conflict (source_type) do nothing;

create table cosign_private.creator_login_streak_checkins (
  checkin_id uuid primary key default gen_random_uuid(),
  creator_user_id uuid not null references auth.users (id) on delete restrict,
  local_date date not null,
  time_zone text not null check (
    time_zone = pg_catalog.btrim(time_zone)
    and pg_catalog.char_length(time_zone) between 1 and 80
  ),
  checked_in_at timestamptz not null,
  streak_days integer not null check (streak_days > 0),
  longest_streak_days integer not null check (
    longest_streak_days >= streak_days
  ),
  unique (creator_user_id, local_date)
);
create index creator_login_streak_checkins_owner_date_idx
  on cosign_private.creator_login_streak_checkins
    (creator_user_id, local_date desc);
alter table cosign_private.creator_login_streak_checkins enable row level security;
revoke all on cosign_private.creator_login_streak_checkins
  from public, anon, authenticated;
create trigger creator_login_streak_checkins_immutable
  before update or delete on cosign_private.creator_login_streak_checkins
  for each row execute function cosign_private.reject_creator_credit_history_mutation();

create function cosign_private.award_creator_login_streak_credit_internal(
  p_creator_user_id uuid,
  p_source_type text,
  p_checkin_id uuid
)
returns integer
language plpgsql security definer set search_path = ''
as $$
declare
  v_rule cosign_private.creator_credit_award_rules%rowtype;
  v_entry_id uuid;
begin
  if p_creator_user_id is null or p_checkin_id is null
      or p_source_type not in (
        'creator_daily_login', 'creator_weekly_streak_bonus'
      ) then
    raise exception 'invalid_creator_streak_award' using errcode = '22023';
  end if;

  select * into v_rule
    from cosign_private.creator_credit_award_rules rule
    where rule.source_type = p_source_type and rule.active;
  if not found then return 0; end if;

  insert into cosign_private.creator_credit_ledger_entries (
    creator_user_id, entry_type, source_type, source_event_id, amount,
    reason_code
  ) values (
    p_creator_user_id, 'award', p_source_type, p_checkin_id, v_rule.amount,
    v_rule.reason_code
  ) on conflict (source_type, source_event_id, entry_type) do nothing
  returning entry_id into v_entry_id;
  if v_entry_id is null then return 0; end if;

  insert into cosign_private.creator_credit_ledger_events (
    entry_id, state, actor_user_id, reason_code
  ) values (
    v_entry_id, 'pending', auth.uid(), 'creator_streak_award_pending'
  );
  perform cosign_private.transition_creator_credit_entry_internal(
    v_entry_id, 'posted', v_rule.reason_code, auth.uid()
  );
  return v_rule.amount;
end;
$$;
revoke all on function cosign_private.award_creator_login_streak_credit_internal(
  uuid, text, uuid
) from public, anon, authenticated;

create function public.check_in_creator_streak(p_time_zone text)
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
  perform cosign_private.require_complete_creator(v_actor);

  if p_time_zone is null or p_time_zone <> pg_catalog.btrim(p_time_zone)
      or not exists (
        select 1 from pg_catalog.pg_timezone_names zone
        where zone.name = p_time_zone
      ) then
    raise exception 'creator_time_zone_invalid' using errcode = '22023';
  end if;

  -- Lock the Creator account so concurrent requests cannot create two daily
  -- awards or derive streaks from the same prior day.
  perform 1 from public.creator_accounts account
    where account.user_id = v_actor for update;
  if not found then
    raise exception 'creator_account_unavailable' using errcode = '42501';
  end if;

  update public.creator_accounts account
    set time_zone = p_time_zone
    where account.user_id = v_actor;

  v_now := pg_catalog.clock_timestamp();
  v_local_date := (v_now at time zone p_time_zone)::date;

  select * into v_existing
    from cosign_private.creator_login_streak_checkins checkin
    where checkin.creator_user_id = v_actor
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
      where checkin.creator_user_id = v_actor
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
      where checkin.creator_user_id = v_actor;
    v_longest := greatest(v_longest, v_streak);

    insert into cosign_private.creator_login_streak_checkins (
      creator_user_id, local_date, time_zone, checked_in_at,
      streak_days, longest_streak_days
    ) values (
      v_actor, v_local_date, p_time_zone, v_now, v_streak, v_longest
    ) returning checkin_id into v_checkin_id;
    v_checkin_time_zone := p_time_zone;

    perform cosign_private.award_creator_login_streak_credit_internal(
      v_actor, 'creator_daily_login', v_checkin_id
    );
    if v_streak % 7 = 0 then
      perform cosign_private.award_creator_login_streak_credit_internal(
        v_actor, 'creator_weekly_streak_bonus', v_checkin_id
      );
    end if;

    insert into public.audit_events (
      actor_user_id, action, subject_type, subject_id, details
    ) values (
      v_actor, 'creator_login_streak_checkin', 'creator_streak_checkin',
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
    where checkin.creator_user_id = v_actor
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
    where entry.creator_user_id = v_actor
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
    where entry.creator_user_id = v_actor
      and entry.source_type = 'creator_weekly_streak_bonus'
      and entry.source_event_id = v_checkin_id;

  return next;
end;
$$;
revoke all on function public.check_in_creator_streak(text)
  from public, anon, authenticated;
grant execute on function public.check_in_creator_streak(text) to authenticated;
comment on function public.check_in_creator_streak(text) is
  'Records the signed-in complete Creator’s first app check-in for the supplied IANA local date. The server owns identity, timestamp, streak calculation, idempotency, and configured Credits amounts.';

