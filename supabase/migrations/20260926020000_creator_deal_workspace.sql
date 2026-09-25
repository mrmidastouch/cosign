-- Read the exact campaign brief attached to one canonical Creator deal.
-- This is a narrow workspace overview, not the private commercial contract
-- draft. The deal's pinned campaign version is used even after relisting.
-- Backfill: none; the function reads existing deal/campaign records.
-- RLS: the definer checks the exact deal belongs to auth.uid().
-- Repair: replace the function in a forward migration.
-- Test: creator_deal_workspace.sql covers pinning, origin, and party privacy.

create function public.get_creator_deal_workspace(p_deal_id uuid)
returns table (
  deal_id uuid,
  campaign_id uuid,
  campaign_version integer,
  accepted_at timestamptz,
  deal_stage public.cosign_deal_stage,
  deal_origin text,
  campaign_type public.cosign_campaign_type,
  title text,
  brand_profile_id uuid,
  brand_handle text,
  brand_display_name text,
  brand_avatar_path text,
  brief text,
  requirements text,
  deliverables_summary text,
  rights_summary text,
  account_requirements text,
  due_at timestamptz,
  examples jsonb,
  shop_images jsonb
)
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_deal_id is null then
    raise exception 'invalid_creator_deal_workspace' using errcode = '22023';
  end if;
  if not exists (
    select 1 from public.deals deal
    where deal.id = p_deal_id and deal.creator_user_id = v_actor
  ) then
    raise exception 'creator_deal_unavailable' using errcode = '42501';
  end if;

  return query
    select deal.id, deal.campaign_id, deal.campaign_version,
      deal.accepted_at, deal.stage,
      case when deal.outreach_offer_id is null
        then 'campaign_application'::text else 'brand_outreach'::text end,
      version.kind, version.title, brand.id, brand.handle,
      brand.display_name, brand.avatar_path, version.brief,
      version.requirements, version.deliverables_summary,
      version.rights_summary, version.account_requirements,
      version.due_at,
      (select coalesce(pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
          'position', example.position,
          'reference_url', example.reference_url,
          'note', example.note
        ) order by example.position), '[]'::jsonb)
        from public.campaign_examples example
        where example.campaign_id = deal.campaign_id
          and example.version = deal.campaign_version),
      (select coalesce(pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
          'position', image.position, 'storage_path', image.storage_path
        ) order by image.position), '[]'::jsonb)
        from public.campaign_shop_images image
        where image.campaign_id = deal.campaign_id
          and image.version = deal.campaign_version)
    from public.deals deal
    join public.campaign_versions version
      on version.campaign_id = deal.campaign_id
        and version.version = deal.campaign_version
    join public.brand_workspaces workspace
      on workspace.id = deal.brand_workspace_id
    join public.profiles brand on brand.id = workspace.profile_id
    where deal.id = p_deal_id and deal.creator_user_id = v_actor;
end;
$$;
revoke all on function public.get_creator_deal_workspace(uuid)
  from public, anon, authenticated;
grant execute on function public.get_creator_deal_workspace(uuid)
  to authenticated;
