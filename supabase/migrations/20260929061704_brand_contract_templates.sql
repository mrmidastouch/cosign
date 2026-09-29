-- Brand workspaces may save reusable commercial-term preferences. Applying a
-- template only copies its payment schedule and extra notes into the current
-- private, unsent contract draft; campaign-pinned terms and legal state do not
-- change. Templates contain no Cosign-authored legal clauses and cannot be sent
-- or signed from this feature.
-- Tests: brand_contract_templates.sql covers member authorization, narrow
-- reads, exact retries, optimistic revisions, audit redaction and write denial.

create table public.brand_contract_templates (
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null references public.brand_workspaces (id) on delete cascade,
  created_by_user_id uuid not null references auth.users (id) on delete restrict,
  name text not null check (
    name = pg_catalog.btrim(name)
    and char_length(name) between 1 and 80
  ),
  campaign_kind public.cosign_campaign_type not null,
  payment_schedule text not null check (payment_schedule in (
    'weekly', 'biweekly', 'monthly', 'on_completion'
  )),
  additional_terms text check (additional_terms is null or (
    additional_terms = pg_catalog.btrim(additional_terms)
    and char_length(additional_terms) between 1 and 5000
  )),
  version integer not null default 1 check (version > 0),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create unique index brand_contract_templates_name_idx
  on public.brand_contract_templates (workspace_id, campaign_kind, lower(name));
create index brand_contract_templates_workspace_updated_idx
  on public.brand_contract_templates (workspace_id, updated_at desc, id desc);
alter table public.brand_contract_templates enable row level security;
revoke all on public.brand_contract_templates from public, anon, authenticated;
grant select (
  id, workspace_id, name, campaign_kind, payment_schedule,
  additional_terms, version, created_at, updated_at
) on public.brand_contract_templates to authenticated;
create policy brand_contract_templates_workspace_read
  on public.brand_contract_templates for select to authenticated
  using (exists (
    select 1 from public.brand_memberships membership
    where membership.workspace_id = brand_contract_templates.workspace_id
      and membership.user_id = (select auth.uid())
      and membership.revoked_at is null
  ));

create table cosign_private.brand_contract_template_requests (
  actor_user_id uuid not null references auth.users (id) on delete restrict,
  request_id uuid not null,
  workspace_id uuid not null references public.brand_workspaces (id) on delete cascade,
  target_template_id uuid,
  expected_version integer not null check (expected_version >= 0),
  name text not null,
  campaign_kind public.cosign_campaign_type not null,
  payment_schedule text not null check (payment_schedule in (
    'weekly', 'biweekly', 'monthly', 'on_completion'
  )),
  additional_terms text,
  result_template_id uuid not null,
  result_version integer not null check (result_version > 0),
  result_created_at timestamptz not null,
  result_updated_at timestamptz not null,
  created_at timestamptz not null default now(),
  primary key (actor_user_id, request_id)
);
alter table cosign_private.brand_contract_template_requests enable row level security;
revoke all on cosign_private.brand_contract_template_requests
  from public, anon, authenticated;

create function public.list_brand_contract_templates(
  p_workspace_id uuid,
  p_before_at timestamptz default null,
  p_before_id uuid default null,
  p_limit integer default 20
)
returns table (
  template_id uuid,
  name text,
  campaign_kind public.cosign_campaign_type,
  payment_schedule text,
  additional_terms text,
  version integer,
  created_at timestamptz,
  updated_at timestamptz
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_workspace_id is null or p_limit is null or p_limit < 1 or p_limit > 50
      or ((p_before_at is null) <> (p_before_id is null)) then
    raise exception 'invalid_brand_contract_template_list_request'
      using errcode = '22023';
  end if;
  if not exists (
    select 1 from public.brand_memberships membership
    where membership.workspace_id = p_workspace_id
      and membership.user_id = v_actor
      and membership.revoked_at is null
  ) then
    raise exception 'brand_contract_template_workspace_unavailable'
      using errcode = '42501';
  end if;

  return query
    select template.id, template.name, template.campaign_kind,
      template.payment_schedule, template.additional_terms, template.version,
      template.created_at, template.updated_at
    from public.brand_contract_templates template
    where template.workspace_id = p_workspace_id
      and (p_before_at is null
        or (template.updated_at, template.id) < (p_before_at, p_before_id))
    order by template.updated_at desc, template.id desc
    limit p_limit;
end;
$$;
revoke all on function public.list_brand_contract_templates(uuid, timestamptz, uuid, integer)
  from public, anon;
grant execute on function public.list_brand_contract_templates(uuid, timestamptz, uuid, integer)
  to authenticated;

create function public.save_brand_contract_template(
  p_workspace_id uuid,
  p_template_id uuid,
  p_expected_version integer,
  p_request_id uuid,
  p_name text,
  p_campaign_kind public.cosign_campaign_type,
  p_payment_schedule text,
  p_additional_terms text
)
returns table (
  template_id uuid,
  name text,
  campaign_kind public.cosign_campaign_type,
  payment_schedule text,
  additional_terms text,
  version integer,
  created_at timestamptz,
  updated_at timestamptz
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_name text := pg_catalog.btrim(p_name);
  v_terms text := nullif(pg_catalog.btrim(p_additional_terms), '');
  v_template public.brand_contract_templates%rowtype;
  v_prior cosign_private.brand_contract_template_requests%rowtype;
  v_version integer;
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_workspace_id is null or p_request_id is null
      or p_expected_version is null or p_expected_version < 0
      or ((p_template_id is null) <> (p_expected_version = 0))
      or p_name is null or v_name is null or char_length(v_name) not between 1 and 80
      or p_campaign_kind is null
      or p_payment_schedule is null
      or p_payment_schedule not in ('weekly', 'biweekly', 'monthly', 'on_completion')
      or p_additional_terms is null
      or char_length(coalesce(v_terms, '')) > 5000 then
    raise exception 'invalid_brand_contract_template_request'
      using errcode = '22023';
  end if;

  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(
    v_actor::text || ':' || p_request_id::text, 0
  ));

  -- Workspace membership is checked before exact-retry lookup so that a
  -- revoked member cannot replay a prior request for private template content.
  if not exists (
    select 1 from public.brand_memberships membership
    where membership.workspace_id = p_workspace_id
      and membership.user_id = v_actor
      and membership.revoked_at is null
  ) then
    raise exception 'brand_contract_template_workspace_unavailable'
      using errcode = '42501';
  end if;

  select * into v_prior from cosign_private.brand_contract_template_requests request
    where request.actor_user_id = v_actor and request.request_id = p_request_id;
  if v_prior.request_id is not null then
    if v_prior.workspace_id <> p_workspace_id
        or v_prior.target_template_id is distinct from p_template_id
        or v_prior.expected_version <> p_expected_version
        or v_prior.name <> v_name
        or v_prior.campaign_kind <> p_campaign_kind
        or v_prior.payment_schedule <> p_payment_schedule
        or v_prior.additional_terms is distinct from v_terms then
      raise exception 'brand_contract_template_request_conflict'
        using errcode = '23505';
    end if;
    return query select v_prior.result_template_id, v_prior.name,
      v_prior.campaign_kind, v_prior.payment_schedule,
      v_prior.additional_terms, v_prior.result_version,
      v_prior.result_created_at, v_prior.result_updated_at;
    return;
  end if;

  if p_template_id is null then
    if p_expected_version <> 0 then
      raise exception 'invalid_brand_contract_template_request'
        using errcode = '22023';
    end if;
    insert into public.brand_contract_templates (
      workspace_id, created_by_user_id, name, campaign_kind,
      payment_schedule, additional_terms
    ) values (
      p_workspace_id, v_actor, v_name, p_campaign_kind,
      p_payment_schedule, v_terms
    ) returning * into v_template;
    v_version := 1;
  else
    select * into v_template from public.brand_contract_templates template
      where template.workspace_id = p_workspace_id
        and template.id = p_template_id
      for update;
    if v_template.id is null then
      raise exception 'brand_contract_template_unavailable'
        using errcode = '42501';
    end if;
    if v_template.version <> p_expected_version then
      raise exception 'brand_contract_template_version_changed'
        using errcode = '40001';
    end if;
    update public.brand_contract_templates template set
      name = v_name,
      campaign_kind = p_campaign_kind,
      payment_schedule = p_payment_schedule,
      additional_terms = v_terms,
      version = v_template.version + 1,
      updated_at = now()
      where template.id = v_template.id
      returning * into v_template;
    v_version := v_template.version;
  end if;

  insert into cosign_private.brand_contract_template_requests (
    actor_user_id, request_id, workspace_id, target_template_id,
    expected_version, name, campaign_kind, payment_schedule,
    additional_terms, result_template_id, result_version,
    result_created_at, result_updated_at
  ) values (
    v_actor, p_request_id, p_workspace_id, p_template_id,
    p_expected_version, v_name, p_campaign_kind, p_payment_schedule,
    v_terms, v_template.id, v_version, v_template.created_at,
    v_template.updated_at
  );
  insert into public.audit_events (
    actor_user_id, action, subject_type, subject_id, request_id, details
  ) values (
    v_actor, 'brand_contract_template_saved', 'brand_contract_template',
    v_template.id, p_request_id, pg_catalog.jsonb_build_object(
      'prior_version', p_expected_version,
      'template_version', v_version,
      'campaign_kind', p_campaign_kind,
      'payment_schedule', p_payment_schedule,
      'name_length', char_length(v_name),
      'additional_terms_length', char_length(coalesce(v_terms, ''))
    )
  );

  return query select v_template.id, v_template.name,
    v_template.campaign_kind, v_template.payment_schedule,
    v_template.additional_terms, v_template.version,
    v_template.created_at, v_template.updated_at;
end;
$$;
revoke all on function public.save_brand_contract_template(
  uuid, uuid, integer, uuid, text, public.cosign_campaign_type, text, text
) from public, anon;
grant execute on function public.save_brand_contract_template(
  uuid, uuid, integer, uuid, text, public.cosign_campaign_type, text, text
) to authenticated;

comment on table public.brand_contract_templates is
  'Private reusable Brand term preferences. Applying one copies only its schedule and extra notes into an unsent draft; it cannot replace campaign-pinned terms or initiate signing.';
comment on function public.list_brand_contract_templates(uuid, timestamptz, uuid, integer) is
  'Returns paged, active-member-scoped Brand contract term preferences.';
comment on function public.save_brand_contract_template(
  uuid, uuid, integer, uuid, text, public.cosign_campaign_type, text, text
) is
  'Creates or version-saves a reusable Brand term preference with exact-retry protection and content-free audit; never sends or signs a contract.';
