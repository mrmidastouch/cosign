-- Record a contract-derived payment obligation and an append-only evidence
-- ledger. This migration does not create a wallet, reserve funds, initiate a
-- transfer, or implement withdrawals. Brand submission/cancellation values are
-- self-reports; only a separately verified service-role provider event changes
-- the funding state. No provider adapter is enabled by this migration.
--
-- Payments are intentionally one flat obligation per deal. Installments,
-- commission schedules, deductions, disputes, and withdrawal policy need an
-- approved contract/provider model before they can be represented here.

create table public.deal_payment_obligations (
  id uuid primary key default gen_random_uuid(),
  deal_id uuid not null unique references public.deals (id) on delete restrict,
  contract_version integer not null,
  amount_minor bigint not null check (
    amount_minor > 0 and amount_minor <= 9007199254740991
  ),
  currency_code text not null check (currency_code ~ '^[A-Z]{3}$'),
  funding_status text not null default 'not_received'
    check (funding_status in ('not_received', 'received', 'cleared', 'returned')),
  submission_status text not null default 'not_reported'
    check (submission_status in (
      'not_reported', 'brand_reported_sent', 'brand_reported_cancelled'
    )),
  version integer not null default 1 check (version > 0),
  created_by_user_id uuid not null references auth.users (id) on delete restrict,
  brand_submitted_at timestamptz,
  brand_submission_cancelled_at timestamptz,
  processor_funds_received_at timestamptz,
  processor_funds_cleared_at timestamptz,
  processor_funds_returned_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  foreign key (deal_id, contract_version)
    references public.contract_versions (deal_id, version) on delete restrict,
  constraint deal_payment_contract_terms_check check (
    (submission_status = 'not_reported'
      and brand_submitted_at is null
      and brand_submission_cancelled_at is null)
    or (submission_status = 'brand_reported_sent'
      and brand_submitted_at is not null
      and brand_submission_cancelled_at is null)
    or (submission_status = 'brand_reported_cancelled'
      and brand_submitted_at is not null
      and brand_submission_cancelled_at is not null
      and brand_submission_cancelled_at >= brand_submitted_at)
  ),
  constraint deal_payment_funding_evidence_check check (
    (funding_status = 'not_received'
      and processor_funds_received_at is null
      and processor_funds_cleared_at is null
      and processor_funds_returned_at is null)
    or (funding_status = 'received'
      and processor_funds_received_at is not null
      and processor_funds_cleared_at is null
      and processor_funds_returned_at is null)
    or (funding_status = 'cleared'
      and processor_funds_received_at is not null
      and processor_funds_cleared_at is not null
      and processor_funds_cleared_at >= processor_funds_received_at
      and processor_funds_returned_at is null)
    or (funding_status = 'returned'
      and processor_funds_returned_at is not null
      and processor_funds_returned_at >= coalesce(
        processor_funds_received_at, brand_submitted_at
      )
      and processor_funds_cleared_at is null)
  )
);
create index deal_payment_obligations_creator_idx
  on public.deal_payment_obligations (deal_id, created_at desc);
alter table public.deal_payment_obligations enable row level security;
revoke all on public.deal_payment_obligations from public, anon, authenticated;
grant select (
  id, deal_id, contract_version, amount_minor, currency_code,
  funding_status, submission_status, version, brand_submitted_at,
  brand_submission_cancelled_at, processor_funds_received_at,
  processor_funds_cleared_at, processor_funds_returned_at, created_at, updated_at
) on public.deal_payment_obligations to authenticated;
create policy deal_payment_obligations_party_read
  on public.deal_payment_obligations for select to authenticated
  using (exists (
    select 1 from public.deals deal
      where deal.id = deal_payment_obligations.deal_id
        and (deal.creator_user_id = (select auth.uid()) or exists (
          select 1 from public.brand_memberships membership
            where membership.workspace_id = deal.brand_workspace_id
              and membership.user_id = (select auth.uid())
              and membership.revoked_at is null
        ))
  ));
create trigger deal_payment_obligations_updated_at
  before update on public.deal_payment_obligations
  for each row execute function cosign_private.set_updated_at();

create function cosign_private.guard_signed_payment_contract_terms()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if old.state in (
        'signed'::public.cosign_contract_state,
        'completed_archive'::public.cosign_contract_state
      )
      and (new.commercial_terms is distinct from old.commercial_terms
        or new.signed_at is distinct from old.signed_at
        or new.sent_at is distinct from old.sent_at
        or new.legal_template_version is distinct from old.legal_template_version
        or (old.state = 'signed'::public.cosign_contract_state
          and new.state not in (
            'signed'::public.cosign_contract_state,
            'completed_archive'::public.cosign_contract_state
          ))
        or (old.state = 'completed_archive'::public.cosign_contract_state
          and new.state <> 'completed_archive'::public.cosign_contract_state)) then
    raise exception 'signed_contract_terms_are_immutable'
      using errcode = '55000';
  end if;
  return new;
end;
$$;
revoke all on function cosign_private.guard_signed_payment_contract_terms()
  from public, anon, authenticated;
create trigger contract_versions_signed_terms_guard
  before update on public.contract_versions
  for each row execute function cosign_private.guard_signed_payment_contract_terms();

create table cosign_private.deal_payment_provider_adapters (
  provider_code text primary key check (
    provider_code = pg_catalog.lower(provider_code)
    and provider_code ~ '^[a-z][a-z0-9_]{0,39}$'
  ),
  verified_events_enabled boolean not null default false,
  configured_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
alter table cosign_private.deal_payment_provider_adapters enable row level security;
revoke all on cosign_private.deal_payment_provider_adapters
  from public, anon, authenticated;
grant usage on schema cosign_private to service_role;
-- Deliberately no enabled provider row is inserted. A provider adapter and
-- verified webhook must exist before settlement events can be recorded.

create table cosign_private.deal_payment_events (
  event_id bigint generated always as identity primary key,
  obligation_id uuid not null
    references public.deal_payment_obligations (id) on delete restrict,
  event_type text not null check (event_type in (
    'obligation_created', 'brand_submission_reported',
    'brand_submission_cancellation_reported', 'funds_received',
    'funds_cleared', 'funding_returned_to_brand'
  )),
  actor_user_id uuid references auth.users (id) on delete set null,
  request_id uuid,
  provider_code text,
  provider_event_id text,
  amount_minor bigint,
  currency_code text,
  payload_sha256 text,
  occurred_at timestamptz not null,
  recorded_at timestamptz not null default now(),
  constraint deal_payment_event_actor_source_check check (
    (event_type in (
      'obligation_created', 'brand_submission_reported',
      'brand_submission_cancellation_reported'
    ) and actor_user_id is not null and request_id is not null
      and provider_code is null and provider_event_id is null
      and amount_minor is null and currency_code is null
      and payload_sha256 is null)
    or (event_type in (
      'funds_received', 'funds_cleared', 'funding_returned_to_brand'
    ) and actor_user_id is null and request_id is null
      and provider_code is not null and provider_event_id is not null
      and amount_minor is not null and currency_code is not null
      and amount_minor > 0 and amount_minor <= 9007199254740991
      and currency_code ~ '^[A-Z]{3}$'
      and payload_sha256 is not null
      and payload_sha256 ~ '^[0-9a-f]{64}$')
  ),
  unique (provider_code, provider_event_id)
);
create unique index deal_payment_event_request_key
  on cosign_private.deal_payment_events (actor_user_id, request_id)
  where request_id is not null;
create index deal_payment_events_obligation_idx
  on cosign_private.deal_payment_events (obligation_id, event_id);
alter table cosign_private.deal_payment_events enable row level security;
revoke all on cosign_private.deal_payment_events from public, anon, authenticated;

create table cosign_private.deal_payment_requests (
  actor_user_id uuid not null references auth.users (id) on delete restrict,
  request_id uuid not null,
  operation text not null check (operation in (
    'create_obligation', 'report_submission', 'cancel_submission_report'
  )),
  deal_id uuid not null references public.deals (id) on delete restrict,
  expected_version integer not null check (expected_version >= 0),
  obligation_id uuid not null
    references public.deal_payment_obligations (id) on delete restrict,
  resulting_version integer not null check (resulting_version > 0),
  created_at timestamptz not null default now(),
  primary key (actor_user_id, request_id)
);
alter table cosign_private.deal_payment_requests enable row level security;
revoke all on cosign_private.deal_payment_requests from public, anon, authenticated;

create table cosign_private.deal_completion_requests (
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
create index deal_completion_requests_deal_operation_idx
  on cosign_private.deal_completion_requests (deal_id, operation, created_at);

create function cosign_private.guard_deal_payment_obligation_update()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if tg_op = 'DELETE' then
    raise exception 'deal_payment_history_is_immutable' using errcode = '55000';
  end if;
  if new.id <> old.id or new.deal_id <> old.deal_id
      or new.contract_version <> old.contract_version
      or new.amount_minor <> old.amount_minor
      or new.currency_code <> old.currency_code
      or new.created_by_user_id <> old.created_by_user_id
      or new.created_at <> old.created_at
      or new.version <> old.version + 1 then
    raise exception 'deal_payment_obligation_is_immutable'
      using errcode = '55000';
  end if;

  if new.submission_status = old.submission_status then
    if new.brand_submitted_at is distinct from old.brand_submitted_at
        or new.brand_submission_cancelled_at is distinct from
          old.brand_submission_cancelled_at then
      raise exception 'deal_payment_submission_history_is_immutable'
        using errcode = '55000';
    end if;
  elsif old.submission_status = 'not_reported'
      and new.submission_status = 'brand_reported_sent' then
    if old.brand_submitted_at is not null
        or new.brand_submitted_at is null
        or new.brand_submission_cancelled_at is not null then
      raise exception 'invalid_deal_payment_submission_transition'
        using errcode = '55000';
    end if;
  elsif old.submission_status = 'brand_reported_sent'
      and new.submission_status = 'brand_reported_cancelled' then
    if new.brand_submitted_at is distinct from old.brand_submitted_at
        or old.brand_submission_cancelled_at is not null
        or new.brand_submission_cancelled_at is null then
      raise exception 'invalid_deal_payment_submission_transition'
        using errcode = '55000';
    end if;
  else
    raise exception 'invalid_deal_payment_submission_transition'
      using errcode = '55000';
  end if;

  if new.funding_status = old.funding_status then
    if new.processor_funds_received_at is distinct from old.processor_funds_received_at
        or new.processor_funds_cleared_at is distinct from old.processor_funds_cleared_at
        or new.processor_funds_returned_at is distinct from old.processor_funds_returned_at then
      raise exception 'deal_payment_funding_evidence_is_immutable'
        using errcode = '55000';
    end if;
  elsif old.funding_status = 'not_received'
      and new.funding_status = 'received' then
    if old.processor_funds_received_at is not null
        or new.processor_funds_received_at is null
        or new.processor_funds_cleared_at is not null
        or new.processor_funds_returned_at is not null then
      raise exception 'invalid_deal_payment_funding_transition'
        using errcode = '55000';
    end if;
  elsif old.funding_status = 'received'
      and new.funding_status = 'cleared' then
    if new.processor_funds_received_at is distinct from old.processor_funds_received_at
        or old.processor_funds_cleared_at is not null
        or new.processor_funds_cleared_at is null
        or new.processor_funds_returned_at is not null then
      raise exception 'invalid_deal_payment_funding_transition'
        using errcode = '55000';
    end if;
  elsif (old.funding_status = 'not_received'
        and new.funding_status = 'returned')
      or (old.funding_status = 'received'
        and new.funding_status = 'returned') then
    if new.processor_funds_received_at is distinct from old.processor_funds_received_at
        or new.processor_funds_cleared_at is not null
        or old.processor_funds_returned_at is not null
        or new.processor_funds_returned_at is null then
      raise exception 'invalid_deal_payment_funding_transition'
        using errcode = '55000';
    end if;
  else
    raise exception 'invalid_deal_payment_funding_transition'
      using errcode = '55000';
  end if;
  return new;
end;
$$;
revoke all on function cosign_private.guard_deal_payment_obligation_update()
  from public, anon, authenticated;
create trigger deal_payment_obligations_guard
  before update or delete on public.deal_payment_obligations
  for each row execute function cosign_private.guard_deal_payment_obligation_update();

create function cosign_private.reject_deal_payment_event_mutation()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  raise exception 'deal_payment_history_is_immutable' using errcode = '55000';
end;
$$;
revoke all on function cosign_private.reject_deal_payment_event_mutation()
  from public, anon, authenticated;
create trigger deal_payment_events_immutable
  before update or delete on cosign_private.deal_payment_events
  for each row execute function cosign_private.reject_deal_payment_event_mutation();

create function cosign_private.resolve_supported_deal_payment_terms(p_terms jsonb)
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

create function public.get_deal_payment_preflight(p_deal_id uuid)
returns table (
  deal_id uuid,
  contract_version integer,
  amount_minor bigint,
  currency_code text,
  obligation_id uuid,
  funding_status text,
  submission_status text,
  payment_version integer,
  can_create_obligation boolean,
  reason_code text
)
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_deal public.deals%rowtype;
  v_contract public.contract_versions%rowtype;
  v_obligation public.deal_payment_obligations%rowtype;
  v_is_brand boolean;
  v_amount bigint;
  v_currency text;
  v_terms_supported boolean;
  v_can_create boolean := false;
  v_reason text;
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_deal_id is null then
    raise exception 'invalid_deal_payment_query' using errcode = '22023';
  end if;
  select deal.* into v_deal from public.deals deal
    where deal.id = p_deal_id and (
      deal.creator_user_id = v_actor or exists (
        select 1 from public.brand_memberships membership
        where membership.workspace_id = deal.brand_workspace_id
          and membership.user_id = v_actor and membership.revoked_at is null
      )
    );
  if v_deal.id is null then
    raise exception 'deal_payment_unavailable' using errcode = '42501';
  end if;
  v_is_brand := exists (
    select 1 from public.brand_memberships membership
    where membership.workspace_id = v_deal.brand_workspace_id
      and membership.user_id = v_actor and membership.revoked_at is null
  );
  select * into v_obligation from public.deal_payment_obligations obligation
    where obligation.deal_id = p_deal_id;
  if v_obligation.id is not null then
    return query select v_deal.id, v_obligation.contract_version,
      v_obligation.amount_minor, v_obligation.currency_code,
      v_obligation.id, v_obligation.funding_status,
      v_obligation.submission_status, v_obligation.version, false,
      case when v_obligation.funding_status = 'not_received'
        then 'obligation_exists' else null end;
    return;
  end if;

  select * into v_contract from public.contract_versions contract
    where contract.deal_id = v_deal.id
      and contract.version = v_deal.current_contract_version;
  if v_contract.deal_id is null
      or v_contract.state <> 'signed'::public.cosign_contract_state
      or v_contract.signed_at is null
      or v_contract.legal_template_version is null then
    v_reason := 'signed_contract_required';
  else
    select terms.is_supported, terms.amount_minor, terms.currency_code
      into v_terms_supported, v_amount, v_currency
      from cosign_private.resolve_supported_deal_payment_terms(
        v_contract.commercial_terms
      ) terms;
  end if;
  if v_reason is null and not coalesce(v_terms_supported, false) then
    v_reason := 'unsupported_contract_payment_terms';
  elsif v_reason is null and v_deal.stage <> 'payment_due'::public.cosign_deal_stage then
    v_reason := 'deal_not_payment_due';
  elsif v_reason is null and not v_is_brand then
    v_reason := 'brand_action_required';
  elsif v_reason is null then
    v_can_create := true;
  end if;
  return query select v_deal.id, v_contract.version,
    case when v_contract.state = 'signed'::public.cosign_contract_state
      and v_contract.signed_at is not null
      and v_contract.legal_template_version is not null then v_amount else null end,
    case when v_contract.state = 'signed'::public.cosign_contract_state
      and v_contract.signed_at is not null
      and v_contract.legal_template_version is not null then v_currency else null end,
    null::uuid, null::text, null::text, null::integer, v_can_create, v_reason;
end;
$$;
revoke all on function public.get_deal_payment_preflight(uuid)
  from public, anon;
grant execute on function public.get_deal_payment_preflight(uuid)
  to authenticated;

create function public.create_deal_payment_obligation(
  p_deal_id uuid,
  p_expected_contract_version integer,
  p_request_id uuid
)
returns table (
  obligation_id uuid,
  deal_id uuid,
  contract_version integer,
  amount_minor bigint,
  currency_code text,
  funding_status text,
  submission_status text,
  payment_version integer
)
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_deal public.deals%rowtype;
  v_contract public.contract_versions%rowtype;
  v_obligation public.deal_payment_obligations%rowtype;
  v_prior cosign_private.deal_payment_requests%rowtype;
  v_amount bigint;
  v_currency text;
  v_terms_supported boolean;
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_deal_id is null or p_expected_contract_version is null
      or p_expected_contract_version < 1 or p_request_id is null then
    raise exception 'invalid_deal_payment_request' using errcode = '22023';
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
    raise exception 'deal_payment_brand_unavailable' using errcode = '42501';
  end if;
  select * into v_prior from cosign_private.deal_payment_requests request
    where request.actor_user_id = v_actor and request.request_id = p_request_id;
  if v_prior.request_id is not null then
    if v_prior.operation <> 'create_obligation'
        or v_prior.deal_id <> p_deal_id
        or v_prior.expected_version <> p_expected_contract_version then
      raise exception 'deal_payment_request_conflict' using errcode = '23505';
    end if;
    select * into v_obligation from public.deal_payment_obligations obligation
      where obligation.id = v_prior.obligation_id;
    return query select v_obligation.id, v_obligation.deal_id,
      v_obligation.contract_version, v_obligation.amount_minor,
      v_obligation.currency_code, v_obligation.funding_status,
      v_obligation.submission_status, v_obligation.version;
    return;
  end if;

  if v_deal.current_contract_version <> p_expected_contract_version then
    raise exception 'deal_payment_contract_version_changed'
      using errcode = '40001';
  end if;
  if v_deal.stage <> 'payment_due'::public.cosign_deal_stage then
    raise exception 'deal_payment_not_due' using errcode = '55000';
  end if;
  select * into v_contract from public.contract_versions contract
    where contract.deal_id = v_deal.id
      and contract.version = v_deal.current_contract_version for update;
  if v_contract.deal_id is null
      or v_contract.state <> 'signed'::public.cosign_contract_state
      or v_contract.signed_at is null
      or v_contract.legal_template_version is null then
    raise exception 'deal_payment_signed_contract_required'
      using errcode = '55000';
  end if;
  select terms.is_supported, terms.amount_minor, terms.currency_code
    into v_terms_supported, v_amount, v_currency
    from cosign_private.resolve_supported_deal_payment_terms(
      v_contract.commercial_terms
    ) terms;
  if not coalesce(v_terms_supported, false) then
    raise exception 'deal_payment_terms_unsupported' using errcode = '22023';
  end if;

  select * into v_obligation from public.deal_payment_obligations obligation
    where obligation.deal_id = v_deal.id for update;
  if v_obligation.id is null then
    insert into public.deal_payment_obligations (
      deal_id, contract_version, amount_minor, currency_code, created_by_user_id
    ) values (
      v_deal.id, v_contract.version, v_amount, v_currency, v_actor
    ) returning * into v_obligation;
    insert into cosign_private.deal_payment_events (
      obligation_id, event_type, actor_user_id, request_id, occurred_at
    ) values (
      v_obligation.id, 'obligation_created', v_actor, p_request_id,
      pg_catalog.clock_timestamp()
    );
    insert into public.audit_events (
      actor_user_id, action, subject_type, subject_id, request_id, details
    ) values (
      v_actor, 'deal_payment_obligation_created', 'deal_payment_obligation',
      v_obligation.id, p_request_id,
      pg_catalog.jsonb_build_object('deal_id', v_deal.id,
        'contract_version', v_contract.version)
    );
  elsif v_obligation.contract_version <> v_contract.version then
    raise exception 'deal_payment_obligation_contract_conflict'
      using errcode = '55000';
  end if;

  insert into cosign_private.deal_payment_requests (
    actor_user_id, request_id, operation, deal_id, expected_version,
    obligation_id, resulting_version
  ) values (
    v_actor, p_request_id, 'create_obligation', v_deal.id,
    p_expected_contract_version, v_obligation.id, v_obligation.version
  );
  return query select v_obligation.id, v_obligation.deal_id,
    v_obligation.contract_version, v_obligation.amount_minor,
    v_obligation.currency_code, v_obligation.funding_status,
    v_obligation.submission_status, v_obligation.version;
end;
$$;
revoke all on function public.create_deal_payment_obligation(uuid, integer, uuid)
  from public, anon;
grant execute on function public.create_deal_payment_obligation(uuid, integer, uuid)
  to authenticated;

create function public.record_brand_payment_submission(
  p_deal_id uuid,
  p_expected_version integer,
  p_request_id uuid
)
returns table (
  obligation_id uuid,
  deal_id uuid,
  funding_status text,
  submission_status text,
  payment_version integer,
  brand_submitted_at timestamptz
)
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_deal public.deals%rowtype;
  v_obligation public.deal_payment_obligations%rowtype;
  v_prior cosign_private.deal_payment_requests%rowtype;
  v_now timestamptz;
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_deal_id is null or p_expected_version is null
      or p_expected_version < 1 or p_request_id is null then
    raise exception 'invalid_deal_payment_request' using errcode = '22023';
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
    raise exception 'deal_payment_brand_unavailable' using errcode = '42501';
  end if;
  select * into v_obligation from public.deal_payment_obligations obligation
    where obligation.deal_id = v_deal.id for update;
  if v_obligation.id is null then
    raise exception 'deal_payment_obligation_unavailable' using errcode = '55000';
  end if;
  select * into v_prior from cosign_private.deal_payment_requests request
    where request.actor_user_id = v_actor and request.request_id = p_request_id;
  if v_prior.request_id is not null then
    if v_prior.operation <> 'report_submission'
        or v_prior.deal_id <> p_deal_id
        or v_prior.expected_version <> p_expected_version then
      raise exception 'deal_payment_request_conflict' using errcode = '23505';
    end if;
    return query select v_obligation.id, v_obligation.deal_id,
      v_obligation.funding_status, v_obligation.submission_status,
      v_obligation.version, v_obligation.brand_submitted_at;
    return;
  end if;
  if v_deal.stage not in (
      'payment_due'::public.cosign_deal_stage,
      'payment_in_progress'::public.cosign_deal_stage
    ) then
    raise exception 'deal_payment_not_due' using errcode = '55000';
  end if;
  if p_expected_version <> v_obligation.version then
    raise exception 'deal_payment_version_changed' using errcode = '40001';
  end if;
  if v_obligation.submission_status <> 'not_reported'
      or v_obligation.funding_status <> 'not_received' then
    raise exception 'deal_payment_submission_not_available'
      using errcode = '55000';
  end if;
  v_now := pg_catalog.clock_timestamp();
  update public.deal_payment_obligations obligation set
    submission_status = 'brand_reported_sent',
    brand_submitted_at = v_now,
    version = obligation.version + 1
    where obligation.id = v_obligation.id
    returning * into v_obligation;
  insert into cosign_private.deal_payment_events (
    obligation_id, event_type, actor_user_id, request_id, occurred_at
  ) values (
    v_obligation.id, 'brand_submission_reported', v_actor, p_request_id, v_now
  );
  insert into cosign_private.deal_payment_requests (
    actor_user_id, request_id, operation, deal_id, expected_version,
    obligation_id, resulting_version
  ) values (
    v_actor, p_request_id, 'report_submission', v_deal.id,
    p_expected_version, v_obligation.id, v_obligation.version
  );
  insert into public.audit_events (
    actor_user_id, action, subject_type, subject_id, request_id, details
  ) values (
    v_actor, 'deal_payment_submission_reported', 'deal_payment_obligation',
    v_obligation.id, p_request_id,
    pg_catalog.jsonb_build_object('deal_id', v_deal.id,
      'submission_status', v_obligation.submission_status,
      'funding_status', v_obligation.funding_status,
      'payment_version', v_obligation.version)
  );
  return query select v_obligation.id, v_obligation.deal_id,
    v_obligation.funding_status, v_obligation.submission_status,
    v_obligation.version, v_obligation.brand_submitted_at;
end;
$$;
revoke all on function public.record_brand_payment_submission(uuid, integer, uuid)
  from public, anon;
grant execute on function public.record_brand_payment_submission(uuid, integer, uuid)
  to authenticated;

create function public.record_brand_payment_submission_cancellation(
  p_deal_id uuid,
  p_expected_version integer,
  p_request_id uuid
)
returns table (
  obligation_id uuid,
  deal_id uuid,
  funding_status text,
  submission_status text,
  payment_version integer,
  brand_submission_cancelled_at timestamptz
)
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_deal public.deals%rowtype;
  v_obligation public.deal_payment_obligations%rowtype;
  v_prior cosign_private.deal_payment_requests%rowtype;
  v_now timestamptz;
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_deal_id is null or p_expected_version is null
      or p_expected_version < 1 or p_request_id is null then
    raise exception 'invalid_deal_payment_request' using errcode = '22023';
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
    raise exception 'deal_payment_brand_unavailable' using errcode = '42501';
  end if;
  select * into v_obligation from public.deal_payment_obligations obligation
    where obligation.deal_id = v_deal.id for update;
  if v_obligation.id is null then
    raise exception 'deal_payment_obligation_unavailable' using errcode = '55000';
  end if;
  select * into v_prior from cosign_private.deal_payment_requests request
    where request.actor_user_id = v_actor and request.request_id = p_request_id;
  if v_prior.request_id is not null then
    if v_prior.operation <> 'cancel_submission_report'
        or v_prior.deal_id <> p_deal_id
        or v_prior.expected_version <> p_expected_version then
      raise exception 'deal_payment_request_conflict' using errcode = '23505';
    end if;
    return query select v_obligation.id, v_obligation.deal_id,
      v_obligation.funding_status, v_obligation.submission_status,
      v_obligation.version, v_obligation.brand_submission_cancelled_at;
    return;
  end if;
  if v_deal.stage not in (
      'payment_due'::public.cosign_deal_stage,
      'payment_in_progress'::public.cosign_deal_stage
    ) then
    raise exception 'deal_payment_not_due' using errcode = '55000';
  end if;
  if p_expected_version <> v_obligation.version then
    raise exception 'deal_payment_version_changed' using errcode = '40001';
  end if;
  if v_obligation.submission_status <> 'brand_reported_sent'
      or v_obligation.funding_status <> 'not_received' then
    raise exception 'deal_payment_submission_cancellation_unavailable'
      using errcode = '55000';
  end if;
  v_now := pg_catalog.clock_timestamp();
  update public.deal_payment_obligations obligation set
    submission_status = 'brand_reported_cancelled',
    brand_submission_cancelled_at = v_now,
    version = obligation.version + 1
    where obligation.id = v_obligation.id
    returning * into v_obligation;
  insert into cosign_private.deal_payment_events (
    obligation_id, event_type, actor_user_id, request_id, occurred_at
  ) values (
    v_obligation.id, 'brand_submission_cancellation_reported', v_actor,
    p_request_id, v_now
  );
  insert into cosign_private.deal_payment_requests (
    actor_user_id, request_id, operation, deal_id, expected_version,
    obligation_id, resulting_version
  ) values (
    v_actor, p_request_id, 'cancel_submission_report', v_deal.id,
    p_expected_version, v_obligation.id, v_obligation.version
  );
  insert into public.audit_events (
    actor_user_id, action, subject_type, subject_id, request_id, details
  ) values (
    v_actor, 'deal_payment_submission_cancellation_reported',
    'deal_payment_obligation', v_obligation.id, p_request_id,
    pg_catalog.jsonb_build_object('deal_id', v_deal.id,
      'submission_status', v_obligation.submission_status,
      'funding_status', v_obligation.funding_status,
      'payment_version', v_obligation.version)
  );
  return query select v_obligation.id, v_obligation.deal_id,
    v_obligation.funding_status, v_obligation.submission_status,
    v_obligation.version, v_obligation.brand_submission_cancelled_at;
end;
$$;
revoke all on function public.record_brand_payment_submission_cancellation(
  uuid, integer, uuid
) from public, anon;
grant execute on function public.record_brand_payment_submission_cancellation(
  uuid, integer, uuid
) to authenticated;

create function public.mark_deal_completion(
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

create function public.approve_deal_completion(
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

create function public.apply_verified_deal_payment_provider_event(
  p_obligation_id uuid,
  p_provider_code text,
  p_provider_event_id text,
  p_event_type text,
  p_occurred_at timestamptz,
  p_amount_minor bigint,
  p_currency_code text,
  p_payload_sha256 text
)
returns table (
  obligation_id uuid,
  funding_status text,
  payment_version integer,
  duplicate boolean
)
language plpgsql security definer set search_path = ''
as $$
declare
  v_obligation public.deal_payment_obligations%rowtype;
  v_prior cosign_private.deal_payment_events%rowtype;
  v_now timestamptz := pg_catalog.clock_timestamp();
begin
  if coalesce(current_setting('request.jwt.claim.role', true), '') <> 'service_role' then
    raise exception 'verified_payment_event_service_role_required'
      using errcode = '42501';
  end if;
  if p_obligation_id is null or p_provider_code is null
      or p_provider_code !~ '^[a-z][a-z0-9_]{0,39}$'
      or p_provider_event_id is null
      or char_length(p_provider_event_id) not between 1 and 255
      or p_provider_event_id ~ '[[:cntrl:]]'
      or p_event_type not in ('funds_received', 'funds_cleared',
        'funding_returned_to_brand')
      or p_event_type is null
      or p_occurred_at is null
      or p_occurred_at > v_now + interval '5 minutes'
      or p_amount_minor is null or p_amount_minor <= 0
      or p_amount_minor > 9007199254740991
      or p_currency_code is null or p_currency_code !~ '^[A-Z]{3}$'
      or p_payload_sha256 is null
      or p_payload_sha256 !~ '^[0-9a-f]{64}$' then
    raise exception 'invalid_verified_payment_event' using errcode = '22023';
  end if;
  select * into v_obligation from public.deal_payment_obligations obligation
    where obligation.id = p_obligation_id for update;
  if v_obligation.id is null then
    raise exception 'deal_payment_obligation_unavailable' using errcode = '55000';
  end if;
  if p_amount_minor <> v_obligation.amount_minor
      or p_currency_code <> v_obligation.currency_code then
    raise exception 'verified_payment_event_amount_mismatch'
      using errcode = '55000';
  end if;
  select * into v_prior from cosign_private.deal_payment_events event
    where event.provider_code = p_provider_code
      and event.provider_event_id = p_provider_event_id;
  if v_prior.event_id is not null then
    if v_prior.obligation_id <> p_obligation_id
        or v_prior.event_type <> p_event_type
        or v_prior.occurred_at <> p_occurred_at
        or v_prior.amount_minor <> p_amount_minor
        or v_prior.currency_code <> p_currency_code
        or v_prior.payload_sha256 <> p_payload_sha256 then
      raise exception 'verified_payment_event_conflict' using errcode = '23505';
    end if;
    return query select v_obligation.id, v_obligation.funding_status,
      v_obligation.version, true;
    return;
  end if;

  -- A provider may be disabled after a webhook was applied. A byte-for-byte
  -- replay of that recorded event must still be acknowledged as a duplicate;
  -- otherwise the provider can retry an already committed event indefinitely.
  -- This check gates new transitions only.
  if not exists (
    select 1 from cosign_private.deal_payment_provider_adapters adapter
    where adapter.provider_code = p_provider_code
      and adapter.verified_events_enabled
  ) then
    raise exception 'verified_payment_provider_not_configured'
      using errcode = '55000';
  end if;

  if p_event_type = 'funds_received' then
    if v_obligation.funding_status <> 'not_received'
        or v_obligation.brand_submitted_at is null
        or p_occurred_at < v_obligation.brand_submitted_at then
      raise exception 'verified_payment_event_out_of_order'
        using errcode = '55000';
    end if;
    update public.deal_payment_obligations obligation set
      funding_status = 'received',
      processor_funds_received_at = p_occurred_at,
      version = obligation.version + 1
      where obligation.id = v_obligation.id returning * into v_obligation;
  elsif p_event_type = 'funds_cleared' then
    if v_obligation.funding_status <> 'received'
        or v_obligation.processor_funds_received_at is null
        or p_occurred_at < v_obligation.processor_funds_received_at then
      raise exception 'verified_payment_event_out_of_order'
        using errcode = '55000';
    end if;
    update public.deal_payment_obligations obligation set
      funding_status = 'cleared',
      processor_funds_cleared_at = p_occurred_at,
      version = obligation.version + 1
      where obligation.id = v_obligation.id returning * into v_obligation;
  else
    if v_obligation.funding_status not in ('not_received', 'received')
        or v_obligation.brand_submitted_at is null
        or p_occurred_at < v_obligation.brand_submitted_at
        or (v_obligation.processor_funds_received_at is not null
          and p_occurred_at < v_obligation.processor_funds_received_at) then
      raise exception 'verified_payment_event_out_of_order'
        using errcode = '55000';
    end if;
    update public.deal_payment_obligations obligation set
      funding_status = 'returned',
      processor_funds_returned_at = p_occurred_at,
      version = obligation.version + 1
      where obligation.id = v_obligation.id returning * into v_obligation;
  end if;

  insert into cosign_private.deal_payment_events (
    obligation_id, event_type, provider_code, provider_event_id,
    amount_minor, currency_code, payload_sha256, occurred_at, recorded_at
  ) values (
    v_obligation.id, p_event_type, p_provider_code, p_provider_event_id,
    p_amount_minor, p_currency_code, p_payload_sha256, p_occurred_at, v_now
  );
  insert into public.audit_events (
    actor_user_id, action, subject_type, subject_id, details
  ) values (
    null, 'deal_payment_provider_event_applied',
    'deal_payment_obligation', v_obligation.id,
    pg_catalog.jsonb_build_object('provider_code', p_provider_code,
      'event_type', p_event_type,
      'payment_version', v_obligation.version)
  );
  return query select v_obligation.id, v_obligation.funding_status,
    v_obligation.version, false;
end;
$$;
revoke all on function public.apply_verified_deal_payment_provider_event(
  uuid, text, text, text, timestamptz, bigint, text, text
) from public, anon, authenticated;
grant execute on function public.apply_verified_deal_payment_provider_event(
  uuid, text, text, text, timestamptz, bigint, text, text
) to service_role;

comment on table public.deal_payment_obligations is
  'One immutable flat obligation per deal, copied only from its signed current contract. Submission reports are not proof of money movement; funding state changes only through verified server-side provider events.';
comment on function public.get_deal_payment_preflight(uuid) is
  'Returns a scoped payment preflight and signed-contract amount without creating an obligation or accepting client-supplied money values.';
comment on function public.create_deal_payment_obligation(uuid, integer, uuid) is
  'Creates one idempotent, flat payment obligation from the signed current contract only when the deal is payment_due; does not reserve, move, or represent funds.';
comment on function public.mark_deal_completion(
  uuid, public.cosign_deal_stage, uuid
) is
  'Moves an in-progress deal to Creator-marked-complete only after a signed current contract and approval of every pinned deliverable; exact retries return the recorded result.';
comment on function public.approve_deal_completion(
  uuid, public.cosign_deal_stage, uuid
) is
  'Records explicit Brand approval after Creator completion. Supported on-completion flat terms atomically create a payment_due obligation; unsupported schedules produce an explicit blocker and no obligation or fund movement.';
comment on function public.record_brand_payment_submission(uuid, integer, uuid) is
  'Records an idempotent Brand self-report only. It does not verify a transfer, mark funds received, or change the deal stage.';
comment on function public.record_brand_payment_submission_cancellation(uuid, integer, uuid) is
  'Records an idempotent cancellation of the Brand self-report only. It cannot cancel an external bank or provider transfer, and a later verified provider event is still accepted.';
comment on function public.apply_verified_deal_payment_provider_event(
  uuid, text, text, text, timestamptz, bigint, text, text
) is
  'Service-role-only normalized event reducer. Call only from a webhook/adapter that verified the provider signature and event amount/currency against the immutable obligation; no provider is enabled by this migration.';
