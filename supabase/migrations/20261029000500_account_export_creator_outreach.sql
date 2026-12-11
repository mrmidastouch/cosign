-- Include every campaign version already in the export allowlist, including
-- Creator versions received only through direct outreach. Also export the
-- versioned campaign-category details, examples, and registered Shop image
-- references that were missing from the existing allowlist.
-- Scope: private drafts remain limited to their owner/workspace; Creator
-- versions are limited to published briefs and their own applications, deals,
-- and outreach offers. No counterpart messages or file bytes are added.
-- Backfill: none. Existing export receipts are not regenerated.
-- Repair: forward-only; reconcile the function source before reapplying.

begin;

do $$
declare
  v_definition text;
  v_original text;
  v_campaign_scope_marker constant text := $old$
      or exists (
        select 1 from public.deals deal
        where deal.campaign_id = campaign.id and deal.creator_user_id = v_actor
      );$old$;
  v_campaign_scope_replacement constant text := $new$
      or exists (
        select 1 from public.deals deal
        where deal.campaign_id = campaign.id and deal.creator_user_id = v_actor
      )
      or exists (
        select 1 from public.campaign_outreach_offers offer
        where offer.campaign_id = campaign.id and offer.creator_user_id = v_actor
      );$new$;
  v_version_scope_marker constant text := $old$
          or exists (
            select 1 from public.deals deal
            where deal.campaign_id = version_row.campaign_id
              and deal.campaign_version = version_row.version
              and deal.creator_user_id = v_actor
          )
        )), '[]'::jsonb),$old$;
  v_version_scope_replacement constant text := $new$
          or exists (
            select 1 from public.deals deal
            where deal.campaign_id = version_row.campaign_id
              and deal.campaign_version = version_row.version
              and deal.creator_user_id = v_actor
          )
          or exists (
            select 1 from public.campaign_outreach_offers offer
            where offer.campaign_id = version_row.campaign_id
              and offer.campaign_version = version_row.version
              and offer.creator_user_id = v_actor
          )
        )), '[]'::jsonb),$new$;
  v_export_data_marker constant text := $marker$  ) into v_data;

  return pg_catalog.jsonb_build_object($marker$;
  v_export_data_extension constant text := $extension$  ) into v_data;

  v_data := v_data || (
    with allowed_versions as materialized (
      select (entry.value ->> 'campaign_id')::uuid as campaign_id,
        (entry.value ->> 'version')::integer as version
      from pg_catalog.jsonb_array_elements(
        coalesce(v_data -> 'campaign_versions', '[]'::jsonb)
      ) entry(value)
    )
    select pg_catalog.jsonb_build_object(
      'campaign_shop_details', coalesce((
        select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
          'campaign_id', detail.campaign_id, 'version', detail.version,
          'product_name', detail.product_name,
          'shop_product_url', detail.shop_product_url,
          'product_video_url', detail.product_video_url
        ) order by detail.campaign_id, detail.version)
        from public.campaign_shop_details detail
        join allowed_versions allowed
          on allowed.campaign_id = detail.campaign_id
            and allowed.version = detail.version
      ), '[]'::jsonb),
      'campaign_ugc_details', coalesce((
        select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
          'campaign_id', detail.campaign_id, 'version', detail.version,
          'posting_model', detail.posting_model,
          'required_platform', detail.required_platform,
          'usage_terms', detail.usage_terms,
          'revision_rounds', detail.revision_rounds
        ) order by detail.campaign_id, detail.version)
        from public.campaign_ugc_details detail
        join allowed_versions allowed
          on allowed.campaign_id = detail.campaign_id
            and allowed.version = detail.version
      ), '[]'::jsonb),
      'campaign_meta_ads_details', coalesce((
        select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
          'campaign_id', detail.campaign_id, 'version', detail.version,
          'creative_scope', detail.creative_scope,
          'planned_ad_budget_minor', detail.planned_ad_budget_minor,
          'ad_budget_currency_code', detail.ad_budget_currency_code,
          'usage_terms', detail.usage_terms
        ) order by detail.campaign_id, detail.version)
        from public.campaign_meta_ads_details detail
        join allowed_versions allowed
          on allowed.campaign_id = detail.campaign_id
            and allowed.version = detail.version
      ), '[]'::jsonb),
      'campaign_examples', coalesce((
        select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
          'campaign_id', example.campaign_id, 'version', example.version,
          'position', example.position, 'reference_url', example.reference_url,
          'note', example.note
        ) order by example.campaign_id, example.version, example.position)
        from public.campaign_examples example
        join allowed_versions allowed
          on allowed.campaign_id = example.campaign_id
            and allowed.version = example.version
      ), '[]'::jsonb),
      'campaign_shop_images', coalesce((
        select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
          'campaign_id', image.campaign_id, 'version', image.version,
          'position', image.position, 'storage_path', image.storage_path
        ) order by image.campaign_id, image.version, image.position)
        from public.campaign_shop_images image
        join allowed_versions allowed
          on allowed.campaign_id = image.campaign_id
            and allowed.version = image.version
        join public.campaign_shop_media_records media
          on media.campaign_id = image.campaign_id
            and media.storage_path = image.storage_path
      ), '[]'::jsonb)
    )
  );

  return pg_catalog.jsonb_build_object($extension$;
  v_version_marker constant text := '2026-10-29.v2';
begin
  select pg_catalog.pg_get_functiondef(
    'public.export_my_account_data(uuid)'::regprocedure
  ) into v_definition;
  v_original := v_definition;

  if pg_catalog.strpos(v_definition, v_campaign_scope_marker) = 0 then
    raise exception 'account export campaign scope changed; reconcile direct-outreach campaign access manually';
  end if;
  if pg_catalog.strpos(v_definition, v_version_scope_marker) = 0 then
    raise exception 'account export version scope changed; reconcile direct-outreach version access manually';
  end if;
  if pg_catalog.strpos(v_definition, v_export_data_marker) = 0 then
    raise exception 'account export data assembly changed; reconcile campaign detail fields manually';
  end if;
  if pg_catalog.length(v_definition) - pg_catalog.length(
      pg_catalog.replace(v_definition, v_version_marker, '')
    ) <> 2 * pg_catalog.char_length(v_version_marker) then
    raise exception 'account export version markers changed; reconcile version bump manually';
  end if;

  v_definition := pg_catalog.replace(
    v_definition, v_campaign_scope_marker, v_campaign_scope_replacement
  );
  v_definition := pg_catalog.replace(
    v_definition, v_version_scope_marker, v_version_scope_replacement
  );
  v_definition := pg_catalog.replace(
    v_definition, v_export_data_marker, v_export_data_extension
  );
  v_definition := pg_catalog.replace(v_definition, '2026-10-29.v2', '2026-10-29.v3');

  if v_definition = v_original then
    raise exception 'account export direct-outreach scope did not change';
  end if;
  execute v_definition;
end;
$$;

alter table cosign_private.account_data_export_requests
  alter column export_version set default '2026-10-29.v3';

comment on function public.export_my_account_data(uuid) is
  'Returns the signed-in owner’s explicit allowlist, including only the published campaign version and exact campaign versions received through the owner’s direct outreach offers; excludes counterpart messages and provider credentials.';

commit;
