begin;

-- No rules are seeded and the switch is off. This internal foundation does not
-- change the existing task RPC, expose a client route, or award Credits.
create table cosign_private.daily_quest_configuration (
  singleton boolean primary key default true check (singleton),
  enabled boolean not null default false
);
insert into cosign_private.daily_quest_configuration (singleton) values (true);

create table cosign_private.daily_quest_rules (
  task_key text primary key check (task_key in (
    'campaign_applications', 'distinct_brand_replies', 'public_youtube_posts', 'approved_deliverables'
  )),
  category text not null check (category in ('recurring', 'side')),
  title text not null check (title = btrim(title) and char_length(title) between 1 and 100),
  target integer not null check (target between 1 and 10),
  reward_credits integer not null check (reward_credits between 1 and 1000),
  sort_order integer not null unique check (sort_order > 0),
  enabled boolean not null default false
);

create table cosign_private.daily_quest_days (
  creator_user_id uuid not null references auth.users(id) on delete cascade,
  local_date date not null,
  time_zone text not null,
  starts_at timestamptz not null,
  ends_at timestamptz not null,
  created_at timestamptz not null default clock_timestamp(),
  primary key (creator_user_id, local_date),
  check (ends_at > starts_at and ends_at - starts_at <= interval '26 hours')
);

create table cosign_private.daily_quest_assignments (
  creator_user_id uuid not null,
  local_date date not null,
  task_key text not null,
  category text not null check (category in ('recurring', 'side')),
  title text not null,
  target integer not null check (target between 1 and 10),
  reward_credits integer not null check (reward_credits between 1 and 1000),
  position integer not null check (position between 1 and 4),
  primary key (creator_user_id, local_date, task_key),
  unique (creator_user_id, local_date, position),
  foreign key (creator_user_id, local_date)
    references cosign_private.daily_quest_days(creator_user_id, local_date) on delete cascade
);

alter table cosign_private.daily_quest_configuration enable row level security;
alter table cosign_private.daily_quest_rules enable row level security;
alter table cosign_private.daily_quest_days enable row level security;
alter table cosign_private.daily_quest_assignments enable row level security;
revoke all on cosign_private.daily_quest_configuration, cosign_private.daily_quest_rules,
  cosign_private.daily_quest_days, cosign_private.daily_quest_assignments
  from public, anon, authenticated, service_role;

-- Internal-only: serialize by Creator, freeze the saved zone and rule values,
-- and reject overlapping day windows after a time-zone change. A future public
-- owner-scoped API must use server time and validate eligibility before awards.
create function cosign_private.ensure_daily_quest_day(p_creator uuid, p_now timestamptz)
returns date language plpgsql security definer set search_path = '' as $$
declare
  v_zone text;
  v_date date;
  v_start timestamptz;
  v_end timestamptz;
  v_recurring integer;
  v_side integer;
  v_selected_side text;
  v_enabled boolean;
begin
  if p_creator is null or p_now is null then
    raise exception 'invalid_daily_quest_assignment' using errcode = '22023';
  end if;
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(p_creator::text || ':daily-quests', 0));
  select enabled into v_enabled from cosign_private.daily_quest_configuration where singleton for share;
  if not coalesce(v_enabled, false) then return null; end if;
  select account.time_zone into v_zone from public.creator_accounts account
    where account.user_id = p_creator and account.onboarding_state = 'complete'
      and account.time_zone_initialized for share;
  if v_zone is null or not exists (select 1 from pg_catalog.pg_timezone_names where name = v_zone) then return null; end if;
  v_date := (p_now at time zone v_zone)::date;
  if exists (select 1 from cosign_private.daily_quest_days where creator_user_id = p_creator and local_date = v_date) then
    return v_date;
  end if;
  v_start := v_date::timestamp at time zone v_zone;
  v_end := (v_date + 1)::timestamp at time zone v_zone;
  if exists (select 1 from cosign_private.daily_quest_days previous
      where previous.creator_user_id = p_creator and previous.starts_at < v_end and previous.ends_at > v_start) then
    return null;
  end if;
  lock table cosign_private.daily_quest_rules in share mode;
  select count(*)::integer into v_recurring from cosign_private.daily_quest_rules where enabled and category = 'recurring';
  select count(*)::integer into v_side from cosign_private.daily_quest_rules where enabled and category = 'side';
  if v_recurring < 2 or v_side < 1 then return null; end if;
  select task_key into v_selected_side from cosign_private.daily_quest_rules
    where enabled and category = 'side' order by sort_order
    offset (((v_date - date '2000-01-01') % v_side + v_side) % v_side) limit 1;
  insert into cosign_private.daily_quest_days (creator_user_id, local_date, time_zone, starts_at, ends_at)
    values (p_creator, v_date, v_zone, v_start, v_end);
  insert into cosign_private.daily_quest_assignments
    (creator_user_id, local_date, task_key, category, title, target, reward_credits, position)
  select p_creator, v_date, chosen.task_key, chosen.category, chosen.title, chosen.target,
    chosen.reward_credits, row_number() over (order by chosen.category_order, chosen.sort_order)::integer
  from (
    (select rule.*, 1 as category_order from cosign_private.daily_quest_rules rule
      where rule.enabled and rule.category = 'recurring' order by rule.sort_order limit 3)
    union all
    (select rule.*, 2 as category_order from cosign_private.daily_quest_rules rule
      where rule.enabled and rule.task_key = v_selected_side)
  ) chosen;
  return v_date;
end;
$$;
revoke all on function cosign_private.ensure_daily_quest_day(uuid, timestamptz)
  from public, anon, authenticated, service_role;

commit;
