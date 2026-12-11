-- Creator-selected, fair daily profile rotation for public discovery.
-- Forward intent: allow a Creator to opt into a daily rotating spotlight.
-- Backfill: none; existing and new Creators are opted out until they choose in.
-- RLS: preference rows are private; owner changes happen only through RPCs.
-- Ranking: stable hash order, then a three-slot daily round-robin; no popularity,
-- engagement, paid placement, or private performance data is used.
-- Repair: apply a forward migration; do not expose preference rows directly.
-- Test: supabase/tests/daily_featured_creator_rotation.sql.

create table cosign_private.creator_daily_featured_preferences (
  owner_user_id uuid primary key references auth.users(id) on delete cascade,
  profile_id uuid not null unique references public.profiles(id) on delete cascade,
  opted_in boolean not null default false,
  updated_at timestamptz not null default now()
);
alter table cosign_private.creator_daily_featured_preferences enable row level security;
revoke all on cosign_private.creator_daily_featured_preferences
  from public, anon, authenticated;
create index creator_daily_featured_opted_in_profile_idx
  on cosign_private.creator_daily_featured_preferences (profile_id)
  where opted_in;

create function public.get_my_daily_featured_preference()
returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (
    select 1
    from cosign_private.creator_daily_featured_preferences preference
    where preference.owner_user_id = auth.uid()
      and preference.opted_in
  );
$$;
revoke all on function public.get_my_daily_featured_preference()
  from public, anon, authenticated;
grant execute on function public.get_my_daily_featured_preference()
  to authenticated;

create function public.set_my_daily_featured_preference(p_opted_in boolean)
returns boolean
language plpgsql security definer set search_path = ''
as $$
declare
  v_owner uuid := auth.uid();
  v_profile uuid;
begin
  if v_owner is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_opted_in is null then
    raise exception 'invalid_daily_featured_preference' using errcode = '22023';
  end if;

  select account.profile_id into v_profile
  from public.creator_accounts account
  join public.profiles creator
    on creator.id = account.profile_id
      and creator.owner_user_id = v_owner
      and creator.kind = 'creator'
  where account.user_id = v_owner
    and account.onboarding_state = 'complete';
  if v_profile is null then
    raise exception 'creator_profile_unavailable' using errcode = '42501';
  end if;

  insert into cosign_private.creator_daily_featured_preferences (
    owner_user_id, profile_id, opted_in, updated_at
  ) values (v_owner, v_profile, p_opted_in, pg_catalog.now())
  on conflict (owner_user_id) do update
    set profile_id = excluded.profile_id,
        opted_in = excluded.opted_in,
        updated_at = pg_catalog.now();

  return p_opted_in;
end;
$$;
revoke all on function public.set_my_daily_featured_preference(boolean)
  from public, anon, authenticated;
grant execute on function public.set_my_daily_featured_preference(boolean)
  to authenticated;

create function cosign_private.list_daily_featured_creators_for_day(p_day date)
returns table (
  creator_handle text,
  creator_display_name text,
  creator_avatar_path text,
  creator_bio text,
  creator_experience text,
  creator_campaign_types text[],
  creator_niches text[],
  creator_signature text[]
)
language plpgsql stable security definer set search_path = ''
as $$
begin
  if p_day is null then
    raise exception 'invalid_daily_featured_query' using errcode = '22023';
  end if;

  return query
  with eligible as (
    select creator.handle, creator.display_name, creator.avatar_path,
      creator.bio, details.experience, details.campaign_types,
      details.niches, details.creative_signature,
      (pg_catalog.row_number() over (
        order by pg_catalog.md5(creator.id::text), creator.id
      ) - 1)::bigint as rotation_index,
      pg_catalog.count(*) over ()::bigint as creator_count
    from public.profiles creator
    join public.creator_accounts account
      on account.profile_id = creator.id
        and account.onboarding_state = 'complete'
    join public.creator_profile_details details
      on details.profile_id = creator.id
    join cosign_private.creator_daily_featured_preferences preference
      on preference.profile_id = creator.id
        and preference.owner_user_id = creator.owner_user_id
        and preference.opted_in
    where creator.kind = 'creator'
      and creator.published_at is not null
  ), rotated as (
    select eligible.*,
      (((p_day - date '1970-01-01')::bigint * 3)::bigint
        % creator_count) as start_index
    from eligible
  )
  select rotated.handle, rotated.display_name, rotated.avatar_path,
    rotated.bio, rotated.experience, rotated.campaign_types,
    rotated.niches, rotated.creative_signature
  from rotated
  order by ((rotated.rotation_index - rotated.start_index
    + rotated.creator_count) % rotated.creator_count), rotated.handle
  limit 3;
end;
$$;
revoke all on function cosign_private.list_daily_featured_creators_for_day(date)
  from public, anon, authenticated;
comment on function cosign_private.list_daily_featured_creators_for_day(date) is
  'Private deterministic selector used to test the fair daily rotation and by the public current-day wrapper.';

create function public.list_daily_featured_creators()
returns table (
  creator_handle text,
  creator_display_name text,
  creator_avatar_path text,
  creator_bio text,
  creator_experience text,
  creator_campaign_types text[],
  creator_niches text[],
  creator_signature text[]
)
language sql stable security definer set search_path = ''
as $$
  select * from cosign_private.list_daily_featured_creators_for_day(
    (pg_catalog.timezone('utc', pg_catalog.now()))::date
  );
$$;
revoke all on function public.list_daily_featured_creators()
  from public, anon, authenticated;
grant execute on function public.list_daily_featured_creators()
  to anon, authenticated;

comment on function public.list_daily_featured_creators() is
  'Returns only opted-in, published Creator profile fields in an equal daily round-robin; no performance metrics are used.';
