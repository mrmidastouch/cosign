-- Campaign versions may carry an explicitly authored deliverable checklist.
-- The existing free-text summary remains intact for legacy briefs; it is never
-- parsed into checklist items. Each item is only a title and instructions.
-- Timing stays at campaign level and no item implies a separate payment.
-- RLS on campaign_versions continues to scope checklist reads to published
-- public versions or active Brand members. Writes go through owner-only RPCs.
-- Exact retries bind the checklist to the same actor/request and full payload.
-- Test: campaign_deliverable_definitions.sql covers validation, permissions,
-- version pinning, audit, exact retry, and changed-payload conflict.

alter table public.campaign_versions
  add column deliverable_items jsonb not null default '[]'::jsonb,
  add constraint campaign_versions_deliverable_items_array check (
    jsonb_typeof(deliverable_items) = 'array'
      and jsonb_array_length(deliverable_items) <= 50
  );

-- Extend the version-pinned public brief without exposing draft checklist data.
create or replace function public.get_public_campaign_detail(p_campaign_id uuid)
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

-- A Creator may read the checklist attached to their deal's pinned brief,
-- even if the campaign has since moved to a different version or closed.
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
      version.deliverable_items, version.rights_summary,
      version.account_requirements, version.due_at,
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

create table cosign_private.campaign_deliverable_save_requests (
  actor_user_id uuid not null references auth.users (id) on delete restrict,
  request_id uuid not null,
  campaign_id uuid not null,
  expected_version integer not null check (expected_version > 0),
  saved_version integer not null check (saved_version > expected_version),
  deliverable_items jsonb not null
    check (jsonb_typeof(deliverable_items) = 'array'),
  created_at timestamptz not null default now(),
  primary key (actor_user_id, request_id),
  foreign key (campaign_id, saved_version)
    references public.campaign_versions (campaign_id, version) on delete restrict
);
alter table cosign_private.campaign_deliverable_save_requests
  enable row level security;
revoke all on cosign_private.campaign_deliverable_save_requests
  from public, anon, authenticated;

create function cosign_private.begin_campaign_deliverable_save(
  p_campaign_id uuid,
  p_expected_version integer,
  p_request_id uuid,
  p_deliverable_items jsonb
)
returns table(retry_version integer, actor_user_id uuid)
language plpgsql
set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_prior cosign_private.campaign_deliverable_save_requests%rowtype;
  v_base cosign_private.campaign_draft_save_requests%rowtype;
  v_item jsonb;
  v_item_count integer;
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_campaign_id is null or p_expected_version is null
      or p_expected_version < 1 or p_request_id is null
      or p_deliverable_items is null
      or jsonb_typeof(p_deliverable_items) <> 'array'
      or jsonb_array_length(p_deliverable_items) > 50 then
    raise exception 'invalid_campaign_deliverable_request'
      using errcode = '22023';
  end if;

  for v_item in select value from jsonb_array_elements(p_deliverable_items)
  loop
    if jsonb_typeof(v_item) <> 'object'
        or v_item - array['id', 'title', 'instructions'] <> '{}'::jsonb
        or jsonb_typeof(v_item -> 'id') is distinct from 'string'
        or coalesce(v_item ->> 'id', '') !~*
          '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
        or jsonb_typeof(v_item -> 'title') is distinct from 'string'
        or char_length(btrim(coalesce(v_item ->> 'title', ''))) not between 1 and 120
        or (v_item ? 'instructions' and
          jsonb_typeof(v_item -> 'instructions') not in ('string', 'null'))
        or char_length(coalesce(v_item ->> 'instructions', '')) > 2000 then
      raise exception 'invalid_campaign_deliverable_item'
        using errcode = '22023';
    end if;
  end loop;
  select count(*) into v_item_count
    from jsonb_array_elements(p_deliverable_items) item;
  if v_item_count <> (
      select count(distinct item.value ->> 'id')
        from jsonb_array_elements(p_deliverable_items) item
    ) then
    raise exception 'duplicate_campaign_deliverable_id'
      using errcode = '22023';
  end if;

  -- Serialize the companion checklist and core version save on the same key.
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(
    'cosign:campaign:save:' || v_actor::text || ':' || p_request_id::text, 0
  ));
  select * into v_prior
    from cosign_private.campaign_deliverable_save_requests request
    where request.actor_user_id = v_actor and request.request_id = p_request_id;
  if v_prior.request_id is not null then
    if v_prior.campaign_id <> p_campaign_id
        or v_prior.expected_version <> p_expected_version
        or v_prior.deliverable_items <> p_deliverable_items then
      raise exception 'campaign_request_conflict' using errcode = '23505';
    end if;
    return query select v_prior.saved_version, v_actor;
    return;
  end if;

  -- A key already used by the legacy writer cannot be upgraded with a
  -- checklist after the fact; that would make the retry payload ambiguous.
  select * into v_base from cosign_private.campaign_draft_save_requests request
    where request.actor_user_id = v_actor and request.request_id = p_request_id;
  if v_base.request_id is not null then
    raise exception 'campaign_request_conflict' using errcode = '23505';
  end if;
  return query select null::integer, v_actor;
end;
$$;

create function cosign_private.finish_campaign_deliverable_save(
  p_actor uuid,
  p_request_id uuid,
  p_campaign_id uuid,
  p_expected_version integer,
  p_saved_version integer,
  p_deliverable_items jsonb
)
returns integer
language plpgsql
set search_path = ''
as $$
begin
  if p_actor is null or p_actor <> auth.uid() then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  update public.campaign_versions version
    set deliverable_items = p_deliverable_items
    where version.campaign_id = p_campaign_id
      and version.version = p_saved_version
      and exists (
        select 1 from public.campaigns campaign
        where campaign.id = p_campaign_id
          and campaign.latest_version = p_saved_version
          and (campaign.published_version is null
            or p_saved_version > campaign.published_version)
      );
  if not found then
    raise exception 'campaign_version_conflict' using errcode = 'P0001';
  end if;
  insert into cosign_private.campaign_deliverable_save_requests (
    actor_user_id, request_id, campaign_id, expected_version, saved_version,
    deliverable_items
  ) values (
    p_actor, p_request_id, p_campaign_id, p_expected_version, p_saved_version,
    p_deliverable_items
  );
  insert into public.audit_events (
    actor_user_id, action, subject_type, subject_id, request_id, details
  ) values (
    p_actor, 'campaign_deliverables_saved', 'campaign', p_campaign_id,
    p_request_id, pg_catalog.jsonb_build_object(
      'version', p_saved_version,
      'item_count', jsonb_array_length(p_deliverable_items)
    )
  );
  return p_saved_version;
end;
$$;

revoke execute on function cosign_private.begin_campaign_deliverable_save(
  uuid, integer, uuid, jsonb
) from public, anon, authenticated;
revoke execute on function cosign_private.finish_campaign_deliverable_save(
  uuid, uuid, uuid, integer, integer, jsonb
) from public, anon, authenticated;

create function public.save_shop_campaign_draft_with_deliverables(
  p_campaign_id uuid, p_expected_version integer, p_request_id uuid,
  p_title text default null, p_brief text default null,
  p_requirements text default null, p_deliverables_summary text default null,
  p_rights_summary text default null, p_account_requirements text default null,
  p_flat_pay_minor bigint default null, p_currency_code text default null,
  p_commission_terms text default null, p_product_terms text default null,
  p_reimbursement_terms text default null, p_due_at timestamptz default null,
  p_example_urls text[] default '{}', p_example_notes text[] default '{}',
  p_product_name text default null, p_shop_product_url text default null,
  p_product_video_url text default null, p_product_image_paths text[] default '{}',
  p_deliverable_items jsonb default '[]'::jsonb
)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_retry_version integer;
  v_actor uuid;
  v_version integer;
begin
  select state.retry_version, state.actor_user_id
    into v_retry_version, v_actor
    from cosign_private.begin_campaign_deliverable_save(
      p_campaign_id, p_expected_version, p_request_id, p_deliverable_items
    ) state;
  v_version := public.save_shop_campaign_draft(
    p_campaign_id := p_campaign_id,
    p_expected_version := p_expected_version,
    p_request_id := p_request_id,
    p_title := p_title, p_brief := p_brief,
    p_requirements := p_requirements,
    p_deliverables_summary := p_deliverables_summary,
    p_rights_summary := p_rights_summary,
    p_account_requirements := p_account_requirements,
    p_flat_pay_minor := p_flat_pay_minor, p_currency_code := p_currency_code,
    p_commission_terms := p_commission_terms, p_product_terms := p_product_terms,
    p_reimbursement_terms := p_reimbursement_terms, p_due_at := p_due_at,
    p_example_urls := p_example_urls, p_example_notes := p_example_notes,
    p_product_name := p_product_name, p_shop_product_url := p_shop_product_url,
    p_product_video_url := p_product_video_url,
    p_product_image_paths := p_product_image_paths
  );
  if v_retry_version is not null then
    if v_version <> v_retry_version then
      raise exception 'campaign_version_conflict' using errcode = 'P0001';
    end if;
    return v_version;
  end if;
  return cosign_private.finish_campaign_deliverable_save(
    v_actor, p_request_id, p_campaign_id, p_expected_version, v_version,
    p_deliverable_items
  );
end;
$$;

create function public.save_ugc_campaign_draft_with_deliverables(
  p_campaign_id uuid, p_expected_version integer, p_request_id uuid,
  p_title text default null, p_brief text default null,
  p_requirements text default null, p_deliverables_summary text default null,
  p_rights_summary text default null, p_account_requirements text default null,
  p_flat_pay_minor bigint default null, p_currency_code text default null,
  p_commission_terms text default null, p_product_terms text default null,
  p_reimbursement_terms text default null, p_due_at timestamptz default null,
  p_example_urls text[] default '{}', p_example_notes text[] default '{}',
  p_posting_model text default null, p_required_platform text default null,
  p_usage_terms text default null, p_revision_rounds integer default null,
  p_deliverable_items jsonb default '[]'::jsonb
)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_retry_version integer;
  v_actor uuid;
  v_version integer;
begin
  select state.retry_version, state.actor_user_id
    into v_retry_version, v_actor
    from cosign_private.begin_campaign_deliverable_save(
      p_campaign_id, p_expected_version, p_request_id, p_deliverable_items
    ) state;
  v_version := public.save_ugc_campaign_draft(
    p_campaign_id := p_campaign_id,
    p_expected_version := p_expected_version,
    p_request_id := p_request_id,
    p_title := p_title, p_brief := p_brief,
    p_requirements := p_requirements,
    p_deliverables_summary := p_deliverables_summary,
    p_rights_summary := p_rights_summary,
    p_account_requirements := p_account_requirements,
    p_flat_pay_minor := p_flat_pay_minor, p_currency_code := p_currency_code,
    p_commission_terms := p_commission_terms, p_product_terms := p_product_terms,
    p_reimbursement_terms := p_reimbursement_terms, p_due_at := p_due_at,
    p_example_urls := p_example_urls, p_example_notes := p_example_notes,
    p_posting_model := p_posting_model,
    p_required_platform := p_required_platform,
    p_usage_terms := p_usage_terms, p_revision_rounds := p_revision_rounds
  );
  if v_retry_version is not null then
    if v_version <> v_retry_version then
      raise exception 'campaign_version_conflict' using errcode = 'P0001';
    end if;
    return v_version;
  end if;
  return cosign_private.finish_campaign_deliverable_save(
    v_actor, p_request_id, p_campaign_id, p_expected_version, v_version,
    p_deliverable_items
  );
end;
$$;

create function public.save_meta_ads_campaign_draft_with_deliverables(
  p_campaign_id uuid, p_expected_version integer, p_request_id uuid,
  p_title text default null, p_brief text default null,
  p_requirements text default null, p_deliverables_summary text default null,
  p_rights_summary text default null, p_account_requirements text default null,
  p_flat_pay_minor bigint default null, p_currency_code text default null,
  p_commission_terms text default null, p_product_terms text default null,
  p_reimbursement_terms text default null, p_due_at timestamptz default null,
  p_example_urls text[] default '{}', p_example_notes text[] default '{}',
  p_creative_scope text default null,
  p_planned_ad_budget_minor bigint default null,
  p_ad_budget_currency_code text default null, p_usage_terms text default null,
  p_deliverable_items jsonb default '[]'::jsonb
)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_retry_version integer;
  v_actor uuid;
  v_version integer;
begin
  select state.retry_version, state.actor_user_id
    into v_retry_version, v_actor
    from cosign_private.begin_campaign_deliverable_save(
      p_campaign_id, p_expected_version, p_request_id, p_deliverable_items
    ) state;
  v_version := public.save_meta_ads_campaign_draft(
    p_campaign_id := p_campaign_id,
    p_expected_version := p_expected_version,
    p_request_id := p_request_id,
    p_title := p_title, p_brief := p_brief,
    p_requirements := p_requirements,
    p_deliverables_summary := p_deliverables_summary,
    p_rights_summary := p_rights_summary,
    p_account_requirements := p_account_requirements,
    p_flat_pay_minor := p_flat_pay_minor, p_currency_code := p_currency_code,
    p_commission_terms := p_commission_terms, p_product_terms := p_product_terms,
    p_reimbursement_terms := p_reimbursement_terms, p_due_at := p_due_at,
    p_example_urls := p_example_urls, p_example_notes := p_example_notes,
    p_creative_scope := p_creative_scope,
    p_planned_ad_budget_minor := p_planned_ad_budget_minor,
    p_ad_budget_currency_code := p_ad_budget_currency_code,
    p_usage_terms := p_usage_terms
  );
  if v_retry_version is not null then
    if v_version <> v_retry_version then
      raise exception 'campaign_version_conflict' using errcode = 'P0001';
    end if;
    return v_version;
  end if;
  return cosign_private.finish_campaign_deliverable_save(
    v_actor, p_request_id, p_campaign_id, p_expected_version, v_version,
    p_deliverable_items
  );
end;
$$;

revoke execute on function public.save_shop_campaign_draft_with_deliverables(
  uuid, integer, uuid, text, text, text, text, text, text, bigint, text,
  text, text, text, timestamptz, text[], text[], text, text, text, text[], jsonb
) from public, anon;
revoke execute on function public.save_ugc_campaign_draft_with_deliverables(
  uuid, integer, uuid, text, text, text, text, text, text, bigint, text,
  text, text, text, timestamptz, text[], text[], text, text, text, integer, jsonb
) from public, anon;
revoke execute on function public.save_meta_ads_campaign_draft_with_deliverables(
  uuid, integer, uuid, text, text, text, text, text, text, bigint, text,
  text, text, text, timestamptz, text[], text[], text, bigint, text, text, jsonb
) from public, anon;
grant execute on function public.save_shop_campaign_draft_with_deliverables(
  uuid, integer, uuid, text, text, text, text, text, text, bigint, text,
  text, text, text, timestamptz, text[], text[], text, text, text, text[], jsonb
) to authenticated;
grant execute on function public.save_ugc_campaign_draft_with_deliverables(
  uuid, integer, uuid, text, text, text, text, text, text, bigint, text,
  text, text, text, timestamptz, text[], text[], text, text, text, integer, jsonb
) to authenticated;
grant execute on function public.save_meta_ads_campaign_draft_with_deliverables(
  uuid, integer, uuid, text, text, text, text, text, text, bigint, text,
  text, text, text, timestamptz, text[], text[], text, bigint, text, text, jsonb
) to authenticated;
