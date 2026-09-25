-- A room member needs a readable brief even after the public listing is
-- archived. Brand members see the current published (or draft) version;
-- accepted Creators see the version pinned to their accepted deal.
-- No client receives workspace or other party user identifiers.
-- Backfill/repair: read-only function over existing canonical records.
-- Test: campaign_room_context.sql covers Brand, Creator, archive, and denial.

create function public.get_campaign_room_context(p_campaign_id uuid)
returns table (
  campaign_id uuid,
  campaign_type text,
  title text,
  brief text,
  requirements text,
  deliverables_summary text,
  rights_summary text,
  account_requirements text,
  due_at timestamptz,
  archived boolean
)
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_campaign public.campaigns%rowtype;
  v_version integer;
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_campaign_id is null then
    raise exception 'invalid_campaign_room_context' using errcode = '22023';
  end if;
  select * into v_campaign from public.campaigns campaign
    where campaign.id = p_campaign_id;
  if v_campaign.id is null then
    raise exception 'campaign_room_unavailable' using errcode = '42501';
  end if;
  if exists (
    select 1 from public.brand_memberships membership
    where membership.workspace_id = v_campaign.brand_workspace_id
      and membership.user_id = v_actor
      and membership.revoked_at is null
  ) then
    v_version := coalesce(
      v_campaign.published_version, v_campaign.latest_version
    );
  else
    select deal.campaign_version into v_version from public.deals deal
      where deal.campaign_id = v_campaign.id
        and deal.creator_user_id = v_actor
      order by deal.accepted_at desc, deal.id desc limit 1;
  end if;
  if v_version is null then
    raise exception 'campaign_room_unavailable' using errcode = '42501';
  end if;
  return query
    select v_campaign.id, v_campaign.kind::text,
      version.title, version.brief, version.requirements,
      version.deliverables_summary, version.rights_summary,
      version.account_requirements, version.due_at,
      v_campaign.state in ('archived', 'removed')
    from public.campaign_versions version
    where version.campaign_id = v_campaign.id
      and version.version = v_version;
end;
$$;
revoke all on function public.get_campaign_room_context(uuid)
  from public, anon, authenticated;
grant execute on function public.get_campaign_room_context(uuid)
  to authenticated;
