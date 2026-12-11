-- Read-only Creator calendar from deadlines on the exact accepted brief version.
-- No client-supplied dates, synthetic events, or social metrics are introduced.

create function public.list_my_creator_campaign_deadlines(
  p_before_due_at timestamptz default null,
  p_before_deal_id uuid default null,
  p_limit integer default 30
)
returns table (
  deal_id uuid,
  campaign_id uuid,
  campaign_version integer,
  due_at timestamptz,
  deal_stage public.cosign_deal_stage,
  title text,
  brand_profile_id uuid,
  brand_handle text,
  brand_display_name text
)
language plpgsql stable security definer set search_path = '' as $$
declare
  v_actor uuid := auth.uid();
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_limit is null or p_limit < 1 or p_limit > 50
      or (p_before_due_at is null) <> (p_before_deal_id is null) then
    raise exception 'invalid_creator_calendar_query' using errcode = '22023';
  end if;

  return query
    select deal.id, deal.campaign_id, deal.campaign_version,
      version.due_at, deal.stage, version.title,
      brand.id, brand.handle, brand.display_name
    from public.deals deal
    join public.campaign_versions version
      on version.campaign_id = deal.campaign_id
        and version.version = deal.campaign_version
    join public.brand_workspaces workspace
      on workspace.id = deal.brand_workspace_id
    join public.profiles brand
      on brand.id = workspace.profile_id
        and brand.kind = 'brand'::public.cosign_profile_kind
    where deal.creator_user_id = v_actor
      and deal.stage in (
        'signed_pre_start'::public.cosign_deal_stage,
        'in_progress'::public.cosign_deal_stage,
        'creator_marked_complete'::public.cosign_deal_stage,
        'brand_dispute'::public.cosign_deal_stage
      )
      and version.due_at is not null
      and (p_before_due_at is null
        or (version.due_at, deal.id) > (p_before_due_at, p_before_deal_id))
    order by version.due_at, deal.id
    limit p_limit;
end;
$$;

revoke all on function public.list_my_creator_campaign_deadlines(
  timestamptz, uuid, integer
) from public, anon, authenticated;
grant execute on function public.list_my_creator_campaign_deadlines(
  timestamptz, uuid, integer
) to authenticated;

comment on function public.list_my_creator_campaign_deadlines(
  timestamptz, uuid, integer
) is 'Read-only, owner-scoped deadlines from the pinned brief versions of active Creator deals.';
