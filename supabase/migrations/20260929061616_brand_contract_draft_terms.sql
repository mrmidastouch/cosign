-- Brand workspaces may prepare private terms on an unsent contract draft.
-- Each save appends an immutable draft_generated contract version and updates
-- only the deal's current-version pointer. No template, send, signature,
-- Creator visibility, payout, or legal state transition is introduced here.
-- Amount and campaign snapshots remain pinned to the accepted campaign.
-- Tests: brand_contract_draft_terms.sql covers member authorization, narrow
-- reads, exact retries, stale versions, immutable history, and direct-write denial.

create table cosign_private.brand_contract_draft_requests (
  actor_user_id uuid not null references auth.users (id) on delete restrict,
  request_id uuid not null,
  deal_id uuid not null references public.deals (id) on delete restrict,
  expected_version integer not null check (expected_version > 0),
  payment_schedule text not null check (payment_schedule in (
    'weekly', 'biweekly', 'monthly', 'on_completion'
  )),
  additional_terms text check (additional_terms is null or (
    additional_terms = pg_catalog.btrim(additional_terms)
    and char_length(additional_terms) between 1 and 5000
  )),
  resulting_version integer not null check (resulting_version > expected_version),
  created_at timestamptz not null default now(),
  primary key (actor_user_id, request_id)
);
alter table cosign_private.brand_contract_draft_requests enable row level security;
revoke all on cosign_private.brand_contract_draft_requests
  from public, anon, authenticated;

create function public.list_brand_contract_cards(
  p_workspace_id uuid,
  p_before_at timestamptz default null,
  p_before_id uuid default null,
  p_limit integer default 20
)
returns table (
  deal_id uuid,
  creator_profile_id uuid,
  creator_handle text,
  creator_display_name text,
  campaign_kind public.cosign_campaign_type,
  campaign_title text,
  flat_pay_minor bigint,
  currency_code text,
  commission_terms text,
  deliverables_summary text,
  due_at timestamptz,
  deal_stage public.cosign_deal_stage,
  contract_version integer,
  contract_state public.cosign_contract_state,
  payment_schedule text,
  additional_terms text,
  accepted_at timestamptz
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
    raise exception 'invalid_brand_contract_list_request'
      using errcode = '22023';
  end if;
  if not exists (
    select 1 from public.brand_memberships membership
    where membership.workspace_id = p_workspace_id
      and membership.user_id = v_actor
      and membership.revoked_at is null
  ) then
    raise exception 'brand_contract_workspace_unavailable'
      using errcode = '42501';
  end if;

  return query
    select deal.id, deal.creator_profile_id, profile.handle,
      profile.display_name, campaign_version.kind,
      contract.commercial_terms ->> 'title',
      nullif(contract.commercial_terms ->> 'flat_pay_minor', '')::bigint,
      contract.commercial_terms ->> 'currency_code',
      contract.commercial_terms ->> 'commission_terms',
      contract.commercial_terms ->> 'deliverables_summary',
      nullif(contract.commercial_terms ->> 'due_at', '')::timestamptz,
      deal.stage, contract.version, contract.state,
      contract.commercial_terms #>> '{draft_terms,payment_schedule}',
      contract.commercial_terms #>> '{draft_terms,additional_terms}',
      deal.accepted_at
    from public.deals deal
    join public.contract_versions contract
      on contract.deal_id = deal.id
        and contract.version = deal.current_contract_version
    join public.campaign_versions campaign_version
      on campaign_version.campaign_id = deal.campaign_id
        and campaign_version.version = deal.campaign_version
    join public.profiles profile on profile.id = deal.creator_profile_id
    where deal.brand_workspace_id = p_workspace_id
      and (p_before_at is null
        or (deal.accepted_at, deal.id) < (p_before_at, p_before_id))
    order by deal.accepted_at desc, deal.id desc
    limit p_limit;
end;
$$;
revoke all on function public.list_brand_contract_cards(uuid, timestamptz, uuid, integer)
  from public, anon;
grant execute on function public.list_brand_contract_cards(uuid, timestamptz, uuid, integer)
  to authenticated;

create function public.save_brand_contract_draft_terms(
  p_deal_id uuid,
  p_expected_version integer,
  p_request_id uuid,
  p_payment_schedule text,
  p_additional_terms text
)
returns table (
  deal_id uuid,
  contract_version integer,
  contract_state public.cosign_contract_state,
  payment_schedule text,
  additional_terms text
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_deal public.deals%rowtype;
  v_current public.contract_versions%rowtype;
  v_prior cosign_private.brand_contract_draft_requests%rowtype;
  v_result public.contract_versions%rowtype;
  v_schedule text := p_payment_schedule;
  v_additional_terms text := nullif(pg_catalog.btrim(p_additional_terms), '');
  v_next_version integer;
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_deal_id is null or p_expected_version is null
      or p_expected_version < 1 or p_request_id is null
      or v_schedule is null
      or v_schedule not in ('weekly', 'biweekly', 'monthly', 'on_completion')
      or p_additional_terms is null
      or char_length(coalesce(v_additional_terms, '')) > 5000 then
    raise exception 'invalid_brand_contract_draft_request'
      using errcode = '22023';
  end if;

  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(
    v_actor::text || ':' || p_request_id::text, 0
  ));

  -- Membership is checked before prior-request lookup, so revocation takes
  -- effect immediately even for an idempotent retry.
  select deal.* into v_deal from public.deals deal
    where deal.id = p_deal_id and exists (
      select 1 from public.brand_memberships membership
      where membership.workspace_id = deal.brand_workspace_id
        and membership.user_id = v_actor
        and membership.revoked_at is null
    )
    for update of deal;
  if v_deal.id is null then
    raise exception 'brand_contract_unavailable' using errcode = '42501';
  end if;

  select * into v_prior from cosign_private.brand_contract_draft_requests request
    where request.actor_user_id = v_actor
      and request.request_id = p_request_id;
  if v_prior.request_id is not null then
    if v_prior.deal_id <> p_deal_id
        or v_prior.expected_version <> p_expected_version
        or v_prior.payment_schedule <> v_schedule
        or v_prior.additional_terms is distinct from v_additional_terms then
      raise exception 'brand_contract_draft_request_conflict'
        using errcode = '23505';
    end if;
    select * into v_result from public.contract_versions contract
      where contract.deal_id = p_deal_id
        and contract.version = v_prior.resulting_version;
    if v_result.deal_id is null then
      raise exception 'brand_contract_draft_version_unavailable'
        using errcode = '55000';
    end if;
    return query select p_deal_id, v_result.version, v_result.state,
      v_prior.payment_schedule, v_prior.additional_terms;
    return;
  end if;

  if v_deal.stage not in (
      'accepted_or_outreach'::public.cosign_deal_stage,
      'contract_pending'::public.cosign_deal_stage
    ) then
    raise exception 'brand_contract_draft_not_editable'
      using errcode = '55000';
  end if;
  select * into v_current from public.contract_versions contract
    where contract.deal_id = v_deal.id
      and contract.version = v_deal.current_contract_version
    for update;
  if v_current.deal_id is null
      or v_current.state <> 'draft_generated'::public.cosign_contract_state
      or v_current.legal_template_version is not null
      or v_current.sent_at is not null or v_current.signed_at is not null then
    raise exception 'brand_contract_draft_not_editable'
      using errcode = '55000';
  end if;
  if p_expected_version <> v_current.version then
    raise exception 'brand_contract_draft_version_changed'
      using errcode = '40001';
  end if;

  v_next_version := v_current.version + 1;
  insert into public.contract_versions (
    deal_id, version, state, commercial_terms, legal_template_version,
    created_by_user_id
  ) values (
    v_deal.id, v_next_version, 'draft_generated',
    v_current.commercial_terms || pg_catalog.jsonb_build_object(
      'draft_terms', pg_catalog.jsonb_build_object(
        'payment_schedule', v_schedule,
        'additional_terms', v_additional_terms
      )
    ), null, v_actor
  );
  update public.deals set current_contract_version = v_next_version
    where id = v_deal.id;
  insert into cosign_private.brand_contract_draft_requests (
    actor_user_id, request_id, deal_id, expected_version, payment_schedule,
    additional_terms, resulting_version
  ) values (
    v_actor, p_request_id, v_deal.id, v_current.version, v_schedule,
    v_additional_terms, v_next_version
  );
  insert into public.audit_events (
    actor_user_id, action, subject_type, subject_id, request_id, details
  ) values (
    v_actor, 'brand_contract_draft_terms_saved', 'deal', v_deal.id,
    p_request_id, pg_catalog.jsonb_build_object(
      'prior_version', v_current.version,
      'contract_version', v_next_version,
      'payment_schedule', v_schedule,
      'additional_terms_length', char_length(coalesce(v_additional_terms, ''))
    )
  );

  return query select v_deal.id, v_next_version,
    'draft_generated'::public.cosign_contract_state,
    v_schedule, v_additional_terms;
end;
$$;
revoke all on function public.save_brand_contract_draft_terms(
  uuid, integer, uuid, text, text
) from public, anon;
grant execute on function public.save_brand_contract_draft_terms(
  uuid, integer, uuid, text, text
) to authenticated;

comment on function public.list_brand_contract_cards(uuid, timestamptz, uuid, integer) is
  'Returns narrow, workspace-checked Brand deal and unsent draft fields; never returns raw commercial_terms.';
comment on function public.save_brand_contract_draft_terms(
  uuid, integer, uuid, text, text
) is
  'Appends a private, immutable unsent draft version with pinned campaign amount; does not send, sign, or alter payment state.';
