-- Safe public brief detail for Creator Board and web readers.
-- Forward intent: return one published version under a published Brand,
-- including category-specific terms, examples, and registered Shop images.
-- Backfill: none. Existing public campaigns become readable when eligible.
-- RLS: narrow read-only SECURITY DEFINER function with explicit visibility,
-- state, profile publication, and version checks; no new table grants.
-- Repair: replace this function in a forward migration without changing data.
-- Test: public_campaign_detail.sql covers version pinning and privacy gates.

create function public.get_public_campaign_detail(p_campaign_id uuid)
returns jsonb
language sql stable security definer set search_path = ''
as $$
  select pg_catalog.jsonb_build_object(
    'campaign_id', c.id,
    'published_version', c.published_version,
    'published_at', c.published_at,
    'campaign_type', c.kind,
    'application_intake', c.application_intake,
    'applications_close_at', c.applications_close_at,
    'brand_profile_id', brand.id,
    'brand_handle', brand.handle,
    'brand_display_name', brand.display_name,
    'brand_avatar_path', brand.avatar_path,
    'title', brief.title,
    'brief', brief.brief,
    'requirements', brief.requirements,
    'deliverables_summary', brief.deliverables_summary,
    'rights_summary', brief.rights_summary,
    'account_requirements', brief.account_requirements,
    'flat_pay_minor', brief.flat_pay_minor,
    'currency_code', brief.currency_code,
    'commission_terms', brief.commission_terms,
    'product_terms', brief.product_terms,
    'reimbursement_terms', brief.reimbursement_terms,
    'due_at', brief.due_at,
    'examples', coalesce(examples.items, '[]'::jsonb),
    'shop', case when c.kind = 'tiktok_shop' then
      pg_catalog.jsonb_build_object(
        'product_name', shop.product_name,
        'shop_product_url', shop.shop_product_url,
        'product_video_url', shop.product_video_url,
        'images', coalesce(images.items, '[]'::jsonb)
      ) else null end,
    'ugc', case when c.kind = 'ugc' then
      pg_catalog.jsonb_build_object(
        'posting_model', ugc.posting_model,
        'required_platform', ugc.required_platform,
        'usage_terms', ugc.usage_terms,
        'revision_rounds', ugc.revision_rounds
      ) else null end,
    'meta_ads', case when c.kind = 'meta_ads' then
      pg_catalog.jsonb_build_object(
        'creative_scope', meta.creative_scope,
        'planned_ad_budget_minor', meta.planned_ad_budget_minor,
        'ad_budget_currency_code', meta.ad_budget_currency_code,
        'usage_terms', meta.usage_terms
      ) else null end
  )
  from public.campaigns c
  join public.campaign_versions brief
    on brief.campaign_id = c.id and brief.version = c.published_version
      and brief.kind = c.kind
  join public.brand_workspaces workspace on workspace.id = c.brand_workspace_id
  join public.profiles brand on brand.id = workspace.profile_id
  left join public.campaign_shop_details shop
    on shop.campaign_id = c.id and shop.version = c.published_version
      and c.kind = 'tiktok_shop'
  left join public.campaign_ugc_details ugc
    on ugc.campaign_id = c.id and ugc.version = c.published_version
      and c.kind = 'ugc'
  left join public.campaign_meta_ads_details meta
    on meta.campaign_id = c.id and meta.version = c.published_version
      and c.kind = 'meta_ads'
  left join lateral (
    select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
      'position', example.position,
      'reference_url', example.reference_url,
      'note', example.note
    ) order by example.position) as items
    from public.campaign_examples example
    where example.campaign_id = c.id and example.version = c.published_version
  ) examples on true
  left join lateral (
    select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
      'position', image.position,
      'storage_path', image.storage_path
    ) order by image.position) as items
    from public.campaign_shop_images image
    join public.campaign_shop_media_records media
      on media.campaign_id = image.campaign_id
        and media.storage_path = image.storage_path
    where image.campaign_id = c.id and image.version = c.published_version
      and c.kind = 'tiktok_shop'
  ) images on true
  where c.id = p_campaign_id and c.visibility = 'public'
    and c.state = 'published' and c.published_version is not null
    and c.published_at is not null
    and brand.kind = 'brand' and brand.published_at is not null;
$$;

revoke all on function public.get_public_campaign_detail(uuid)
  from public, anon, authenticated;
grant execute on function public.get_public_campaign_detail(uuid)
  to anon, authenticated;
