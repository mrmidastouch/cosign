-- Apply the same campaign-level application-review permission to the
-- single-applicant deep-link RPC as the paginated applicant queue.
-- Backfill: none. RLS: the definer requires review_applications on the exact campaign.
-- Repair: forward migration; application and account-selection records remain canonical.
-- Test: the existing detail fixture covers the base result/grants; assigned-member
-- deep-link acceptance remains open alongside the scoped Brand route acceptance.

create or replace function public.get_brand_applicant(
  p_application_id uuid, p_campaign_id uuid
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
declare v_workspace_id uuid;
begin
  if p_application_id is null or p_campaign_id is null then
    raise exception 'invalid_brand_applicant_detail'
      using errcode = '22023';
  end if;

  select campaign.brand_workspace_id into v_workspace_id
    from public.campaign_applications application
    join public.campaigns campaign
      on campaign.id = application.campaign_id
    where application.id = p_application_id
      and application.campaign_id = p_campaign_id;

  if auth.uid() is null or v_workspace_id is null or not
      cosign_private.brand_workspace_member_has_permission(
        v_workspace_id, auth.uid(), 'review_applications', p_campaign_id
      ) then
    raise exception 'brand_application_unavailable'
      using errcode = '42501';
  end if;

  return query
    select application.id, application.campaign_id,
      application.campaign_version, application.state,
      application.pitch, application.submitted_at,
      application.creator_profile_id,
      profile.handle, profile.display_name, profile.avatar_path,
      profile.bio, details.experience, details.niches,
      details.creative_signature, details.work_example_urls,
      coalesce(accounts.selected_accounts, '[]'::jsonb)
    from public.campaign_applications application
    left join public.profiles profile
      on profile.id = application.creator_profile_id
        and profile.kind = 'creator' and profile.published_at is not null
    left join public.creator_profile_details details
      on details.profile_id = profile.id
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
          and connection.creator_user_id = application.creator_user_id
      where selection.application_id = application.id
        and selection.creator_user_id = application.creator_user_id
    ) accounts
    where application.id = p_application_id
      and application.campaign_id = p_campaign_id;
end;
$$;

revoke all on function public.get_brand_applicant(uuid, uuid)
  from public, anon, authenticated;
grant execute on function public.get_brand_applicant(uuid, uuid)
  to authenticated;
