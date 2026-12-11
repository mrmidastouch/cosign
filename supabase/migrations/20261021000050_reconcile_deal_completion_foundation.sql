-- Restore the contract-completion portion of the existing payment workflow.
-- Some deployed databases have the payment ledger and RPCs but lack the
-- completion request ledger, signed-term parser, and completion transitions.
-- Safe on a complete installation: the table/index are conditional and the
-- functions are replaced with the canonical 20261017000400 definitions.
-- No provider is enabled and no payment is initiated by this migration.

create table if not exists cosign_private.deal_completion_requests (
  actor_user_id uuid not null references auth.users (id) on delete restrict,
  request_id uuid not null,
  operation text not null check (operation in ('mark_complete', 'approve_completion')),
  deal_id uuid not null references public.deals (id) on delete restrict,
  expected_stage public.cosign_deal_stage not null,
  resulting_stage public.cosign_deal_stage not null,
  contract_version integer not null check (contract_version > 0),
  obligation_id uuid references public.deal_payment_obligations (id) on delete restrict,
  payment_blocker text check (payment_blocker is null or payment_blocker in (
    'unsupported_contract_payment_terms'
  )),
  created_at timestamptz not null default now(),
  primary key (actor_user_id, request_id),
  constraint deal_completion_request_outcome_check check (
    (operation = 'mark_complete'
      and expected_stage = 'in_progress'
      and resulting_stage = 'creator_marked_complete'
      and obligation_id is null and payment_blocker is null)
    or (operation = 'approve_completion'
      and expected_stage = 'creator_marked_complete'
      and resulting_stage in ('approved', 'payment_due')
      and ((resulting_stage = 'payment_due' and obligation_id is not null
          and payment_blocker is null)
        or (resulting_stage = 'approved' and obligation_id is null
          and payment_blocker = 'unsupported_contract_payment_terms')))
  )
);
alter table cosign_private.deal_completion_requests enable row level security;
revoke all on cosign_private.deal_completion_requests
  from public, anon, authenticated;
create index if not exists deal_completion_requests_deal_operation_idx
  on cosign_private.deal_completion_requests (deal_id, operation, created_at);

create or replace function cosign_private.resolve_supported_deal_payment_terms(p_terms jsonb)
returns table (
  is_supported boolean,
  amount_minor bigint,
  currency_code text
)
language plpgsql immutable set search_path = ''
as $$
declare
  v_amount bigint;
  v_currency text;
begin
  if jsonb_typeof(p_terms) is distinct from 'object'
      or coalesce(p_terms #>> '{draft_terms,payment_schedule}', '') <> 'on_completion'
      or nullif(pg_catalog.btrim(coalesce(p_terms ->> 'commission_terms', '')), '') is not null
      or jsonb_typeof(p_terms -> 'flat_pay_minor') is distinct from 'number'
      or coalesce(p_terms ->> 'flat_pay_minor', '') !~ '^[0-9]{1,16}$'
      or coalesce(p_terms ->> 'currency_code', '') !~ '^[A-Z]{3}$' then
    return query select false, null::bigint, null::text;
    return;
  end if;

  v_amount := (p_terms ->> 'flat_pay_minor')::bigint;
  v_currency := p_terms ->> 'currency_code';
  if v_amount <= 0 or v_amount > 9007199254740991 then
    return query select false, null::bigint, null::text;
    return;
  end if;
  return query select true, v_amount, v_currency;
end;
$$;
revoke all on function cosign_private.resolve_supported_deal_payment_terms(jsonb)
  from public, anon, authenticated;

create or replace function public.mark_deal_completion(
  p_deal_id uuid,
  p_expected_stage public.cosign_deal_stage,
  p_request_id uuid
)
returns table (
  deal_id uuid,
  resulting_stage public.cosign_deal_stage,
  current_stage public.cosign_deal_stage,
  contract_version integer
)
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_deal public.deals%rowtype;
  v_contract public.contract_versions%rowtype;
  v_prior cosign_private.deal_completion_requests%rowtype;
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_deal_id is null or p_request_id is null
      or p_expected_stage is distinct from 'in_progress'::public.cosign_deal_stage then
    raise exception 'invalid_deal_completion_request' using errcode = '22023';
  end if;
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(
    v_actor::text || ':' || p_request_id::text, 0
  ));
  select deal.* into v_deal from public.deals deal
    where deal.id = p_deal_id and deal.creator_user_id = v_actor
    for update of deal;
  if v_deal.id is null then
    raise exception 'deal_completion_unavailable' using errcode = '42501';
  end if;
  select * into v_prior from cosign_private.deal_completion_requests request
    where request.actor_user_id = v_actor and request.request_id = p_request_id;
  if v_prior.request_id is not null then
    if v_prior.operation <> 'mark_complete'
        or v_prior.deal_id <> p_deal_id
        or v_prior.expected_stage <> p_expected_stage then
      raise exception 'deal_completion_request_conflict' using errcode = '23505';
    end if;
    return query select v_deal.id, v_prior.resulting_stage,
      v_deal.stage, v_prior.contract_version;
    return;
  end if;
  if v_deal.stage <> p_expected_stage then
    raise exception 'deal_completion_stage_changed' using errcode = '40001';
  end if;
  select * into v_contract from public.contract_versions contract
    where contract.deal_id = v_deal.id
      and contract.version = v_deal.current_contract_version
    for update;
  if v_contract.deal_id is null
      or v_contract.state <> 'signed'::public.cosign_contract_state
      or v_contract.signed_at is null
      or v_contract.legal_template_version is null then
    raise exception 'deal_completion_signed_contract_required'
      using errcode = '55000';
  end if;
  if exists (
    select 1 from public.deal_deliverables item
    where item.deal_id = v_deal.id and item.state <> 'approved'
  ) then
    raise exception 'deal_completion_deliverables_not_approved'
      using errcode = '55000';
  end if;

  update public.deals deal set stage = 'creator_marked_complete'
    where deal.id = v_deal.id;
  insert into cosign_private.deal_completion_requests (
    actor_user_id, request_id, operation, deal_id, expected_stage,
    resulting_stage, contract_version
  ) values (
    v_actor, p_request_id, 'mark_complete', v_deal.id, p_expected_stage,
    'creator_marked_complete', v_contract.version
  );
  insert into public.audit_events (
    actor_user_id, action, subject_type, subject_id, request_id, details
  ) values (
    v_actor, 'deal_completion_marked', 'deal', v_deal.id, p_request_id,
    pg_catalog.jsonb_build_object('contract_version', v_contract.version,
      'prior_stage', v_deal.stage, 'resulting_stage', 'creator_marked_complete')
  );
  return query select v_deal.id,
    'creator_marked_complete'::public.cosign_deal_stage,
    'creator_marked_complete'::public.cosign_deal_stage,
    v_contract.version;
end;
$$;
revoke all on function public.mark_deal_completion(
  uuid, public.cosign_deal_stage, uuid
) from public, anon;
grant execute on function public.mark_deal_completion(
  uuid, public.cosign_deal_stage, uuid
) to authenticated;

create or replace function public.approve_deal_completion(
  p_deal_id uuid,
  p_expected_stage public.cosign_deal_stage,
  p_request_id uuid
)
returns table (
  deal_id uuid,
  resulting_stage public.cosign_deal_stage,
  current_stage public.cosign_deal_stage,
  contract_version integer,
  obligation_id uuid,
  payment_blocker text
)
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_deal public.deals%rowtype;
  v_contract public.contract_versions%rowtype;
  v_prior cosign_private.deal_completion_requests%rowtype;
  v_payment_terms record;
  v_payment record;
  v_resulting_stage public.cosign_deal_stage;
  v_obligation_id uuid;
  v_payment_blocker text;
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_deal_id is null or p_request_id is null
      or p_expected_stage is distinct from
        'creator_marked_complete'::public.cosign_deal_stage then
    raise exception 'invalid_deal_completion_request' using errcode = '22023';
  end if;
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(
    v_actor::text || ':' || p_request_id::text, 0
  ));
  select deal.* into v_deal from public.deals deal
    where deal.id = p_deal_id and exists (
      select 1 from public.brand_memberships membership
      where membership.workspace_id = deal.brand_workspace_id
        and membership.user_id = v_actor and membership.revoked_at is null
    ) for update of deal;
  if v_deal.id is null then
    raise exception 'deal_completion_unavailable' using errcode = '42501';
  end if;
  select * into v_prior from cosign_private.deal_completion_requests request
    where request.actor_user_id = v_actor and request.request_id = p_request_id;
  if v_prior.request_id is not null then
    if v_prior.operation <> 'approve_completion'
        or v_prior.deal_id <> p_deal_id
        or v_prior.expected_stage <> p_expected_stage then
      raise exception 'deal_completion_request_conflict' using errcode = '23505';
    end if;
    return query select v_deal.id, v_prior.resulting_stage, v_deal.stage,
      v_prior.contract_version, v_prior.obligation_id, v_prior.payment_blocker;
    return;
  end if;
  if v_deal.stage <> p_expected_stage then
    raise exception 'deal_completion_stage_changed' using errcode = '40001';
  end if;
  if not exists (
    select 1 from cosign_private.deal_completion_requests request
    where request.deal_id = v_deal.id and request.operation = 'mark_complete'
      and request.resulting_stage = 'creator_marked_complete'
  ) then
    raise exception 'deal_completion_creator_confirmation_required'
      using errcode = '55000';
  end if;
  select * into v_contract from public.contract_versions contract
    where contract.deal_id = v_deal.id
      and contract.version = v_deal.current_contract_version
    for update;
  if v_contract.deal_id is null
      or v_contract.state <> 'signed'::public.cosign_contract_state
      or v_contract.signed_at is null
      or v_contract.legal_template_version is null then
    raise exception 'deal_completion_signed_contract_required'
      using errcode = '55000';
  end if;
  if exists (
    select 1 from public.deal_deliverables item
    where item.deal_id = v_deal.id and item.state <> 'approved'
  ) then
    raise exception 'deal_completion_deliverables_not_approved'
      using errcode = '55000';
  end if;

  select terms.is_supported, terms.amount_minor, terms.currency_code
    into v_payment_terms
    from cosign_private.resolve_supported_deal_payment_terms(
      v_contract.commercial_terms
    ) terms;
  if coalesce(v_payment_terms.is_supported, false) then
    v_resulting_stage := 'payment_due'::public.cosign_deal_stage;
    update public.deals deal set stage = v_resulting_stage
      where deal.id = v_deal.id;
    select * into v_payment from public.create_deal_payment_obligation(
      v_deal.id, v_contract.version, p_request_id
    );
    if v_payment.obligation_id is null
        or v_payment.deal_id <> v_deal.id
        or v_payment.contract_version <> v_contract.version
        or v_payment.amount_minor <> v_payment_terms.amount_minor
        or v_payment.currency_code <> v_payment_terms.currency_code then
      raise exception 'deal_payment_obligation_not_confirmed'
        using errcode = '55000';
    end if;
    v_obligation_id := v_payment.obligation_id;
  else
    v_resulting_stage := 'approved'::public.cosign_deal_stage;
    v_payment_blocker := 'unsupported_contract_payment_terms';
    update public.deals deal set stage = v_resulting_stage
      where deal.id = v_deal.id;
  end if;

  insert into cosign_private.deal_completion_requests (
    actor_user_id, request_id, operation, deal_id, expected_stage,
    resulting_stage, contract_version, obligation_id, payment_blocker
  ) values (
    v_actor, p_request_id, 'approve_completion', v_deal.id, p_expected_stage,
    v_resulting_stage, v_contract.version, v_obligation_id, v_payment_blocker
  );
  insert into public.audit_events (
    actor_user_id, action, subject_type, subject_id, request_id, details
  ) values (
    v_actor, 'deal_completion_approved', 'deal', v_deal.id, p_request_id,
    pg_catalog.jsonb_build_object('contract_version', v_contract.version,
      'resulting_stage', v_resulting_stage,
      'obligation_id', v_obligation_id,
      'payment_blocker', v_payment_blocker)
  );
  return query select v_deal.id, v_resulting_stage, v_resulting_stage,
    v_contract.version, v_obligation_id, v_payment_blocker;
end;
$$;
revoke all on function public.approve_deal_completion(
  uuid, public.cosign_deal_stage, uuid
) from public, anon;
grant execute on function public.approve_deal_completion(
  uuid, public.cosign_deal_stage, uuid
) to authenticated;
