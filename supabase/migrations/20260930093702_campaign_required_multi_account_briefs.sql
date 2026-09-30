-- ANA-045: a Brand can explicitly require two verified accounts on selected
-- platforms. The requirement belongs to the immutable campaign version, so
-- applications and deals always use the rule from the brief they pinned.
-- Existing versions default to no multi-account requirement.

alter table public.campaign_versions
  add column required_two_account_platforms public.cosign_social_platform[]
    not null default '{}'::public.cosign_social_platform[];

create function cosign_private.finish_campaign_account_requirements_save(
  p_actor uuid,
  p_request_id uuid,
  p_campaign_id uuid,
  p_expected_version integer,
  p_saved_version integer,
  p_required_platforms text[]
)
returns integer
language plpgsql
set search_path = ''
as $$
declare
  v_kind public.cosign_campaign_type;
  v_latest_version integer;
  v_published_version integer;
  v_ugc_required_platform text;
  v_required_platforms public.cosign_social_platform[];
begin
  if p_actor is null or p_actor <> auth.uid() then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_campaign_id is null or p_expected_version is null
      or p_saved_version is null or p_saved_version <= p_expected_version
      or p_required_platforms is null
      or pg_catalog.cardinality(p_required_platforms) > 5
      or exists (select 1 from pg_catalog.unnest(p_required_platforms) item(value)
        where item.value is null)
      or (select pg_catalog.count(*) from pg_catalog.unnest(p_required_platforms)
          as item(value))
        <> (select pg_catalog.count(distinct item.value)
          from pg_catalog.unnest(p_required_platforms) as item(value)) then
    raise exception 'invalid_campaign_account_requirements'
      using errcode = '22023';
  end if;

  select coalesce(pg_catalog.array_agg(
      item.value::public.cosign_social_platform order by item.value
    ), '{}'::public.cosign_social_platform[])
    into v_required_platforms
    from pg_catalog.unnest(p_required_platforms) item(value);

  select campaign.kind, campaign.latest_version, campaign.published_version
    into v_kind, v_latest_version, v_published_version
    from public.campaigns campaign
    where campaign.id = p_campaign_id;
  if not found or v_latest_version <> p_saved_version
      or (v_published_version is not null
        and p_saved_version <= v_published_version) then
    raise exception 'campaign_version_conflict' using errcode = 'P0001';
  end if;

  if v_kind = 'tiktok_shop' and not
      (v_required_platforms <@ array['tiktok_shop']::public.cosign_social_platform[]) then
    raise exception 'campaign_account_platform_invalid' using errcode = '22023';
  elsif v_kind = 'meta_ads' and not
      (v_required_platforms <@ array['instagram', 'facebook']::public.cosign_social_platform[]) then
    raise exception 'campaign_account_platform_invalid' using errcode = '22023';
  elsif v_kind = 'ugc' and pg_catalog.cardinality(v_required_platforms) > 0 then
    select nullif(pg_catalog.lower(pg_catalog.btrim(detail.required_platform)), '')
      into v_ugc_required_platform
      from public.campaign_ugc_details detail
      where detail.campaign_id = p_campaign_id
        and detail.version = p_saved_version;
    if v_ugc_required_platform = 'tiktok shop' then
      v_ugc_required_platform := 'tiktok_shop';
    end if;
    if v_ugc_required_platform is not null then
      if v_ugc_required_platform not in (
          'tiktok', 'tiktok_shop', 'instagram', 'facebook', 'youtube'
        ) or v_required_platforms <> array[
          v_ugc_required_platform::public.cosign_social_platform
        ] then
        raise exception 'campaign_account_platform_invalid'
          using errcode = '22023';
      end if;
    end if;
  end if;

  -- The existing draft writer owns the full request idempotency record and
  -- has already checked every other submitted field. On an exact retry it
  -- returns the same version; this comparison pins the additional field to
  -- that request without a second write or audit event.
  if exists (
    select 1 from public.campaign_versions version
    where version.campaign_id = p_campaign_id
      and version.version = p_saved_version
      and version.required_two_account_platforms = v_required_platforms
  ) then
    return p_saved_version;
  end if;

  update public.campaign_versions version
    set required_two_account_platforms = v_required_platforms
    where version.campaign_id = p_campaign_id
      and version.version = p_saved_version
      and version.required_two_account_platforms = '{}'
      and exists (
        select 1 from public.campaigns campaign
        where campaign.id = p_campaign_id
          and campaign.latest_version = p_saved_version
          and (campaign.published_version is null
            or p_saved_version > campaign.published_version)
      );
  if not found then
    raise exception 'campaign_request_conflict' using errcode = '23505';
  end if;

  if pg_catalog.cardinality(v_required_platforms) > 0 then
    insert into public.audit_events (
    actor_user_id, action, subject_type, subject_id, request_id, details
  ) values (
      p_actor, 'campaign_multi_account_requirement_saved', 'campaign',
      p_campaign_id, p_request_id, pg_catalog.jsonb_build_object(
        'version', p_saved_version,
        'platforms', to_jsonb(v_required_platforms)
      )
    );
  end if;
  return p_saved_version;
end;
$$;
revoke all on function cosign_private.finish_campaign_account_requirements_save(
  uuid, uuid, uuid, integer, integer, text[]
) from public, anon, authenticated;

-- The new named wrappers keep the old deliverable RPCs callable while making
-- the structured requirement part of the same save transaction.
create function public.save_shop_campaign_draft_with_account_requirements(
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
  p_deliverable_items jsonb default '[]'::jsonb,
  p_required_two_account_platforms text[] default '{}'
)
returns integer
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_version integer;
begin
  v_version := public.save_shop_campaign_draft_with_deliverables(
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
    p_product_image_paths := p_product_image_paths,
    p_deliverable_items := p_deliverable_items
  );
  return cosign_private.finish_campaign_account_requirements_save(
    v_actor, p_request_id, p_campaign_id, p_expected_version, v_version,
    p_required_two_account_platforms
  );
end;
$$;

create function public.save_ugc_campaign_draft_with_account_requirements(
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
  p_deliverable_items jsonb default '[]'::jsonb,
  p_required_two_account_platforms text[] default '{}'
)
returns integer
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_version integer;
begin
  v_version := public.save_ugc_campaign_draft_with_deliverables(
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
    p_usage_terms := p_usage_terms, p_revision_rounds := p_revision_rounds,
    p_deliverable_items := p_deliverable_items
  );
  return cosign_private.finish_campaign_account_requirements_save(
    v_actor, p_request_id, p_campaign_id, p_expected_version, v_version,
    p_required_two_account_platforms
  );
end;
$$;

create function public.save_meta_ads_campaign_draft_with_account_requirements(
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
  p_deliverable_items jsonb default '[]'::jsonb,
  p_required_two_account_platforms text[] default '{}'
)
returns integer
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_version integer;
begin
  v_version := public.save_meta_ads_campaign_draft_with_deliverables(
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
    p_usage_terms := p_usage_terms,
    p_deliverable_items := p_deliverable_items
  );
  return cosign_private.finish_campaign_account_requirements_save(
    v_actor, p_request_id, p_campaign_id, p_expected_version, v_version,
    p_required_two_account_platforms
  );
end;
$$;

revoke all on function public.save_shop_campaign_draft_with_account_requirements(
  uuid, integer, uuid, text, text, text, text, text, text, bigint, text,
  text, text, text, timestamptz, text[], text[], text, text, text, text[],
  jsonb, text[]
) from public, anon;
revoke all on function public.save_ugc_campaign_draft_with_account_requirements(
  uuid, integer, uuid, text, text, text, text, text, text, bigint, text,
  text, text, text, timestamptz, text[], text[], text, text, text, integer,
  jsonb, text[]
) from public, anon;
revoke all on function public.save_meta_ads_campaign_draft_with_account_requirements(
  uuid, integer, uuid, text, text, text, text, text, text, bigint, text,
  text, text, text, timestamptz, text[], text[], text, bigint, text, text,
  jsonb, text[]
) from public, anon;
grant execute on function public.save_shop_campaign_draft_with_account_requirements(
  uuid, integer, uuid, text, text, text, text, text, text, bigint, text,
  text, text, text, timestamptz, text[], text[], text, text, text, text[],
  jsonb, text[]
) to authenticated;
grant execute on function public.save_ugc_campaign_draft_with_account_requirements(
  uuid, integer, uuid, text, text, text, text, text, text, bigint, text,
  text, text, text, timestamptz, text[], text[], text, text, text, integer,
  jsonb, text[]
) to authenticated;
grant execute on function public.save_meta_ads_campaign_draft_with_account_requirements(
  uuid, integer, uuid, text, text, text, text, text, text, bigint, text,
  text, text, text, timestamptz, text[], text[], text, bigint, text, text,
  jsonb, text[]
) to authenticated;

-- Public details and deal workspaces expose the exact saved version's rule.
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
    and c.published_at is not null
    and brand.kind = 'brand' and brand.published_at is not null;
$$;
revoke all on function public.get_public_campaign_detail(uuid)
  from public, anon, authenticated;
grant execute on function public.get_public_campaign_detail(uuid)
  to anon, authenticated;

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
      version.deliverable_items, version.required_two_account_platforms,
      version.rights_summary, version.account_requirements, version.due_at,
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

-- Replace the platform uniqueness guard: one account is the default; a brief
-- that explicitly flags a platform permits a pair, never a third account.
drop trigger application_account_selections_platform_guard
  on public.application_account_selections;
drop index public.application_account_selections_one_per_platform_key;
create index application_account_selections_platform_lookup_idx
  on public.application_account_selections (application_id, platform);

create or replace function cosign_private.set_application_selection_platform()
returns trigger
language plpgsql
set search_path = ''
as $$
declare
  v_required_platforms public.cosign_social_platform[];
  v_max_per_platform integer;
  v_existing_count integer;
begin
  select connection.platform into new.platform
    from public.creator_social_connections connection
    where connection.id = new.connection_id
      and connection.creator_user_id = new.creator_user_id;
  if not found then
    raise exception 'application_account_unavailable' using errcode = '42501';
  end if;

  select version.required_two_account_platforms
    into v_required_platforms
    from public.campaign_applications application
    join public.campaign_versions version
      on version.campaign_id = application.campaign_id
        and version.version = application.campaign_version
    where application.id = new.application_id
      and application.creator_user_id = new.creator_user_id;
  if not found then
    raise exception 'application_unavailable' using errcode = '42501';
  end if;

  v_max_per_platform := case
    when new.platform = any(v_required_platforms) then 2 else 1 end;
  select pg_catalog.count(*) into v_existing_count
    from public.application_account_selections selection
    where selection.application_id = new.application_id
      and selection.platform = new.platform
      and (tg_op = 'INSERT' or
        (selection.application_id, selection.connection_id)
          <> (old.application_id, old.connection_id));
  if v_existing_count >= v_max_per_platform then
    raise exception 'application_platform_account_limit_reached'
      using errcode = '22023';
  end if;
  return new;
end;
$$;
revoke all on function cosign_private.set_application_selection_platform()
  from public, anon, authenticated;
create trigger application_account_selections_platform_guard
  before insert or update of application_id, connection_id, creator_user_id
  on public.application_account_selections
  for each row execute function cosign_private.set_application_selection_platform();

-- The submission routine inserts all selections in one transaction. A
-- deferred check can therefore require the full pair after every row exists.
create function cosign_private.validate_campaign_application_account_requirements()
returns trigger
language plpgsql
set search_path = ''
as $$
declare
  v_required public.cosign_social_platform[];
  v_missing boolean;
begin
  select version.required_two_account_platforms
    into v_required
    from public.campaign_versions version
    where version.campaign_id = new.campaign_id
      and version.version = new.campaign_version;
  if not found then
    raise exception 'campaign_version_conflict' using errcode = 'P0001';
  end if;

  select exists (
    select 1 from pg_catalog.unnest(v_required) required(platform)
    where (select pg_catalog.count(*)
      from public.application_account_selections selection
      where selection.application_id = new.id
        and selection.platform = required.platform) <> 2
  ) into v_missing;
  if v_missing then
    raise exception 'application_required_account_pair_missing'
      using errcode = '22023';
  end if;
  return null;
end;
$$;
revoke all on function cosign_private.validate_campaign_application_account_requirements()
  from public, anon, authenticated;
create constraint trigger campaign_application_account_requirements_check
  after insert on public.campaign_applications
  deferrable initially deferred
  for each row
  execute function cosign_private.validate_campaign_application_account_requirements();
