-- Creator deal workspaces must expose every immutable campaign-version term
-- that appears on the public brief, including compensation and category data.
-- PostgreSQL cannot change a table-returning function's result type in place.
drop function public.get_creator_deal_workspace(uuid);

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
  deliverable_items jsonb,
  required_two_account_platforms public.cosign_social_platform[],
  rights_summary text,
  account_requirements text,
  due_at timestamptz,
  examples jsonb,
  shop_images jsonb,
  ugc_details jsonb,
  flat_pay_minor bigint,
  currency_code text,
  commission_terms text,
  product_terms text,
  reimbursement_terms text,
  shop_details jsonb,
  meta_ads_details jsonb
)
language plpgsql stable security definer set search_path = '' as $$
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
      version.deliverable_items, version.required_two_account_platforms,
      version.rights_summary, version.account_requirements, version.due_at,
      (select coalesce(pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
          'position', example.position, 'reference_url', example.reference_url,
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
          and image.version = deal.campaign_version),
      (select pg_catalog.to_jsonb(detail) - 'campaign_id' - 'version' - 'kind'
        from public.campaign_ugc_details detail
        where detail.campaign_id = deal.campaign_id
          and detail.version = deal.campaign_version),
      version.flat_pay_minor, version.currency_code, version.commission_terms,
      version.product_terms, version.reimbursement_terms,
      (select pg_catalog.to_jsonb(detail) - 'campaign_id' - 'version' - 'kind'
        from public.campaign_shop_details detail
        where detail.campaign_id = deal.campaign_id
          and detail.version = deal.campaign_version),
      (select pg_catalog.to_jsonb(detail) - 'campaign_id' - 'version' - 'kind'
        from public.campaign_meta_ads_details detail
        where detail.campaign_id = deal.campaign_id
          and detail.version = deal.campaign_version)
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
