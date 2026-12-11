-- Store the UGC account eligibility terms as part of the exact immutable
-- campaign version. These terms are shown before applying and copied into the
-- contract's category snapshot when an application is accepted or outreach is
-- sent.
begin;

alter table public.campaign_ugc_details
  add column creator_account_setup text,
  add column follower_minimum integer,
  add column account_age_minimum text,
  add constraint campaign_ugc_details_creator_account_setup_check
    check (creator_account_setup is null or creator_account_setup in (
      'new_account', 'existing_account'
    )),
  add constraint campaign_ugc_details_follower_minimum_check
    check (follower_minimum is null or follower_minimum between 0 and 100000000),
  add constraint campaign_ugc_details_account_age_minimum_check
    check (account_age_minimum is null or account_age_minimum in (
      'none', '3_months', '6_months', '1_year'
    )),
  add constraint campaign_ugc_details_account_age_setup_check
    check (
      (creator_account_setup = 'new_account' and account_age_minimum is null)
      or (creator_account_setup = 'existing_account')
      or (creator_account_setup is null and account_age_minimum is null)
    );

create table cosign_private.ugc_creator_condition_save_requests (
  actor_user_id uuid not null references auth.users (id) on delete cascade,
  request_id uuid not null,
  campaign_id uuid not null references public.campaigns (id) on delete restrict,
  expected_version integer not null check (expected_version > 0),
  saved_version integer check (saved_version is null or saved_version > expected_version),
  input jsonb not null check (jsonb_typeof(input) = 'object'),
  created_at timestamptz not null default now(),
  primary key (actor_user_id, request_id)
);
alter table cosign_private.ugc_creator_condition_save_requests enable row level security;
revoke all on cosign_private.ugc_creator_condition_save_requests
  from public, anon, authenticated;

-- This wrapper keeps the existing complete-snapshot save, checklist, and
-- two-account request semantics in one database transaction while binding the
-- structured UGC eligibility fields to that exact saved version.
create function public.save_ugc_campaign_draft_with_creator_requirements(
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
  p_required_two_account_platforms text[] default '{}',
  p_creator_account_setup text default null,
  p_follower_minimum integer default null,
  p_account_age_minimum text default null
)
returns integer
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_campaign public.campaigns%rowtype;
  v_prior cosign_private.ugc_creator_condition_save_requests%rowtype;
  v_input jsonb;
  v_version integer;
  v_current public.campaign_ugc_details%rowtype;
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_campaign_id is null or p_expected_version is null
      or p_expected_version < 1 or p_request_id is null then
    raise exception 'invalid_ugc_creator_requirements' using errcode = '22023';
  end if;
  if (p_creator_account_setup is not null
        and p_creator_account_setup not in ('new_account', 'existing_account'))
      or (p_creator_account_setup = 'new_account' and p_account_age_minimum is not null)
      or (p_creator_account_setup = 'existing_account'
        and p_account_age_minimum is not null
        and p_account_age_minimum not in ('none', '3_months', '6_months', '1_year'))
      or (p_account_age_minimum is not null
        and p_creator_account_setup is distinct from 'existing_account')
      or (p_follower_minimum is not null
        and p_follower_minimum not between 0 and 100000000) then
    raise exception 'invalid_ugc_creator_requirements' using errcode = '22023';
  end if;

  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(
    'cosign:ugc-creator-requirements:' || v_actor::text || ':' || p_request_id::text, 0
  ));
  select * into v_campaign from public.campaigns campaign
    where campaign.id = p_campaign_id for update;
  if v_campaign.id is null or v_campaign.kind <> 'ugc'
      or not exists (
        select 1 from public.brand_memberships membership
        where membership.workspace_id = v_campaign.brand_workspace_id
          and membership.user_id = v_actor and membership.role = 'owner'
          and membership.revoked_at is null
      ) then
    raise exception 'campaign_draft_unavailable' using errcode = '42501';
  end if;

  v_input := pg_catalog.jsonb_build_object(
    'campaign_id', p_campaign_id,
    'expected_version', p_expected_version,
    'creator_account_setup', p_creator_account_setup,
    'follower_minimum', p_follower_minimum,
    'account_age_minimum', p_account_age_minimum
  );
  select * into v_prior from cosign_private.ugc_creator_condition_save_requests request
    where request.actor_user_id = v_actor and request.request_id = p_request_id;
  if v_prior.request_id is not null and (
      v_prior.campaign_id <> p_campaign_id
      or v_prior.expected_version <> p_expected_version
      or v_prior.input <> v_input
  ) then
    raise exception 'campaign_request_conflict' using errcode = '23505';
  end if;

  v_version := public.save_ugc_campaign_draft_with_account_requirements(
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
    p_deliverable_items := p_deliverable_items,
    p_required_two_account_platforms := p_required_two_account_platforms
  );
  if v_prior.saved_version is not null and v_prior.saved_version <> v_version then
    raise exception 'campaign_version_conflict' using errcode = 'P0001';
  end if;

  select * into v_current from public.campaign_ugc_details detail
    where detail.campaign_id = p_campaign_id and detail.version = v_version;
  if v_current.campaign_id is null then
    raise exception 'campaign_brief_unavailable' using errcode = '55000';
  end if;
  if v_prior.saved_version is not null then
    if v_current.creator_account_setup is distinct from p_creator_account_setup
        or v_current.follower_minimum is distinct from p_follower_minimum
        or v_current.account_age_minimum is distinct from p_account_age_minimum then
      raise exception 'campaign_request_conflict' using errcode = '23505';
    end if;
  elsif v_campaign.published_version = v_version then
    if v_current.creator_account_setup is distinct from p_creator_account_setup
        or v_current.follower_minimum is distinct from p_follower_minimum
        or v_current.account_age_minimum is distinct from p_account_age_minimum then
      raise exception 'campaign_version_conflict' using errcode = 'P0001';
    end if;
  else
    if v_campaign.latest_version <> v_version then
      raise exception 'campaign_version_conflict' using errcode = 'P0001';
    end if;
    update public.campaign_ugc_details set
      creator_account_setup = p_creator_account_setup,
      follower_minimum = p_follower_minimum,
      account_age_minimum = p_account_age_minimum
    where campaign_id = p_campaign_id and version = v_version;
  end if;

  if v_prior.request_id is null then
    insert into cosign_private.ugc_creator_condition_save_requests (
      actor_user_id, request_id, campaign_id, expected_version,
      saved_version, input
    ) values (
      v_actor, p_request_id, p_campaign_id, p_expected_version,
      v_version, v_input
    );
    insert into public.audit_events (
      actor_user_id, action, subject_type, subject_id, request_id, details
    ) values (
      v_actor, 'ugc_creator_requirements_saved', 'campaign', p_campaign_id,
      p_request_id, pg_catalog.jsonb_build_object(
        'version', v_version,
        'creator_account_setup', p_creator_account_setup,
        'follower_minimum', p_follower_minimum,
        'account_age_minimum', p_account_age_minimum
      )
    );
  end if;
  return v_version;
end;
$$;
revoke all on function public.save_ugc_campaign_draft_with_creator_requirements(
  uuid, integer, uuid, text, text, text, text, text, text, bigint, text,
  text, text, text, timestamptz, text[], text[], text, text, text, integer,
  jsonb, text[], text, integer, text
) from public, anon;
grant execute on function public.save_ugc_campaign_draft_with_creator_requirements(
  uuid, integer, uuid, text, text, text, text, text, text, bigint, text,
  text, text, text, timestamptz, text[], text[], text, text, text, integer,
  jsonb, text[], text, integer, text
) to authenticated;

create function cosign_private.require_ugc_creator_requirements_before_publish()
returns trigger language plpgsql set search_path = '' as $$
declare
  v_detail public.campaign_ugc_details%rowtype;
begin
  if new.published_version is not null
      and new.published_version is distinct from old.published_version
      and new.kind = 'ugc' then
    select * into v_detail from public.campaign_ugc_details detail
      where detail.campaign_id = new.id and detail.version = new.published_version;
    if v_detail.campaign_id is null
        or v_detail.creator_account_setup is null
        or (v_detail.creator_account_setup = 'existing_account'
          and v_detail.account_age_minimum is null)
        or (v_detail.creator_account_setup = 'new_account'
          and v_detail.account_age_minimum is not null) then
      raise exception 'ugc_creator_requirements_incomplete' using errcode = '22023';
    end if;
  end if;
  return new;
end;
$$;
revoke all on function cosign_private.require_ugc_creator_requirements_before_publish()
  from public, anon, authenticated;
create trigger campaigns_require_ugc_creator_requirements_before_publish
  before update of published_version on public.campaigns
  for each row execute function cosign_private.require_ugc_creator_requirements_before_publish();

create or replace function public.get_public_campaign_detail(
  p_campaign_id uuid, p_expected_published_version integer
)
returns jsonb language sql stable security definer set search_path = '' as $$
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
        'revision_rounds', ugc.revision_rounds,
        'creator_account_setup', ugc.creator_account_setup,
        'follower_minimum', ugc.follower_minimum,
        'account_age_minimum', ugc.account_age_minimum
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
      'position', example.position, 'reference_url', example.reference_url,
      'note', example.note
    ) order by example.position) as items
    from public.campaign_examples example
    where example.campaign_id = c.id and example.version = c.published_version
  ) examples on true
  left join lateral (
    select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
      'position', image.position, 'storage_path', image.storage_path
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
  ugc_details jsonb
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

commit;
