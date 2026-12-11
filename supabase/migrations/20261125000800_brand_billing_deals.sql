-- Billing uses budget scope and never reads private conversation messages.
create index deals_workspace_billing_order_idx
  on public.deals (brand_workspace_id, accepted_at desc, id desc);

create function public.list_brand_billing_deals(
  p_workspace_id uuid,
  p_before_at timestamptz default null,
  p_before_id uuid default null,
  p_limit integer default 21
)
returns table (
  deal_id uuid,
  campaign_title text,
  creator_display_name text,
  creator_handle text,
  accepted_at timestamptz
)
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
begin
  if p_workspace_id is null or p_limit is null or p_limit < 1 or p_limit > 50
      or (p_before_at is null) <> (p_before_id is null) then
    raise exception 'invalid_brand_billing_page' using errcode = '22023';
  end if;
  if v_actor is null or not cosign_private.brand_workspace_member_has_permission(
      p_workspace_id, v_actor, 'view_budget', null
    ) then
    raise exception 'brand_billing_unavailable' using errcode = '42501';
  end if;

  return query
    select deal.id, version.title, creator.display_name, creator.handle, deal.accepted_at
    from public.deals deal
    join public.campaign_versions version
      on version.campaign_id = deal.campaign_id and version.version = deal.campaign_version
    join public.profiles creator on creator.id = deal.creator_profile_id
    where deal.brand_workspace_id = p_workspace_id
      and cosign_private.brand_workspace_member_has_permission(
        p_workspace_id, v_actor, 'view_budget', deal.campaign_id
      )
      and (p_before_at is null or (deal.accepted_at, deal.id) < (p_before_at, p_before_id))
    order by deal.accepted_at desc, deal.id desc
    limit p_limit;
end;
$$;

revoke all on function public.list_brand_billing_deals(uuid,timestamptz,uuid,integer) from public, anon, authenticated;
grant execute on function public.list_brand_billing_deals(uuid,timestamptz,uuid,integer) to authenticated;

comment on function public.list_brand_billing_deals(uuid,timestamptz,uuid,integer) is
  'Lists deal titles and creator labels using active workspace and exact campaign budget scope. It returns no private messages or provider data.';
