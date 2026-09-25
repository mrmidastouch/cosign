-- Capped Brand applicant review read from canonical applications and profiles.
-- Forward intent: campaign-scoped search/filter with stable pagination and
-- only the connection evidence a creator selected for that application.
-- Backfill: none; this is a read function and one cursor index.
-- RLS: authenticated active Brand members only. The definer validates the
-- campaign's workspace before reading any application or account rows.
-- Repair: replace the function in a forward migration; preserve applications.
-- Test: brand_applicant_queue.sql covers member boundaries, selected-account
-- scope, unpublished profiles, state/search filters, and cursor pagination.

create index campaign_applications_queue_cursor_idx
  on public.campaign_applications (campaign_id, submitted_at desc, id desc);

create function public.list_brand_applicants(
  p_campaign_id uuid,
  p_campaign_version integer default null,
  p_filter text default 'all',
  p_search text default null,
  p_before_at timestamptz default null,
  p_before_id uuid default null,
  p_limit integer default 20
)
returns table (
  application_id uuid,
  campaign_id uuid,
  campaign_version integer,
  application_state public.cosign_application_state,
  pitch text,
  submitted_at timestamptz,
  creator_profile_id uuid,
  creator_handle text,
  creator_display_name text,
  creator_avatar_path text,
  creator_bio text,
  creator_experience text,
  creator_niches text[],
  creator_signature text[],
  creator_work_example_urls text[],
  selected_accounts jsonb
)
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_workspace_id uuid;
  v_search text := nullif(pg_catalog.btrim(p_search), '');
begin
  if p_campaign_id is null or p_limit is null or p_limit < 1 or p_limit > 50
      or (p_before_at is null) <> (p_before_id is null)
      or (p_campaign_version is not null and p_campaign_version < 1)
      or p_filter is null or p_filter not in (
        'all', 'to_review', 'submitted', 'under_review', 'accepted',
        'passed', 'withdrawn_by_creator', 'campaign_closed'
      )
      or (p_search is not null and (
        p_search <> pg_catalog.btrim(p_search)
        or pg_catalog.char_length(p_search) > 80
        or p_search ~ '[[:cntrl:]]'
      )) then
    raise exception 'invalid_brand_applicant_query' using errcode = '22023';
  end if;

  select campaign.brand_workspace_id into v_workspace_id
    from public.campaigns campaign where campaign.id = p_campaign_id;
  if auth.uid() is null or v_workspace_id is null or not exists (
    select 1 from public.brand_memberships membership
      where membership.workspace_id = v_workspace_id
        and membership.user_id = auth.uid()
        and membership.revoked_at is null
  ) then
    raise exception 'brand_campaign_unavailable' using errcode = '42501';
  end if;

  return query
    with page as materialized (
      select application.id, application.campaign_id,
        application.campaign_version, application.state,
        application.pitch, application.submitted_at,
        application.creator_user_id, application.creator_profile_id,
        profile.id as visible_profile_id,
        profile.handle, profile.display_name, profile.avatar_path,
        profile.bio
      from public.campaign_applications application
      left join public.profiles profile
        on profile.id = application.creator_profile_id
          and profile.kind = 'creator' and profile.published_at is not null
      where application.campaign_id = p_campaign_id
        and (p_campaign_version is null
          or application.campaign_version = p_campaign_version)
        and (
          p_filter = 'all'
          or (p_filter = 'to_review' and application.state in (
            'submitted', 'under_review'
          ))
          or application.state::text = p_filter
        )
        and (v_search is null or (
          profile.id is not null and (
            pg_catalog.strpos(pg_catalog.lower(profile.display_name),
              pg_catalog.lower(v_search)) > 0
            or pg_catalog.strpos(pg_catalog.lower(profile.handle),
              pg_catalog.lower(v_search)) > 0
          )
        ))
        and (p_before_at is null or
          (application.submitted_at, application.id) < (p_before_at, p_before_id))
      order by application.submitted_at desc, application.id desc
      limit p_limit
    )
    select page.id, page.campaign_id, page.campaign_version, page.state,
      page.pitch, page.submitted_at, page.creator_profile_id,
      page.handle, page.display_name, page.avatar_path, page.bio,
      details.experience, details.niches, details.creative_signature,
      details.work_example_urls,
      coalesce(accounts.selected_accounts, '[]'::jsonb)
    from page
    left join public.creator_profile_details details
      on details.profile_id = page.visible_profile_id
    cross join lateral (
      select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
        'position', selection.position,
        'platform', connection.platform,
        'display_handle', connection.display_handle,
        'state', connection.state,
        'ownership_verified_at', connection.ownership_verified_at,
        'last_synced_at', connection.last_synced_at
      ) order by selection.position) as selected_accounts
      from public.application_account_selections selection
      join public.creator_social_connections connection
        on connection.id = selection.connection_id
          and connection.creator_user_id = page.creator_user_id
      where selection.application_id = page.id
        and selection.creator_user_id = page.creator_user_id
    ) accounts
    order by page.submitted_at desc, page.id desc;
end;
$$;
revoke all on function public.list_brand_applicants(
  uuid, integer, text, text, timestamptz, uuid, integer
) from public, anon, authenticated;
grant execute on function public.list_brand_applicants(
  uuid, integer, text, text, timestamptz, uuid, integer
) to authenticated;
