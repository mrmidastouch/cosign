-- Rank Brand discovery results against a selected published campaign using
-- only the public Creator profile fields already returned by discovery. The
-- RPC accepts only the campaign/version identity and derives type and criteria
-- from that campaign's current published version; a client cannot spoof fit.
-- Performance, follower counts, earnings, and paid placement never affect rank.
-- Complete 50/35/15 estimates sort first; incomplete profiles remain visible
-- after them rather than being treated as zero. Equal fits rotate per
-- workspace and UTC day, with a stable keyset cursor for the whole day.

create function public.list_brand_discoverable_creators_ranked_by_brief(
  p_workspace_id uuid,
  p_campaign_id uuid,
  p_campaign_version integer,
  p_search text,
  p_campaign_type text,
  p_before_fit_sort_score integer,
  p_before_fit_rotation_key text,
  p_before_at timestamptz,
  p_before_id uuid,
  p_limit integer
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
  creator_brief_fit_score integer,
  creator_brief_fit_sort_score integer,
  creator_brief_fit_rotation_key text,
  published_at timestamptz
)
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_search text := nullif(pg_catalog.btrim(p_search), '');
  v_fit_campaign_type text;
  v_fit_criteria text;
begin
  if p_workspace_id is null
      or p_campaign_id is null
      or p_campaign_version is null or p_campaign_version < 1
      or p_search is not null and (
        p_search <> pg_catalog.btrim(p_search)
        or pg_catalog.char_length(p_search) > 80
        or p_search ~ '[[:cntrl:]]'
      )
      or p_campaign_type is not null and p_campaign_type not in (
        'tiktok_shop', 'ugc', 'meta_ads'
      )
      or p_limit is null or p_limit < 1 or p_limit > 50
      or (p_before_fit_sort_score is null) <> (p_before_fit_rotation_key is null)
      or (p_before_fit_sort_score is null) <> (p_before_at is null)
      or (p_before_fit_sort_score is null) <> (p_before_id is null)
      or p_before_fit_sort_score is not null and
        p_before_fit_sort_score not between -1 and 100
      or p_before_fit_rotation_key is not null and
        p_before_fit_rotation_key !~ '^[0-9a-f]{32}$' then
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

  -- Brief-derived ranking is campaign-scoped. Workspace membership alone is
  -- not enough for a non-owner: require the same campaign-view assignment
  -- used by the Brand campaign surfaces before consulting its private brief.
  if not cosign_private.brand_workspace_member_has_permission(
      p_workspace_id, v_actor, 'view_campaigns', p_campaign_id
  ) then
    raise exception 'brand_discovery_unavailable' using errcode = '42501';
  end if;

  select campaign.kind::text,
    pg_catalog.concat_ws(' ', listing.brief, listing.requirements,
      listing.deliverables_summary, listing.account_requirements)
    into v_fit_campaign_type, v_fit_criteria
  from public.campaigns campaign
  join public.campaign_versions listing
    on listing.campaign_id = campaign.id
      and listing.version = campaign.published_version
  where campaign.id = p_campaign_id
    and campaign.brand_workspace_id = p_workspace_id
    and campaign.visibility = 'public'
    and campaign.state = 'published'
    and campaign.published_version = p_campaign_version;

  if not found then
    raise exception 'campaign_unavailable' using errcode = 'P0002';
  end if;

  v_fit_criteria := pg_catalog.btrim(pg_catalog.regexp_replace(
    pg_catalog.lower(v_fit_criteria), '[^[:alnum:]]+', ' ', 'g'
  ));

  return query
  with fit_context as (
    select v_fit_criteria as normalized_text,
      case when v_fit_criteria = '' then array[]::text[]
        else pg_catalog.regexp_split_to_array(v_fit_criteria, ' +') end as terms,
      pg_catalog.to_char(
        pg_catalog.timezone('UTC', pg_catalog.transaction_timestamp())::date,
        'YYYY-MM-DD'
      ) as utc_day
  ), candidates as (
    select creator.id, creator.handle, creator.display_name,
      creator.avatar_path, creator.bio, details.experience,
      details.campaign_types, details.niches,
      details.creative_signature, creator.published_at,
      (v_fit_campaign_type = any(details.campaign_types)) as type_matches,
      pg_catalog.md5(
        creator.id::text || ':' || p_workspace_id::text || ':' || fit_context.utc_day
      ) as rotation_key,
      niche_matches.total as niche_count,
      niche_matches.matched as matched_niche_count,
      experience_matches.total as experience_count,
      experience_matches.matched as matched_experience_count,
      fit_context.normalized_text
    from public.profiles creator
    join public.creator_accounts account
      on account.profile_id = creator.id
        and account.onboarding_state = 'complete'
    join public.creator_profile_details details
      on details.profile_id = creator.id
    cross join fit_context
    cross join lateral (
      select pg_catalog.count(*)::integer as total,
        pg_catalog.count(*) filter (
          where pg_catalog.strpos(
            ' ' || fit_context.normalized_text || ' ',
            ' ' || normalized.niche || ' '
          ) > 0
        )::integer as matched
      from (
        select distinct pg_catalog.btrim(pg_catalog.regexp_replace(
          pg_catalog.lower(niche.value), '[^[:alnum:]]+', ' ', 'g'
        )) as niche
        from pg_catalog.unnest(details.niches) as niche(value)
      ) normalized
      where normalized.niche <> ''
    ) niche_matches
    cross join lateral (
      select pg_catalog.count(distinct token.value)::integer as total,
        pg_catalog.count(distinct token.value) filter (
          where token.value = any(fit_context.terms)
        )::integer as matched
      from pg_catalog.unnest(pg_catalog.regexp_split_to_array(
        pg_catalog.btrim(pg_catalog.regexp_replace(
          pg_catalog.lower(details.experience), '[^[:alnum:]]+', ' ', 'g'
        )), ' +'
      )) as token(value)
      where pg_catalog.char_length(token.value) >= 4
        and token.value <> all(array[
          'a', 'about', 'and', 'are', 'as', 'at', 'be', 'been', 'being', 'by',
          'can', 'content', 'creator', 'creating', 'for', 'from', 'have', 'has',
          'in', 'into', 'is', 'it', 'my', 'of', 'on', 'or', 'our', 'social',
          'the', 'their', 'to', 'with', 'work', 'year', 'years'
        ]::text[])
    ) experience_matches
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
  ), scored as (
    select candidates.*,
      case when cardinality(candidates.campaign_types) > 0
          and candidates.normalized_text <> ''
          and candidates.niche_count > 0
          and candidates.experience_count > 0
        then (case when candidates.type_matches then 50 else 0 end)
          + pg_catalog.round(
              35::numeric * candidates.matched_niche_count /
              candidates.niche_count
            )::integer
          + pg_catalog.round(
              15::numeric * candidates.matched_experience_count /
              candidates.experience_count
            )::integer
        else null
      end as fit_score
    from candidates
  )
  select scored.id, scored.handle, scored.display_name,
    scored.avatar_path, scored.bio, scored.experience,
    scored.campaign_types, scored.niches,
    scored.creative_signature, scored.fit_score,
    coalesce(scored.fit_score, -1), scored.rotation_key, scored.published_at
  from scored
  where p_before_fit_sort_score is null
    or coalesce(scored.fit_score, -1) < p_before_fit_sort_score
    or (coalesce(scored.fit_score, -1) = p_before_fit_sort_score
      and scored.rotation_key > p_before_fit_rotation_key)
    or (coalesce(scored.fit_score, -1) = p_before_fit_sort_score
      and scored.rotation_key = p_before_fit_rotation_key
      and (scored.published_at, scored.id) < (p_before_at, p_before_id))
  order by coalesce(scored.fit_score, -1) desc,
    scored.rotation_key asc, scored.published_at desc, scored.id desc
  limit p_limit;
end;
$$;

revoke all on function public.list_brand_discoverable_creators_ranked_by_brief(
  uuid, uuid, integer, text, text, integer, text, timestamptz, uuid, integer
) from public, anon, authenticated;
grant execute on function public.list_brand_discoverable_creators_ranked_by_brief(
  uuid, uuid, integer, text, text, integer, text, timestamptz, uuid, integer
) to authenticated;
