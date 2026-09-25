-- Typed, retry-safe saves for Shop, UGC, and Meta Ads campaign drafts.
-- Forward intent: each editor save writes one new complete version snapshot.
-- Backfill: none; existing version-1 placeholders remain valid drafts.
-- RLS: no new client table grants. Active brand owners call narrow SECURITY
-- DEFINER RPCs; active members retain read-only access through prior RLS.
-- Idempotency: actor/request UUID and canonical input prevent duplicate saves.
-- Indexes: the private request primary key covers retry lookup by actor/key.
-- Repair: forward migration; preserve saved versions and request records.
-- Test: save_campaign_drafts.sql covers all three types, ownership, stale
-- revisions, retry/duplicate audit, invalid details, and public isolation.

create table cosign_private.campaign_draft_save_requests (
  actor_user_id uuid not null references auth.users (id) on delete restrict,
  request_id uuid not null,
  campaign_id uuid not null,
  version integer not null,
  input jsonb not null check (jsonb_typeof(input) = 'object'),
  created_at timestamptz not null default now(),
  primary key (actor_user_id, request_id),
  foreign key (campaign_id, version)
    references public.campaign_versions (campaign_id, version) on delete restrict
);
alter table cosign_private.campaign_draft_save_requests enable row level security;
revoke all on cosign_private.campaign_draft_save_requests
  from public, anon, authenticated;

create function cosign_private.is_optional_http_url(p_value text)
returns boolean
language sql immutable
set search_path = ''
as $$
  select p_value is null or pg_catalog.btrim(p_value) = ''
    or p_value ~* '^https?://[^[:space:]/]+(/[^[:space:]]*)?$';
$$;

create function cosign_private.begin_campaign_draft_save(
  p_campaign_id uuid,
  p_expected_version integer,
  p_request_id uuid,
  p_kind public.cosign_campaign_type,
  p_input jsonb
)
returns table(next_version integer, is_retry boolean, actor_user_id uuid)
language plpgsql
set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_campaign public.campaigns%rowtype;
  v_prior cosign_private.campaign_draft_save_requests%rowtype;
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_campaign_id is null or p_expected_version is null
      or p_request_id is null or p_kind is null or p_input is null then
    raise exception 'invalid_campaign_save_request' using errcode = '22023';
  end if;

  -- Reuse of one request key is serialized even across different campaigns.
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(
    'cosign:campaign:save:' || v_actor::text || ':' || p_request_id::text, 0
  ));
  select * into v_campaign from public.campaigns campaign
    where campaign.id = p_campaign_id for update;
  if v_campaign.id is null or v_campaign.kind <> p_kind then
    raise exception 'campaign_unavailable' using errcode = '42501';
  end if;
  if not exists (
    select 1 from public.brand_memberships membership
    where membership.workspace_id = v_campaign.brand_workspace_id
      and membership.user_id = v_actor
      and membership.role = 'owner'
      and membership.revoked_at is null
  ) then
    raise exception 'campaign_workspace_forbidden' using errcode = '42501';
  end if;

  select * into v_prior from cosign_private.campaign_draft_save_requests prior
    where prior.actor_user_id = v_actor and prior.request_id = p_request_id;
  if v_prior.request_id is not null then
    if v_prior.campaign_id <> p_campaign_id or v_prior.input <> p_input then
      raise exception 'campaign_request_conflict' using errcode = '23505';
    end if;
    return query select v_prior.version, true, v_actor;
    return;
  end if;

  if v_campaign.state not in ('draft', 'published', 'paused') then
    raise exception 'campaign_not_editable' using errcode = '55000';
  end if;
  if p_expected_version <> v_campaign.latest_version then
    raise exception 'campaign_version_conflict' using errcode = 'P0001';
  end if;
  if v_campaign.latest_version = 2147483647 then
    raise exception 'campaign_version_exhausted' using errcode = '22003';
  end if;
  return query select v_campaign.latest_version + 1, false, v_actor;
end;
$$;

create function cosign_private.insert_campaign_draft_common(
  p_campaign_id uuid,
  p_version integer,
  p_kind public.cosign_campaign_type,
  p_title text,
  p_brief text,
  p_requirements text,
  p_deliverables_summary text,
  p_rights_summary text,
  p_account_requirements text,
  p_flat_pay_minor bigint,
  p_currency_code text,
  p_commission_terms text,
  p_product_terms text,
  p_reimbursement_terms text,
  p_due_at timestamptz,
  p_example_urls text[],
  p_example_notes text[]
)
returns void
language plpgsql
set search_path = ''
as $$
begin
  if pg_catalog.cardinality(coalesce(p_example_urls, '{}'::text[]))
      <> pg_catalog.cardinality(coalesce(p_example_notes, '{}'::text[]))
      or pg_catalog.cardinality(coalesce(p_example_urls, '{}'::text[])) > 3 then
    raise exception 'campaign_examples_invalid' using errcode = '22023';
  end if;
  if exists (
    select 1 from pg_catalog.unnest(
      coalesce(p_example_urls, '{}'::text[])
    ) as example(url)
    where not cosign_private.is_optional_http_url(example.url)
  ) then
    raise exception 'campaign_example_url_invalid' using errcode = '22023';
  end if;

  insert into public.campaign_versions (
    campaign_id, version, kind, title, brief, requirements,
    deliverables_summary, rights_summary, account_requirements,
    flat_pay_minor, currency_code, commission_terms, product_terms,
    reimbursement_terms, due_at
  ) values (
    p_campaign_id, p_version, p_kind, nullif(pg_catalog.btrim(p_title), ''),
    p_brief, p_requirements, p_deliverables_summary, p_rights_summary,
    p_account_requirements, p_flat_pay_minor, p_currency_code,
    p_commission_terms, p_product_terms, p_reimbursement_terms, p_due_at
  );
  insert into public.campaign_examples (
    campaign_id, version, position, reference_url, note
  ) select p_campaign_id, p_version, example.ordinality::smallint,
      nullif(pg_catalog.btrim(example.url), ''),
      nullif(pg_catalog.btrim(
        (p_example_notes)[example.ordinality::integer]
      ), '')
    from pg_catalog.unnest(
      coalesce(p_example_urls, '{}'::text[])
    ) with ordinality as example(url, ordinality);
end;
$$;

create function cosign_private.finish_campaign_draft_save(
  p_actor uuid,
  p_request_id uuid,
  p_campaign_id uuid,
  p_version integer,
  p_input jsonb
)
returns integer
language plpgsql
set search_path = ''
as $$
begin
  update public.campaigns set latest_version = p_version
    where id = p_campaign_id and latest_version = p_version - 1;
  if not found then
    raise exception 'campaign_version_conflict' using errcode = 'P0001';
  end if;
  insert into cosign_private.campaign_draft_save_requests (
    actor_user_id, request_id, campaign_id, version, input
  ) values (p_actor, p_request_id, p_campaign_id, p_version, p_input);
  insert into public.audit_events (
    actor_user_id, action, subject_type, subject_id, request_id,
    details
  ) values (
    p_actor, 'campaign_draft_saved', 'campaign', p_campaign_id,
    p_request_id, pg_catalog.jsonb_build_object('version', p_version)
  );
  return p_version;
end;
$$;

-- PostgreSQL's global default grants EXECUTE to PUBLIC for new functions.
-- Schema-level default-privilege revokes cannot cancel that global grant.
revoke execute on function cosign_private.is_optional_http_url(text)
  from public, anon, authenticated;
revoke execute on function cosign_private.begin_campaign_draft_save(
  uuid, integer, uuid, public.cosign_campaign_type, jsonb
) from public, anon, authenticated;
revoke execute on function cosign_private.insert_campaign_draft_common(
  uuid, integer, public.cosign_campaign_type, text, text, text, text,
  text, text, bigint, text, text, text, text, timestamptz, text[], text[]
) from public, anon, authenticated;
revoke execute on function cosign_private.finish_campaign_draft_save(
  uuid, uuid, uuid, integer, jsonb
) from public, anon, authenticated;

-- Every public RPC accepts the same common listing fields. The type-specific
-- fields remain distinct, and each call writes only its matching detail table.
create function public.save_shop_campaign_draft(
  p_campaign_id uuid, p_expected_version integer, p_request_id uuid,
  p_title text default null, p_brief text default null,
  p_requirements text default null, p_deliverables_summary text default null,
  p_rights_summary text default null, p_account_requirements text default null,
  p_flat_pay_minor bigint default null, p_currency_code text default null,
  p_commission_terms text default null, p_product_terms text default null,
  p_reimbursement_terms text default null, p_due_at timestamptz default null,
  p_example_urls text[] default '{}', p_example_notes text[] default '{}',
  p_product_name text default null, p_shop_product_url text default null,
  p_product_video_url text default null, p_product_image_paths text[] default '{}'
)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_input jsonb := pg_catalog.jsonb_build_object(
    'campaign_id', p_campaign_id, 'expected_version', p_expected_version,
    'title', p_title, 'brief', p_brief, 'requirements', p_requirements,
    'deliverables_summary', p_deliverables_summary,
    'rights_summary', p_rights_summary,
    'account_requirements', p_account_requirements,
    'flat_pay_minor', p_flat_pay_minor, 'currency_code', p_currency_code,
    'commission_terms', p_commission_terms, 'product_terms', p_product_terms,
    'reimbursement_terms', p_reimbursement_terms, 'due_at', p_due_at,
    'example_urls', p_example_urls, 'example_notes', p_example_notes,
    'product_name', p_product_name, 'shop_product_url', p_shop_product_url,
    'product_video_url', p_product_video_url,
    'product_image_paths', p_product_image_paths
  );
  v_version integer;
  v_retry boolean;
  v_actor uuid;
begin
  select next_version, is_retry, actor_user_id
    into v_version, v_retry, v_actor
    from cosign_private.begin_campaign_draft_save(
      p_campaign_id, p_expected_version, p_request_id, 'tiktok_shop', v_input
    );
  if v_retry then return v_version; end if;
  if pg_catalog.cardinality(coalesce(p_product_image_paths, '{}'::text[])) > 10
      or exists (
        select 1 from pg_catalog.unnest(
          coalesce(p_product_image_paths, '{}'::text[])
        ) as image(path)
        where image.path is null or pg_catalog.btrim(image.path) = ''
      ) then
    raise exception 'shop_product_images_invalid' using errcode = '22023';
  end if;
  if not cosign_private.is_optional_http_url(p_shop_product_url)
      or not cosign_private.is_optional_http_url(p_product_video_url) then
    raise exception 'shop_product_url_invalid' using errcode = '22023';
  end if;
  perform cosign_private.insert_campaign_draft_common(
    p_campaign_id, v_version, 'tiktok_shop', p_title, p_brief, p_requirements,
    p_deliverables_summary, p_rights_summary, p_account_requirements,
    p_flat_pay_minor, p_currency_code, p_commission_terms, p_product_terms,
    p_reimbursement_terms, p_due_at, p_example_urls, p_example_notes
  );
  insert into public.campaign_shop_details (
    campaign_id, version, product_name, shop_product_url, product_video_url
  ) values (p_campaign_id, v_version, p_product_name,
    p_shop_product_url, p_product_video_url);
  insert into public.campaign_shop_images (
    campaign_id, version, position, storage_path
  ) select p_campaign_id, v_version, image.ordinality::smallint, image.path
    from pg_catalog.unnest(
      coalesce(p_product_image_paths, '{}'::text[])
    ) with ordinality as image(path, ordinality);
  return cosign_private.finish_campaign_draft_save(
    v_actor, p_request_id, p_campaign_id, v_version, v_input
  );
end;
$$;

create function public.save_ugc_campaign_draft(
  p_campaign_id uuid, p_expected_version integer, p_request_id uuid,
  p_title text default null, p_brief text default null,
  p_requirements text default null, p_deliverables_summary text default null,
  p_rights_summary text default null, p_account_requirements text default null,
  p_flat_pay_minor bigint default null, p_currency_code text default null,
  p_commission_terms text default null, p_product_terms text default null,
  p_reimbursement_terms text default null, p_due_at timestamptz default null,
  p_example_urls text[] default '{}', p_example_notes text[] default '{}',
  p_posting_model text default null, p_required_platform text default null,
  p_usage_terms text default null, p_revision_rounds integer default null
)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_input jsonb := pg_catalog.jsonb_build_object(
    'campaign_id', p_campaign_id, 'expected_version', p_expected_version,
    'title', p_title, 'brief', p_brief, 'requirements', p_requirements,
    'deliverables_summary', p_deliverables_summary,
    'rights_summary', p_rights_summary,
    'account_requirements', p_account_requirements,
    'flat_pay_minor', p_flat_pay_minor, 'currency_code', p_currency_code,
    'commission_terms', p_commission_terms, 'product_terms', p_product_terms,
    'reimbursement_terms', p_reimbursement_terms, 'due_at', p_due_at,
    'example_urls', p_example_urls, 'example_notes', p_example_notes,
    'posting_model', p_posting_model, 'required_platform', p_required_platform,
    'usage_terms', p_usage_terms, 'revision_rounds', p_revision_rounds
  );
  v_version integer;
  v_retry boolean;
  v_actor uuid;
begin
  select next_version, is_retry, actor_user_id
    into v_version, v_retry, v_actor
    from cosign_private.begin_campaign_draft_save(
      p_campaign_id, p_expected_version, p_request_id, 'ugc', v_input
    );
  if v_retry then return v_version; end if;
  perform cosign_private.insert_campaign_draft_common(
    p_campaign_id, v_version, 'ugc', p_title, p_brief, p_requirements,
    p_deliverables_summary, p_rights_summary, p_account_requirements,
    p_flat_pay_minor, p_currency_code, p_commission_terms, p_product_terms,
    p_reimbursement_terms, p_due_at, p_example_urls, p_example_notes
  );
  insert into public.campaign_ugc_details (
    campaign_id, version, posting_model, required_platform, usage_terms,
    revision_rounds
  ) values (p_campaign_id, v_version, p_posting_model, p_required_platform,
    p_usage_terms, p_revision_rounds);
  return cosign_private.finish_campaign_draft_save(
    v_actor, p_request_id, p_campaign_id, v_version, v_input
  );
end;
$$;

create function public.save_meta_ads_campaign_draft(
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
  p_ad_budget_currency_code text default null,
  p_usage_terms text default null
)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_input jsonb := pg_catalog.jsonb_build_object(
    'campaign_id', p_campaign_id, 'expected_version', p_expected_version,
    'title', p_title, 'brief', p_brief, 'requirements', p_requirements,
    'deliverables_summary', p_deliverables_summary,
    'rights_summary', p_rights_summary,
    'account_requirements', p_account_requirements,
    'flat_pay_minor', p_flat_pay_minor, 'currency_code', p_currency_code,
    'commission_terms', p_commission_terms, 'product_terms', p_product_terms,
    'reimbursement_terms', p_reimbursement_terms, 'due_at', p_due_at,
    'example_urls', p_example_urls, 'example_notes', p_example_notes,
    'creative_scope', p_creative_scope,
    'planned_ad_budget_minor', p_planned_ad_budget_minor,
    'ad_budget_currency_code', p_ad_budget_currency_code,
    'usage_terms', p_usage_terms
  );
  v_version integer;
  v_retry boolean;
  v_actor uuid;
begin
  select next_version, is_retry, actor_user_id
    into v_version, v_retry, v_actor
    from cosign_private.begin_campaign_draft_save(
      p_campaign_id, p_expected_version, p_request_id, 'meta_ads', v_input
    );
  if v_retry then return v_version; end if;
  perform cosign_private.insert_campaign_draft_common(
    p_campaign_id, v_version, 'meta_ads', p_title, p_brief, p_requirements,
    p_deliverables_summary, p_rights_summary, p_account_requirements,
    p_flat_pay_minor, p_currency_code, p_commission_terms, p_product_terms,
    p_reimbursement_terms, p_due_at, p_example_urls, p_example_notes
  );
  insert into public.campaign_meta_ads_details (
    campaign_id, version, creative_scope, planned_ad_budget_minor,
    ad_budget_currency_code, usage_terms
  ) values (p_campaign_id, v_version, p_creative_scope,
    p_planned_ad_budget_minor, p_ad_budget_currency_code, p_usage_terms);
  return cosign_private.finish_campaign_draft_save(
    v_actor, p_request_id, p_campaign_id, v_version, v_input
  );
end;
$$;

-- Supabase's function default grants can explicitly include anon.
revoke execute on function public.save_shop_campaign_draft(
  uuid, integer, uuid, text, text, text, text, text, text, bigint, text,
  text, text, text, timestamptz, text[], text[], text, text, text, text[]
) from public, anon;
revoke execute on function public.save_ugc_campaign_draft(
  uuid, integer, uuid, text, text, text, text, text, text, bigint, text,
  text, text, text, timestamptz, text[], text[], text, text, text, integer
) from public, anon;
revoke execute on function public.save_meta_ads_campaign_draft(
  uuid, integer, uuid, text, text, text, text, text, text, bigint, text,
  text, text, text, timestamptz, text[], text[], text, bigint, text, text
) from public, anon;
grant execute on function public.save_shop_campaign_draft(
  uuid, integer, uuid, text, text, text, text, text, text, bigint, text,
  text, text, text, timestamptz, text[], text[], text, text, text, text[]
) to authenticated;
grant execute on function public.save_ugc_campaign_draft(
  uuid, integer, uuid, text, text, text, text, text, text, bigint, text,
  text, text, text, timestamptz, text[], text[], text, text, text, integer
) to authenticated;
grant execute on function public.save_meta_ads_campaign_draft(
  uuid, integer, uuid, text, text, text, text, text, text, bigint, text,
  text, text, text, timestamptz, text[], text[], text, bigint, text, text
) to authenticated;
