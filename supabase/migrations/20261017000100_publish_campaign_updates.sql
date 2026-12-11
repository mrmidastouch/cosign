-- Publish later versions of public campaigns without rewriting prior work.
-- Forward intent: an active Brand owner can publish a validated, immutable
-- draft version. First publication opens intake; later publication advances
-- only the public pointer and keeps the current intake state.
-- Backfill: none. Existing published pointers and application/deal snapshots
-- stay in place until an owner explicitly publishes a newer saved version.
-- RLS: no table grants. The same owner-only, verified-Brand RPC is retained.
-- Retry: actor/request ID returns the exact publication version; changed input
-- or a stale campaign version conflicts. Campaign row locks serialize saves.
-- Repair: forward-only. Never rewrite or remove campaign/application history.
-- Public detail accepts the card's expected version to reject stale deep links.

create or replace function public.publish_public_campaign(
  p_campaign_id uuid,
  p_expected_version integer,
  p_request_id uuid
)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_campaign public.campaigns%rowtype;
  v_version public.campaign_versions%rowtype;
  v_prior cosign_private.campaign_publish_requests%rowtype;
  v_workspace public.brand_workspaces%rowtype;
  v_input jsonb := pg_catalog.jsonb_build_object(
    'campaign_id', p_campaign_id, 'expected_version', p_expected_version
  );
  v_image_count integer;
  v_first_publication boolean;
  v_previous_published_version integer;
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_campaign_id is null or p_expected_version is null
      or p_expected_version < 1 or p_request_id is null then
    raise exception 'invalid_campaign_publish_request' using errcode = '22023';
  end if;

  -- Serialize reuse of one request ID across campaigns and lock the selected
  -- campaign so a simultaneous save or publication cannot move its version.
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(
    'cosign:campaign:publish:' || v_actor::text || ':' || p_request_id::text, 0
  ));
  select * into v_campaign from public.campaigns campaign
    where campaign.id = p_campaign_id for update;
  if v_campaign.id is null then
    raise exception 'campaign_unavailable' using errcode = '42501';
  end if;
  if not exists (
    select 1 from public.brand_memberships membership
    where membership.workspace_id = v_campaign.brand_workspace_id
      and membership.user_id = v_actor
      and membership.role = 'owner' and membership.revoked_at is null
  ) then
    raise exception 'campaign_workspace_forbidden' using errcode = '42501';
  end if;

  select * into v_prior from cosign_private.campaign_publish_requests prior
    where prior.actor_user_id = v_actor and prior.request_id = p_request_id;
  if v_prior.request_id is not null then
    if v_prior.campaign_id <> p_campaign_id or v_prior.input <> v_input then
      raise exception 'campaign_request_conflict' using errcode = '23505';
    end if;
    return v_prior.published_version;
  end if;

  if v_campaign.visibility <> 'public' then
    raise exception 'campaign_not_publishable' using errcode = '55000';
  end if;
  v_first_publication := v_campaign.published_version is null;
  v_previous_published_version := v_campaign.published_version;
  if (v_first_publication and v_campaign.state <> 'draft')
      or (not v_first_publication and v_campaign.state <> 'published') then
    raise exception 'campaign_not_publishable' using errcode = '55000';
  end if;
  if not v_first_publication
      and p_expected_version <= v_campaign.published_version then
    raise exception 'campaign_version_not_newer' using errcode = '55000';
  end if;
  if v_campaign.latest_version <> p_expected_version then
    raise exception 'campaign_version_conflict' using errcode = 'P0001';
  end if;

  select * into v_workspace from public.brand_workspaces workspace
    where workspace.id = v_campaign.brand_workspace_id;
  if v_workspace.id is null or v_workspace.contact_email is null
      or not exists (
        select 1 from public.profiles brand
        join public.brand_profile_details details
          on details.profile_id = brand.id
        where brand.id = v_workspace.profile_id
          and brand.kind = 'brand' and brand.published_at is not null
      ) or not exists (
        select 1 from cosign_private.brand_work_email_verifications proof
        where proof.profile_id = v_workspace.profile_id
          and proof.verified_email = pg_catalog.lower(
            pg_catalog.btrim(v_workspace.contact_email)
          )
      ) then
    raise exception 'brand_not_verified_for_publication' using errcode = '42501';
  end if;

  select * into v_version from public.campaign_versions version
    where version.campaign_id = p_campaign_id
      and version.version = p_expected_version
      and version.kind = v_campaign.kind;
  if v_version.campaign_id is null
      or nullif(pg_catalog.btrim(v_version.title), '') is null
      or nullif(pg_catalog.btrim(v_version.brief), '') is null
      or nullif(pg_catalog.btrim(v_version.deliverables_summary), '') is null
      or (
        coalesce(v_version.flat_pay_minor, 0) = 0
        and nullif(pg_catalog.btrim(v_version.commission_terms), '') is null
        and nullif(pg_catalog.btrim(v_version.product_terms), '') is null
        and nullif(pg_catalog.btrim(v_version.reimbursement_terms), '') is null
      )
      or (v_version.due_at is not null and v_version.due_at <= now())
      or (v_campaign.applications_close_at is not null
        and v_campaign.applications_close_at <= now()) then
    raise exception 'campaign_brief_incomplete' using errcode = '22023';
  end if;

  case v_campaign.kind
    when 'tiktok_shop' then
      if not exists (
        select 1 from public.campaign_shop_details detail
        where detail.campaign_id = p_campaign_id
          and detail.version = p_expected_version
          and nullif(pg_catalog.btrim(detail.product_name), '') is not null
          and detail.shop_product_url ~* '^https?://[^[:space:]/]+(/[^[:space:]]*)?$'
      ) then
        raise exception 'shop_campaign_details_incomplete' using errcode = '22023';
      end if;
      select count(*) into v_image_count from public.campaign_shop_images image
        where image.campaign_id = p_campaign_id
          and image.version = p_expected_version;
      if v_image_count < 3 or v_image_count > 10
          or (select count(distinct image.storage_path)
              from public.campaign_shop_images image
              where image.campaign_id = p_campaign_id
                and image.version = p_expected_version) <> v_image_count
          or exists (
            select 1 from public.campaign_shop_images image
            where image.campaign_id = p_campaign_id
              and image.version = p_expected_version
              and not exists (
                select 1 from public.campaign_shop_media_records media
                where media.campaign_id = p_campaign_id
                  and media.storage_path = image.storage_path
                  and exists (
                    select 1 from storage.objects object
                    where object.bucket_id = media.bucket_id
                      and object.name = pg_catalog.substr(media.storage_path,
                        pg_catalog.length(media.bucket_id) + 2)
                      and object.owner_id = media.owner_user_id::text
                      and object.metadata->>'mimetype' in (
                        'image/jpeg', 'image/png', 'image/webp'
                      )
                  )
              )
          ) then
        raise exception 'shop_campaign_images_incomplete' using errcode = '22023';
      end if;
    when 'ugc' then
      if not exists (
        select 1 from public.campaign_ugc_details detail
        where detail.campaign_id = p_campaign_id
          and detail.version = p_expected_version
          and nullif(pg_catalog.btrim(detail.posting_model), '') is not null
          and nullif(pg_catalog.btrim(detail.usage_terms), '') is not null
      ) then
        raise exception 'ugc_campaign_details_incomplete' using errcode = '22023';
      end if;
    when 'meta_ads' then
      if not exists (
        select 1 from public.campaign_meta_ads_details detail
        where detail.campaign_id = p_campaign_id
          and detail.version = p_expected_version
          and nullif(pg_catalog.btrim(detail.creative_scope), '') is not null
          and nullif(pg_catalog.btrim(detail.usage_terms), '') is not null
      ) then
        raise exception 'meta_campaign_details_incomplete' using errcode = '22023';
      end if;
  end case;

  if v_first_publication then
    update public.campaigns set state = 'published',
        published_version = p_expected_version,
        published_at = now(), application_intake = 'open'
      where id = p_campaign_id and latest_version = p_expected_version
        and published_version is null and state = 'draft';
  else
    update public.campaigns set
        published_version = p_expected_version,
        published_at = now()
      where id = p_campaign_id and latest_version = p_expected_version
        and published_version = v_previous_published_version
        and state = 'published';
  end if;
  if not found then
    raise exception 'campaign_version_conflict' using errcode = 'P0001';
  end if;

  insert into cosign_private.campaign_publish_requests (
    actor_user_id, request_id, campaign_id, input, published_version
  ) values (v_actor, p_request_id, p_campaign_id, v_input, p_expected_version);
  insert into public.audit_events (
    actor_user_id, action, subject_type, subject_id, request_id, details
  ) values (
    v_actor,
    case when v_first_publication then 'campaign_published'
      else 'campaign_listing_updated' end,
    'campaign', p_campaign_id, p_request_id,
    pg_catalog.jsonb_build_object(
      'version', p_expected_version,
      'previous_published_version', v_previous_published_version
    )
  );
  return p_expected_version;
end;
$$;
revoke execute on function public.publish_public_campaign(uuid, integer, uuid)
  from public, anon;
grant execute on function public.publish_public_campaign(uuid, integer, uuid)
  to authenticated;

-- A Board card carries the published version it showed. Bind the detail read
-- to that version so a stale deep link never silently swaps in different terms.
create function public.get_public_campaign_detail(
  p_campaign_id uuid, p_expected_published_version integer
)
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
    'deliverable_items', brief.deliverable_items,
    'required_two_account_platforms', to_jsonb(brief.required_two_account_platforms),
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
    and p_expected_published_version > 0
    and c.published_version = p_expected_published_version
    and c.published_at is not null
    and brand.kind = 'brand' and brand.published_at is not null;
$$;

-- Keep the original ID-only call compatible for direct/current listing loads.
create or replace function public.get_public_campaign_detail(p_campaign_id uuid)
returns jsonb
language sql stable security definer set search_path = ''
as $$
  select public.get_public_campaign_detail(p_campaign_id, campaign.published_version)
  from public.campaigns campaign
  where campaign.id = p_campaign_id and campaign.visibility = 'public'
    and campaign.state = 'published' and campaign.published_version is not null;
$$;
revoke all on function public.get_public_campaign_detail(uuid, integer)
  from public, anon, authenticated;
grant execute on function public.get_public_campaign_detail(uuid, integer)
  to anon, authenticated;
revoke all on function public.get_public_campaign_detail(uuid)
  from public, anon, authenticated;
grant execute on function public.get_public_campaign_detail(uuid)
  to anon, authenticated;
