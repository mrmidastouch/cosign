-- Active Brand workspaces may browse only published, completed Creator profiles.
-- Forward intent: a capped, stable discovery list for the Brand Creators view.
-- Backfill: none. No profile publication or preference is changed.
-- RLS: definer checks live Brand membership and published Brand identity, then
-- returns an explicit public Creator field list; no account IDs or metrics.
-- Index: published-at/ID cursor for Creator discovery.
-- Repair: replace the function in a forward migration; preserve profile data.
-- Test: brand_creator_discovery.sql covers role privacy, filters, and cursor.

create index profiles_creator_discovery_cursor_idx
  on public.profiles (published_at desc, id desc)
  where kind = 'creator' and published_at is not null;

create function public.list_brand_discoverable_creators(
  p_workspace_id uuid,
  p_search text default null,
  p_campaign_type text default null,
  p_before_at timestamptz default null,
  p_before_id uuid default null,
  p_limit integer default 20
)
returns table (
  creator_profile_id uuid,
  creator_handle text,
  creator_display_name text,
  creator_avatar_path text,
  creator_bio text,
  creator_experience text,
  creator_campaign_types text[],
  creator_niches text[],
  creator_signature text[],
  published_at timestamptz
)
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_search text := nullif(pg_catalog.btrim(p_search), '');
begin
  if p_workspace_id is null or p_limit is null or p_limit < 1 or p_limit > 50
      or (p_before_at is null) <> (p_before_id is null)
      or (p_campaign_type is not null and p_campaign_type not in (
        'tiktok_shop', 'ugc', 'meta_ads'
      ))
      or (p_search is not null and (
        p_search <> pg_catalog.btrim(p_search)
        or pg_catalog.char_length(p_search) > 80
        or p_search ~ '[[:cntrl:]]'
      )) then
    raise exception 'invalid_creator_discovery_query' using errcode = '22023';
  end if;
  if v_actor is null or not exists (
    select 1 from public.brand_memberships membership
    join public.brand_workspaces workspace
      on workspace.id = membership.workspace_id
    join public.profiles brand
      on brand.id = workspace.profile_id
    where membership.workspace_id = p_workspace_id
      and membership.user_id = v_actor
      and membership.revoked_at is null
      and brand.kind = 'brand' and brand.published_at is not null
  ) then
    raise exception 'brand_discovery_unavailable' using errcode = '42501';
  end if;

  return query
    select creator.id, creator.handle, creator.display_name,
      creator.avatar_path, creator.bio, details.experience,
      details.campaign_types, details.niches,
      details.creative_signature, creator.published_at
    from public.profiles creator
    join public.creator_accounts account
      on account.profile_id = creator.id
        and account.onboarding_state = 'complete'
    join public.creator_profile_details details
      on details.profile_id = creator.id
    where creator.kind = 'creator' and creator.published_at is not null
      and (p_campaign_type is null
        or p_campaign_type = any(details.campaign_types))
      and (v_search is null or (
        pg_catalog.strpos(pg_catalog.lower(creator.display_name),
          pg_catalog.lower(v_search)) > 0
        or pg_catalog.strpos(pg_catalog.lower(creator.handle),
          pg_catalog.lower(v_search)) > 0
        or pg_catalog.strpos(pg_catalog.lower(
          pg_catalog.array_to_string(details.niches, ' ')),
          pg_catalog.lower(v_search)) > 0
      ))
      and (p_before_at is null or
        (creator.published_at, creator.id) < (p_before_at, p_before_id))
    order by creator.published_at desc, creator.id desc
    limit p_limit;
end;
$$;
revoke all on function public.list_brand_discoverable_creators(
  uuid, text, text, timestamptz, uuid, integer
) from public, anon, authenticated;
grant execute on function public.list_brand_discoverable_creators(
  uuid, text, text, timestamptz, uuid, integer
) to authenticated;
