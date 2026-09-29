-- Public Brand profile campaign summaries with the same privacy boundary as
-- the Creator Board reader. Never expose workspace IDs, owners, or drafts.
-- Forward intent: page published public campaigns for one published Brand.
-- Backfill: none. Only campaigns already published for the Brand are visible.
-- RLS: narrow, read-only SECURITY DEFINER function; no new table grants.
-- Repair: replace this function in a forward migration; no data changes.
-- Test: public_brand_campaign_cards.sql covers filtering, version pinning,
-- pagination, anonymous access, and unpublished/private visibility.

create function public.list_public_brand_campaign_cards(
  p_brand_handle text,
  p_before_at timestamptz default null,
  p_before_id uuid default null,
  p_limit integer default 13
)
returns table (
  campaign_id uuid,
  published_version integer,
  published_at timestamptz,
  campaign_type public.cosign_campaign_type,
  application_intake public.cosign_application_intake,
  applications_close_at timestamptz,
  title text,
  deliverables_summary text,
  flat_pay_minor bigint,
  currency_code text,
  commission_terms text,
  product_terms text,
  reimbursement_terms text,
  brand_profile_id uuid,
  brand_handle text,
  brand_display_name text,
  brand_avatar_path text,
  shop_image_path text
)
language plpgsql stable security definer set search_path = ''
as $$
begin
  if p_brand_handle is null
      or p_brand_handle = ''
      or p_brand_handle <> pg_catalog.btrim(p_brand_handle)
      or pg_catalog.char_length(p_brand_handle) > 80
      or p_limit is null or p_limit < 1 or p_limit > 21
      or (p_before_at is null) <> (p_before_id is null) then
    raise exception 'invalid_public_brand_campaign_query'
      using errcode = '22023';
  end if;

  return query
    select c.id, c.published_version, c.published_at,
      c.kind, c.application_intake, c.applications_close_at,
      version.title, version.deliverables_summary,
      version.flat_pay_minor, version.currency_code,
      version.commission_terms, version.product_terms,
      version.reimbursement_terms,
      brand.id, brand.handle, brand.display_name, brand.avatar_path,
      shop_image.storage_path
    from public.campaigns c
    join public.campaign_versions version
      on version.campaign_id = c.id
        and version.version = c.published_version
    join public.brand_workspaces workspace
      on workspace.id = c.brand_workspace_id
    join public.profiles brand
      on brand.id = workspace.profile_id
    left join lateral (
      select image.storage_path
      from public.campaign_shop_images image
      join public.campaign_shop_media_records media
        on media.campaign_id = image.campaign_id
          and media.storage_path = image.storage_path
      where image.campaign_id = c.id
        and image.version = c.published_version
        and c.kind = 'tiktok_shop'
      order by image.position
      limit 1
    ) shop_image on true
    where brand.handle = p_brand_handle
      and c.visibility = 'public' and c.state = 'published'
      and c.published_version is not null and c.published_at is not null
      and brand.kind = 'brand' and brand.published_at is not null
      and (p_before_at is null
        or (c.published_at, c.id) < (p_before_at, p_before_id))
    order by c.published_at desc, c.id desc
    limit p_limit;
end;
$$;

revoke all on function public.list_public_brand_campaign_cards(
  text, timestamptz, uuid, integer
) from public, anon, authenticated;
grant execute on function public.list_public_brand_campaign_cards(
  text, timestamptz, uuid, integer
) to anon, authenticated;
