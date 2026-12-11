-- Advance the featured window by one eligible Creator per UTC day.
-- The prior three-slot stride could permanently repeat the same trio whenever
-- the eligible Creator count was divisible by three.
-- Keep the existing deterministic hash order and Creator-controlled opt-in.

create or replace function cosign_private.list_daily_featured_creators_for_day(p_day date)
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
      ((p_day - date '1970-01-01')::bigint % creator_count) as start_index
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
  'Private deterministic selector; advances one eligible Creator per UTC day for equal exposure across all cohort sizes.';
