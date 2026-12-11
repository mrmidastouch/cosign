-- Materialize signed payment schedules as immutable, independently settled
-- obligations. Each cycle carries its exact signed amount, date, and pinned
-- deliverables. A cycle does not release Creator funds until its assigned
-- work is approved and the provider confirms the charge.

begin;

alter table public.deal_payment_obligations
  drop constraint deal_payment_obligations_deal_id_key,
  add column installment_sequence integer not null default 1
    check (installment_sequence between 1 and 52),
  add column payment_cycle_schedule text not null default 'on_completion'
    check (payment_cycle_schedule in ('on_completion', 'weekly', 'biweekly', 'monthly')),
  add column installment_due_on date,
  add column deliverable_ids uuid[] not null default '{}'::uuid[];

alter table public.deal_payment_obligations
  add constraint deal_payment_cycle_identity_key
    unique (deal_id, contract_version, installment_sequence),
  add constraint deal_payment_cycle_due_date_check
    check ((payment_cycle_schedule = 'on_completion'
        and installment_sequence = 1 and installment_due_on is null)
      or (payment_cycle_schedule in ('weekly', 'biweekly', 'monthly')
        and installment_due_on is not null));

grant select (installment_sequence, payment_cycle_schedule, installment_due_on, deliverable_ids)
  on public.deal_payment_obligations to authenticated;

alter table cosign_private.deal_payment_requests
  add column installment_sequence integer not null default 1
    check (installment_sequence between 1 and 52);

-- Preserve legacy flat obligations by pinning their existing deal deliverables
-- before the new immutable cycle guard is installed.
update public.deal_payment_obligations obligation set
  deliverable_ids = (
    select pg_catalog.array_agg(item.id order by item.position, item.id)
    from public.deal_deliverables item where item.deal_id = obligation.deal_id
  ),
  version = obligation.version + 1
where obligation.payment_cycle_schedule = 'on_completion'
  and pg_catalog.cardinality(obligation.deliverable_ids) = 0
  and exists (
    select 1 from public.deal_deliverables item
    where item.deal_id = obligation.deal_id
  );

create or replace function cosign_private.guard_deal_payment_obligation_update()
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
      or new.installment_sequence <> old.installment_sequence
      or new.payment_cycle_schedule <> old.payment_cycle_schedule
      or new.installment_due_on is distinct from old.installment_due_on
      or new.deliverable_ids is distinct from old.deliverable_ids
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

create function cosign_private.resolve_supported_deal_payment_cycles(
  p_terms jsonb,
  p_deal_id uuid
)
returns table (
  installment_sequence integer,
  amount_minor bigint,
  currency_code text,
  installment_due_on date,
  deliverable_ids uuid[]
)
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_schedule text;
  v_currency text;
  v_total_minor bigint;
  v_total numeric := 0;
  v_due_first date;
  v_due date;
  v_expected_due date;
  v_amount bigint;
  v_sequence integer := 0;
  v_count integer;
  v_item jsonb;
  v_deliverable jsonb;
  v_deliverable_id uuid;
  v_cycle_ids uuid[];
  v_assigned_ids uuid[] := array[]::uuid[];
  v_validated jsonb := '[]'::jsonb;
  v_pinned_ids uuid[];
begin
  if p_deal_id is null
      or pg_catalog.jsonb_typeof(p_terms) is distinct from 'object'
      or nullif(pg_catalog.btrim(coalesce(p_terms ->> 'commission_terms', '')), '') is not null
      or coalesce(p_terms ->> 'currency_code', '') !~ '^[A-Z]{3}$'
      or pg_catalog.jsonb_typeof(p_terms -> 'flat_pay_minor') is distinct from 'number'
      or coalesce(p_terms ->> 'flat_pay_minor', '') !~ '^[1-9][0-9]{0,15}$' then
    return;
  end if;

  v_total_minor := (p_terms ->> 'flat_pay_minor')::bigint;
  v_currency := p_terms ->> 'currency_code';
  if v_total_minor <= 0 or v_total_minor > 9007199254740991 then
    return;
  end if;
  v_schedule := coalesce(p_terms #>> '{draft_terms,payment_schedule}', 'on_completion');
  select coalesce(pg_catalog.array_agg(item.id order by item.position, item.id), array[]::uuid[])
    into v_pinned_ids
  from public.deal_deliverables item where item.deal_id = p_deal_id;
  if coalesce(pg_catalog.cardinality(v_pinned_ids), 0) = 0 then return; end if;

  if v_schedule = 'on_completion' then
    if coalesce(p_terms #> '{draft_terms,payment_installments}', '[]'::jsonb) <> '[]'::jsonb then
      return;
    end if;
    return query select 1, v_total_minor, v_currency, null::date, v_pinned_ids;
    return;
  end if;

  if v_schedule not in ('weekly', 'biweekly', 'monthly')
      or pg_catalog.jsonb_typeof(p_terms #> '{draft_terms,payment_installments}') is distinct from 'array' then
    return;
  end if;
  v_count := pg_catalog.jsonb_array_length(p_terms #> '{draft_terms,payment_installments}');
  if v_count not between 2 and 52 then return; end if;

  for v_item in
    select item.value
    from pg_catalog.jsonb_array_elements(p_terms #> '{draft_terms,payment_installments}')
      with ordinality as item(value, ordinal)
    order by item.ordinal
  loop
    v_sequence := v_sequence + 1;
    if pg_catalog.jsonb_typeof(v_item) is distinct from 'object' then return; end if;
    if not (v_item ?& array['sequence', 'amount_minor', 'due_on', 'deliverable_ids'])
        or (v_item - 'sequence' - 'amount_minor' - 'due_on' - 'deliverable_ids') <> '{}'::jsonb
        or coalesce(v_item ->> 'sequence', '') !~ '^(0|[1-9][0-9]{0,1})$'
        or coalesce(v_item ->> 'amount_minor', '') !~ '^[1-9][0-9]{0,15}$'
        or pg_catalog.jsonb_typeof(v_item -> 'due_on') is distinct from 'string'
        or pg_catalog.jsonb_typeof(v_item -> 'deliverable_ids') is distinct from 'array' then
      return;
    end if;
    if (v_item ->> 'sequence')::integer <> v_sequence
        or pg_catalog.jsonb_array_length(v_item -> 'deliverable_ids') not between 1 and 50 then
      return;
    end if;

    v_amount := (v_item ->> 'amount_minor')::bigint;
    if v_amount > 9007199254740991 then return; end if;
    v_total := v_total + v_amount;
    if v_total > 9007199254740991 then return; end if;

    if coalesce(v_item ->> 'due_on', '') !~ '^\d{4}-\d{2}-\d{2}$' then return; end if;
    begin
      v_due := (v_item ->> 'due_on')::date;
    exception when others then
      return;
    end;
    if pg_catalog.to_char(v_due, 'YYYY-MM-DD') <> v_item ->> 'due_on' then return; end if;
    if v_sequence = 1 then
      v_due_first := v_due;
    end if;
    v_expected_due := case v_schedule
      when 'weekly' then v_due_first + ((v_sequence - 1) * 7)
      when 'biweekly' then v_due_first + ((v_sequence - 1) * 14)
      when 'monthly' then (v_due_first::timestamp
        + pg_catalog.make_interval(months => (v_sequence - 1)))::date
    end;
    if v_due <> v_expected_due then return; end if;

    v_cycle_ids := array[]::uuid[];
    for v_deliverable in
      select item.value from pg_catalog.jsonb_array_elements(v_item -> 'deliverable_ids') as item(value)
    loop
      if pg_catalog.jsonb_typeof(v_deliverable) is distinct from 'string'
          or coalesce(v_deliverable #>> '{}', '') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
        return;
      end if;
      v_deliverable_id := (v_deliverable #>> '{}')::uuid;
      if v_deliverable_id = any(v_cycle_ids)
          or not (v_deliverable_id = any(v_pinned_ids)) then
        return;
      end if;
      v_cycle_ids := pg_catalog.array_append(v_cycle_ids, v_deliverable_id);
      v_assigned_ids := pg_catalog.array_append(v_assigned_ids, v_deliverable_id);
    end loop;
    v_validated := v_validated || pg_catalog.jsonb_build_array(pg_catalog.jsonb_build_object(
      'sequence', v_sequence,
      'amount_minor', v_amount,
      'due_on', v_due,
      'deliverable_ids', to_jsonb(v_cycle_ids)
    ));
  end loop;

  if v_sequence <> v_count or v_total <> v_total_minor
      or exists (select 1 from unnest(v_pinned_ids) id where not (id = any(v_assigned_ids))) then
    return;
  end if;
  return query
    select (item.value ->> 'sequence')::integer,
      (item.value ->> 'amount_minor')::bigint,
      v_currency,
      (item.value ->> 'due_on')::date,
      array(select value::uuid from jsonb_array_elements_text(item.value -> 'deliverable_ids'))
    from jsonb_array_elements(v_validated) with ordinality as item(value, ordinal)
    order by item.ordinal;
end;
$$;
revoke all on function cosign_private.resolve_supported_deal_payment_cycles(jsonb, uuid)
  from public, anon, authenticated, service_role;

create function cosign_private.resolve_supported_deal_payment_cycle(
  p_terms jsonb,
  p_deal_id uuid,
  p_installment_sequence integer
)
returns table (is_supported boolean, amount_minor bigint, currency_code text)
language plpgsql stable security definer set search_path = ''
as $$
begin
  if p_installment_sequence is null or p_installment_sequence not between 1 and 52 then
    return query select false, null::bigint, null::text;
    return;
  end if;
  return query
    select true, cycle.amount_minor, cycle.currency_code
    from cosign_private.resolve_supported_deal_payment_cycles(p_terms, p_deal_id) cycle
    where cycle.installment_sequence = p_installment_sequence;
  if not found then
    return query select false, null::bigint, null::text;
  end if;
end;
$$;
revoke all on function cosign_private.resolve_supported_deal_payment_cycle(jsonb, uuid, integer)
  from public, anon, authenticated, service_role;

create function cosign_private.create_signed_deal_payment_cycle(
  p_deal_id uuid,
  p_contract_version integer,
  p_installment_sequence integer,
  p_request_id uuid
)
returns public.deal_payment_obligations
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_deal public.deals%rowtype;
  v_contract public.contract_versions%rowtype;
  v_cycle record;
  v_obligation public.deal_payment_obligations%rowtype;
  v_cycle_request_id uuid;
  v_inserted integer := 0;
begin
  if v_actor is null or p_deal_id is null or p_contract_version is null
      or p_installment_sequence is null or p_request_id is null then
    raise exception 'invalid_deal_payment_cycle_request' using errcode = '22023';
  end if;
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(
    'deal-payment-cycle:' || p_deal_id::text || ':' || p_contract_version::text
      || ':' || p_installment_sequence::text, 0
  ));
  select deal.* into v_deal from public.deals deal
    where deal.id = p_deal_id for update;
  if v_deal.id is null or v_deal.current_contract_version <> p_contract_version then
    raise exception 'deal_payment_cycle_contract_changed' using errcode = '40001';
  end if;
  select contract.* into v_contract from public.contract_versions contract
    where contract.deal_id = p_deal_id and contract.version = p_contract_version;
  if v_contract.deal_id is null
      or v_contract.state <> 'signed'::public.cosign_contract_state
      or v_contract.signed_at is null
      or v_contract.legal_template_version is null then
    raise exception 'deal_payment_signed_contract_required' using errcode = '55000';
  end if;
  select cycle.* into v_cycle
  from cosign_private.resolve_supported_deal_payment_cycles(
    v_contract.commercial_terms, p_deal_id
  ) cycle where cycle.installment_sequence = p_installment_sequence;
  if v_cycle.installment_sequence is null then
    raise exception 'deal_payment_cycle_terms_unsupported' using errcode = '22023';
  end if;

  v_cycle_request_id := (
    pg_catalog.substr(pg_catalog.md5(p_request_id::text || ':' || p_installment_sequence::text), 1, 8) || '-' ||
    pg_catalog.substr(pg_catalog.md5(p_request_id::text || ':' || p_installment_sequence::text), 9, 4) || '-' ||
    pg_catalog.substr(pg_catalog.md5(p_request_id::text || ':' || p_installment_sequence::text), 13, 4) || '-' ||
    pg_catalog.substr(pg_catalog.md5(p_request_id::text || ':' || p_installment_sequence::text), 17, 4) || '-' ||
    pg_catalog.substr(pg_catalog.md5(p_request_id::text || ':' || p_installment_sequence::text), 21, 12)
  )::uuid;

  insert into public.deal_payment_obligations (
    deal_id, contract_version, amount_minor, currency_code,
    installment_sequence, payment_cycle_schedule, installment_due_on,
    deliverable_ids, created_by_user_id
  ) values (
    p_deal_id, p_contract_version, v_cycle.amount_minor, v_cycle.currency_code,
    v_cycle.installment_sequence,
    coalesce(v_contract.commercial_terms #>> '{draft_terms,payment_schedule}', 'on_completion'),
    v_cycle.installment_due_on, v_cycle.deliverable_ids, v_actor
  ) on conflict (deal_id, contract_version, installment_sequence) do nothing;
  get diagnostics v_inserted = row_count;

  select obligation.* into v_obligation
  from public.deal_payment_obligations obligation
  where obligation.deal_id = p_deal_id
    and obligation.contract_version = p_contract_version
    and obligation.installment_sequence = p_installment_sequence
  for update;
  if v_obligation.id is null
      or v_obligation.amount_minor <> v_cycle.amount_minor
      or v_obligation.currency_code <> v_cycle.currency_code
      or v_obligation.installment_due_on is distinct from v_cycle.installment_due_on
      or v_obligation.payment_cycle_schedule is distinct from
        coalesce(v_contract.commercial_terms #>> '{draft_terms,payment_schedule}', 'on_completion')
      or v_obligation.deliverable_ids is distinct from v_cycle.deliverable_ids then
    raise exception 'deal_payment_cycle_conflict' using errcode = '23505';
  end if;

  if v_inserted = 1 then
    insert into cosign_private.deal_payment_events (
      obligation_id, event_type, actor_user_id, request_id, occurred_at
    ) values (
      v_obligation.id, 'obligation_created', v_actor, v_cycle_request_id,
      pg_catalog.clock_timestamp()
    );
    insert into public.audit_events (
      actor_user_id, action, subject_type, subject_id, request_id, details
    ) values (
      v_actor, 'deal_payment_cycle_created', 'deal_payment_obligation',
      v_obligation.id, v_cycle_request_id,
      pg_catalog.jsonb_build_object(
        'deal_id', p_deal_id,
        'contract_version', p_contract_version,
        'installment_sequence', p_installment_sequence,
        'amount_minor', v_cycle.amount_minor,
        'currency_code', v_cycle.currency_code,
        'due_on', v_cycle.installment_due_on,
        'deliverable_ids', v_cycle.deliverable_ids
      )
    );
  end if;
  return v_obligation;
end;
$$;
revoke all on function cosign_private.create_signed_deal_payment_cycle(uuid, integer, integer, uuid)
  from public, anon, authenticated, service_role;

-- Materialize a milestone as soon as all of its pinned deliverables are
-- approved. Keep the final cycle behind the explicit completion approval.
do $$
declare
  v_definition text;
  v_pattern text :=
    'perform[[:space:]]+cosign_private[.]record_deliverable_notification[[:space:]]*[(][[:space:]]*''deliverable_approved''[[:space:]]*,[[:space:]]*p_request_id[[:space:]]*,[[:space:]]*v_deal[.]id[[:space:]]*,[[:space:]]*v_item[.]id[[:space:]]*,[[:space:]]*''creator''[[:space:]]*[)];';
  v_replacement text :=
    'perform cosign_private.record_deliverable_notification(''deliverable_approved'', p_request_id, v_deal.id, v_item.id, ''creator''); if v_deal.stage = ''in_progress''::public.cosign_deal_stage then declare v_installment_contract public.contract_versions%rowtype; v_installment record; begin select contract.* into v_installment_contract from public.contract_versions contract where contract.deal_id = v_deal.id and contract.version = v_deal.current_contract_version and contract.state = ''signed''::public.cosign_contract_state and contract.signed_at is not null; if v_installment_contract.deal_id is not null and coalesce(v_installment_contract.commercial_terms #>> ''{draft_terms,payment_schedule}'', ''on_completion'') <> ''on_completion'' then for v_installment in select cycle.installment_sequence from cosign_private.resolve_supported_deal_payment_cycles(v_installment_contract.commercial_terms, v_deal.id) cycle where cycle.installment_sequence < (select max(all_cycles.installment_sequence) from cosign_private.resolve_supported_deal_payment_cycles(v_installment_contract.commercial_terms, v_deal.id) all_cycles) and not exists (select 1 from unnest(cycle.deliverable_ids) assigned(id) left join public.deal_deliverables item on item.id = assigned.id and item.deal_id = v_deal.id where item.id is null or item.state <> ''approved'') order by cycle.installment_sequence loop perform cosign_private.create_signed_deal_payment_cycle(v_deal.id, v_installment_contract.version, v_installment.installment_sequence, p_request_id); end loop; end if; end; end if;';
  v_matches integer;
begin
  v_definition := pg_catalog.pg_get_functiondef(
    'cosign_private.mutate_deal_deliverable(text,uuid,uuid,integer,uuid,text,text)'::regprocedure
  );
  v_matches := pg_catalog.length(v_definition)
    - pg_catalog.length(pg_catalog.regexp_replace(v_definition, v_pattern, '', 'g'));
  if v_matches = 0 then
    raise exception 'installment_deliverable_approval_migration_definition_mismatch';
  end if;
  v_definition := pg_catalog.regexp_replace(v_definition, v_pattern, v_replacement, 'g');
  execute v_definition;
end;
$$;

-- Reports and cancellations remain idempotent per request, but now bind to
-- the exact installment rather than whichever obligation a deal returns first.
create or replace function cosign_private.record_brand_payment_submission_unverified(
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
language plpgsql security definer set search_path = '' as $$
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

  select * into v_prior from cosign_private.deal_payment_requests request
  where request.actor_user_id = v_actor and request.request_id = p_request_id;
  if v_prior.request_id is not null then
    if v_prior.operation <> 'report_submission'
        or v_prior.deal_id <> p_deal_id
        or v_prior.expected_version <> p_expected_version then
      raise exception 'deal_payment_request_conflict' using errcode = '23505';
    end if;
    select * into v_obligation from public.deal_payment_obligations obligation
    where obligation.id = v_prior.obligation_id and obligation.deal_id = p_deal_id;
    if v_obligation.id is null then
      raise exception 'deal_payment_obligation_unavailable' using errcode = '55000';
    end if;
    return query select v_obligation.id, v_obligation.deal_id,
      v_obligation.funding_status, v_obligation.submission_status,
      v_obligation.version, v_obligation.brand_submitted_at;
    return;
  end if;

  select obligation.* into v_obligation
  from public.deal_payment_obligations obligation
  where obligation.deal_id = p_deal_id
    and obligation.contract_version = v_deal.current_contract_version
    and obligation.funding_status = 'not_received'
    and obligation.submission_status = 'not_reported'
    and (obligation.installment_due_on is null
      or obligation.installment_due_on <= (pg_catalog.clock_timestamp() at time zone 'UTC')::date)
    and (
      (obligation.payment_cycle_schedule = 'on_completion'
        and v_deal.stage in ('payment_due'::public.cosign_deal_stage,
          'payment_in_progress'::public.cosign_deal_stage))
      or (obligation.payment_cycle_schedule <> 'on_completion'
        and v_deal.stage in ('in_progress'::public.cosign_deal_stage,
          'payment_due'::public.cosign_deal_stage,
          'payment_in_progress'::public.cosign_deal_stage))
    )
    and not exists (
      select 1 from unnest(obligation.deliverable_ids) assigned(id)
      left join public.deal_deliverables item
        on item.id = assigned.id and item.deal_id = p_deal_id
      where item.id is null or item.state <> 'approved'
    )
  order by obligation.installment_sequence
  limit 1 for update;
  if v_obligation.id is null then
    raise exception 'deal_payment_submission_not_available' using errcode = '55000';
  end if;
  if p_expected_version <> v_obligation.version then
    raise exception 'deal_payment_version_changed' using errcode = '40001';
  end if;
  v_now := pg_catalog.clock_timestamp();
  update public.deal_payment_obligations obligation set
    submission_status = 'brand_reported_sent',
    brand_submitted_at = v_now,
    version = obligation.version + 1
  where obligation.id = v_obligation.id returning * into v_obligation;
  insert into cosign_private.deal_payment_events (
    obligation_id, event_type, actor_user_id, request_id, occurred_at
  ) values (v_obligation.id, 'brand_submission_reported', v_actor, p_request_id, v_now);
  insert into cosign_private.deal_payment_requests (
    actor_user_id, request_id, operation, deal_id, expected_version,
    obligation_id, resulting_version, installment_sequence
  ) values (
    v_actor, p_request_id, 'report_submission', v_deal.id, p_expected_version,
    v_obligation.id, v_obligation.version, v_obligation.installment_sequence
  );
  insert into public.audit_events (
    actor_user_id, action, subject_type, subject_id, request_id, details
  ) values (
    v_actor, 'deal_payment_submission_reported', 'deal_payment_obligation',
    v_obligation.id, p_request_id,
    pg_catalog.jsonb_build_object('deal_id', v_deal.id,
      'installment_sequence', v_obligation.installment_sequence,
      'submission_status', v_obligation.submission_status,
      'funding_status', v_obligation.funding_status,
      'payment_version', v_obligation.version)
  );
  return query select v_obligation.id, v_obligation.deal_id,
    v_obligation.funding_status, v_obligation.submission_status,
    v_obligation.version, v_obligation.brand_submitted_at;
end;
$$;

create or replace function cosign_private.record_brand_payment_submission_cancellation_unverified(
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
language plpgsql security definer set search_path = '' as $$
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

  select * into v_prior from cosign_private.deal_payment_requests request
  where request.actor_user_id = v_actor and request.request_id = p_request_id;
  if v_prior.request_id is not null then
    if v_prior.operation <> 'cancel_submission_report'
        or v_prior.deal_id <> p_deal_id
        or v_prior.expected_version <> p_expected_version then
      raise exception 'deal_payment_request_conflict' using errcode = '23505';
    end if;
    select * into v_obligation from public.deal_payment_obligations obligation
    where obligation.id = v_prior.obligation_id and obligation.deal_id = p_deal_id;
    if v_obligation.id is null then
      raise exception 'deal_payment_obligation_unavailable' using errcode = '55000';
    end if;
    return query select v_obligation.id, v_obligation.deal_id,
      v_obligation.funding_status, v_obligation.submission_status,
      v_obligation.version, v_obligation.brand_submission_cancelled_at;
    return;
  end if;

  select obligation.* into v_obligation
  from public.deal_payment_obligations obligation
  where obligation.deal_id = p_deal_id
    and obligation.contract_version = v_deal.current_contract_version
    and obligation.funding_status = 'not_received'
    and obligation.submission_status = 'brand_reported_sent'
  order by obligation.installment_sequence
  limit 1 for update;
  if v_obligation.id is null then
    raise exception 'deal_payment_submission_cancellation_unavailable'
      using errcode = '55000';
  end if;
  if p_expected_version <> v_obligation.version then
    raise exception 'deal_payment_version_changed' using errcode = '40001';
  end if;
  v_now := pg_catalog.clock_timestamp();
  update public.deal_payment_obligations obligation set
    submission_status = 'brand_reported_cancelled',
    brand_submission_cancelled_at = v_now,
    version = obligation.version + 1
  where obligation.id = v_obligation.id returning * into v_obligation;
  insert into cosign_private.deal_payment_events (
    obligation_id, event_type, actor_user_id, request_id, occurred_at
  ) values (
    v_obligation.id, 'brand_submission_cancellation_reported', v_actor,
    p_request_id, v_now
  );
  insert into cosign_private.deal_payment_requests (
    actor_user_id, request_id, operation, deal_id, expected_version,
    obligation_id, resulting_version, installment_sequence
  ) values (
    v_actor, p_request_id, 'cancel_submission_report', v_deal.id,
    p_expected_version, v_obligation.id, v_obligation.version,
    v_obligation.installment_sequence
  );
  insert into public.audit_events (
    actor_user_id, action, subject_type, subject_id, request_id, details
  ) values (
    v_actor, 'deal_payment_submission_cancellation_reported',
    'deal_payment_obligation', v_obligation.id, p_request_id,
    pg_catalog.jsonb_build_object('deal_id', v_deal.id,
      'installment_sequence', v_obligation.installment_sequence,
      'submission_status', v_obligation.submission_status,
      'funding_status', v_obligation.funding_status,
      'payment_version', v_obligation.version)
  );
  return query select v_obligation.id, v_obligation.deal_id,
    v_obligation.funding_status, v_obligation.submission_status,
    v_obligation.version, v_obligation.brand_submission_cancelled_at;
end;
$$;

create or replace function public.create_deal_payment_obligation(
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
  v_cycle record;
  v_obligation public.deal_payment_obligations%rowtype;
  v_first public.deal_payment_obligations%rowtype;
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_deal_id is null or p_expected_contract_version is null
      or p_expected_contract_version < 1 or p_request_id is null then
    raise exception 'invalid_deal_payment_request' using errcode = '22023';
  end if;
  perform cosign_private.require_brand_campaign_spend_access(p_deal_id, v_actor);
  select deal.* into v_deal from public.deals deal
  where deal.id = p_deal_id for update;
  if v_deal.id is null or v_deal.current_contract_version <> p_expected_contract_version
      or v_deal.stage not in (
        'payment_due'::public.cosign_deal_stage,
        'payment_in_progress'::public.cosign_deal_stage
      ) then
    raise exception 'deal_payment_not_due' using errcode = '55000';
  end if;
  if not exists (
    select 1 from cosign_private.deal_completion_requests request
    where request.deal_id = v_deal.id
      and request.operation = 'approve_completion'
      and request.resulting_stage = 'payment_due'
      and request.contract_version = p_expected_contract_version
      and request.payment_blocker is null
  ) then
    raise exception 'deal_completion_approval_required' using errcode = '55000';
  end if;
  select contract.* into v_contract from public.contract_versions contract
  where contract.deal_id = p_deal_id and contract.version = p_expected_contract_version
    and contract.state = 'signed'::public.cosign_contract_state
    and contract.signed_at is not null and contract.legal_template_version is not null;
  if v_contract.deal_id is null then
    raise exception 'deal_payment_signed_contract_required' using errcode = '55000';
  end if;
  for v_cycle in
    select cycle.installment_sequence
    from cosign_private.resolve_supported_deal_payment_cycles(
      v_contract.commercial_terms, p_deal_id
    ) cycle order by cycle.installment_sequence
  loop
    select obligation.* into v_obligation
    from cosign_private.create_signed_deal_payment_cycle(
      p_deal_id, p_expected_contract_version, v_cycle.installment_sequence, p_request_id
    ) obligation;
    if v_cycle.installment_sequence = 1 then v_first := v_obligation; end if;
  end loop;
  if v_first.id is null then
    raise exception 'unsupported_contract_payment_terms' using errcode = '55000';
  end if;
  return query select v_first.id, v_first.deal_id, v_first.contract_version,
    v_first.amount_minor, v_first.currency_code, v_first.funding_status,
    v_first.submission_status, v_first.version;
end;
$$;
revoke all on function public.create_deal_payment_obligation(uuid, integer, uuid)
  from public, anon, service_role;
grant execute on function public.create_deal_payment_obligation(uuid, integer, uuid)
  to authenticated;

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
  v_cycle record;
  v_cycle_count integer := 0;
  v_resulting_stage public.cosign_deal_stage;
  v_obligation_id uuid;
  v_payment_blocker text;
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_deal_id is null or p_request_id is null
      or p_expected_stage is distinct from 'creator_marked_complete'::public.cosign_deal_stage then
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
  if not cosign_private.brand_workspace_member_has_permission(
      v_deal.brand_workspace_id, v_actor, 'approve_deliverables', v_deal.campaign_id
  ) then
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
    raise exception 'deal_completion_creator_confirmation_required' using errcode = '55000';
  end if;
  select * into v_contract from public.contract_versions contract
    where contract.deal_id = v_deal.id and contract.version = v_deal.current_contract_version
    for update;
  if v_contract.deal_id is null
      or v_contract.state <> 'signed'::public.cosign_contract_state
      or v_contract.signed_at is null
      or v_contract.legal_template_version is null then
    raise exception 'deal_completion_signed_contract_required' using errcode = '55000';
  end if;
  if exists (
    select 1 from public.deal_deliverables item
    where item.deal_id = v_deal.id and item.state <> 'approved'
  ) then
    raise exception 'deal_completion_deliverables_not_approved' using errcode = '55000';
  end if;

  select count(*)::integer into v_cycle_count
  from cosign_private.resolve_supported_deal_payment_cycles(
    v_contract.commercial_terms, v_deal.id
  );
  if v_cycle_count > 0 then
    v_resulting_stage := 'payment_due'::public.cosign_deal_stage;
    update public.deals deal set stage = v_resulting_stage where deal.id = v_deal.id;
    for v_cycle in
      select cycle.installment_sequence
      from cosign_private.resolve_supported_deal_payment_cycles(
        v_contract.commercial_terms, v_deal.id
      ) cycle
      order by cycle.installment_sequence
    loop
      select obligation.id into v_obligation_id
      from cosign_private.create_signed_deal_payment_cycle(
        v_deal.id, v_contract.version, v_cycle.installment_sequence, p_request_id
      ) obligation;
      if v_cycle.installment_sequence = 1 and v_obligation_id is null then
        raise exception 'deal_payment_obligation_not_confirmed' using errcode = '55000';
      end if;
    end loop;
    select obligation.id into v_obligation_id
    from public.deal_payment_obligations obligation
    where obligation.deal_id = v_deal.id
      and obligation.contract_version = v_contract.version
      and obligation.installment_sequence = 1;
    if v_obligation_id is null then
      raise exception 'deal_payment_obligation_not_confirmed' using errcode = '55000';
    end if;
  else
    v_resulting_stage := 'approved'::public.cosign_deal_stage;
    v_payment_blocker := 'unsupported_contract_payment_terms';
    update public.deals deal set stage = v_resulting_stage where deal.id = v_deal.id;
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
    pg_catalog.jsonb_build_object(
      'contract_version', v_contract.version,
      'resulting_stage', v_resulting_stage,
      'obligation_id', v_obligation_id,
      'payment_cycle_count', v_cycle_count,
      'payment_blocker', v_payment_blocker
    )
  );
  return query select v_deal.id, v_resulting_stage, v_resulting_stage,
    v_contract.version, v_obligation_id, v_payment_blocker;
end;
$$;
revoke all on function public.approve_deal_completion(uuid, public.cosign_deal_stage, uuid)
  from public, anon;
grant execute on function public.approve_deal_completion(uuid, public.cosign_deal_stage, uuid)
  to authenticated;

create or replace function cosign_private.credit_cleared_creator_payment(
  p_obligation_id uuid
)
returns boolean
language plpgsql security definer set search_path = ''
as $$
declare
  v_obligation public.deal_payment_obligations%rowtype;
  v_deal public.deals%rowtype;
  v_contract public.contract_versions%rowtype;
  v_cycle record;
  v_entry cosign_private.creator_wallet_ledger_entries%rowtype;
  v_inserted integer := 0;
  v_source_key text;
  v_cycle_count integer;
begin
  if p_obligation_id is null then return false; end if;
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended('creator-payment-release:' || p_obligation_id::text, 0)
  );
  select * into v_obligation from public.deal_payment_obligations obligation
    where obligation.id = p_obligation_id;
  if v_obligation.id is null or v_obligation.funding_status <> 'cleared'
      or v_obligation.processor_funds_cleared_at is null then
    return false;
  end if;
  select * into v_deal from public.deals deal where deal.id = v_obligation.deal_id;
  if v_deal.id is null or v_deal.stage not in (
      'in_progress'::public.cosign_deal_stage,
      'payment_due'::public.cosign_deal_stage,
      'payment_in_progress'::public.cosign_deal_stage,
      'completed'::public.cosign_deal_stage
    ) or v_deal.current_contract_version <> v_obligation.contract_version then
    return false;
  end if;
  if v_deal.stage <> 'in_progress'::public.cosign_deal_stage
      or v_obligation.payment_cycle_schedule = 'on_completion' then
    if not exists (
      select 1 from cosign_private.deal_completion_requests request
      where request.deal_id = v_deal.id
        and request.operation = 'approve_completion'
        and request.resulting_stage = 'payment_due'
        and request.contract_version = v_obligation.contract_version
        and request.payment_blocker is null
    ) then
      return false;
    end if;
  end if;

  select * into v_contract from public.contract_versions contract
  where contract.deal_id = v_deal.id and contract.version = v_obligation.contract_version;
  if v_contract.deal_id is null
      or v_contract.state not in (
        'signed'::public.cosign_contract_state,
        'completed_archive'::public.cosign_contract_state
      ) or v_contract.signed_at is null then
    return false;
  end if;
  select cycle.* into v_cycle
  from cosign_private.resolve_supported_deal_payment_cycles(
    v_contract.commercial_terms, v_deal.id
  ) cycle where cycle.installment_sequence = v_obligation.installment_sequence;
  if v_cycle.installment_sequence is null
      or v_cycle.amount_minor <> v_obligation.amount_minor
      or v_cycle.currency_code <> v_obligation.currency_code
      or v_cycle.installment_due_on is distinct from v_obligation.installment_due_on
      or v_cycle.deliverable_ids is distinct from v_obligation.deliverable_ids
      or coalesce(v_contract.commercial_terms #>> '{draft_terms,payment_schedule}', 'on_completion')
        is distinct from v_obligation.payment_cycle_schedule then
    return false;
  end if;
  if exists (
    select 1 from unnest(v_obligation.deliverable_ids) assigned(id)
    left join public.deal_deliverables item
      on item.id = assigned.id and item.deal_id = v_deal.id
    where item.id is null or item.state <> 'approved'
  ) then
    return false;
  end if;
  if not exists (
    select 1 from cosign_private.deal_payment_events event
    join cosign_private.deal_payment_provider_adapters adapter
      on adapter.provider_code = event.provider_code
    where event.obligation_id = v_obligation.id
      and event.event_type = 'funds_cleared'
      and adapter.verified_events_enabled
      and event.amount_minor = v_obligation.amount_minor
      and event.currency_code = v_obligation.currency_code
      and event.occurred_at >= v_obligation.processor_funds_cleared_at
      and event.provider_code !~* '(^|_)(test|sandbox)($|_)'
  ) then
    return false;
  end if;

  v_source_key := 'creator_payment_cleared:' || v_obligation.id::text;
  if v_deal.stage = 'completed'::public.cosign_deal_stage then
    select * into v_entry from cosign_private.creator_wallet_ledger_entries entry
    where entry.source_key = v_source_key;
    if v_entry.id is null then return false; end if;
    if v_entry.owner_user_id <> v_deal.creator_user_id
        or v_entry.currency_code <> v_obligation.currency_code
        or v_entry.amount_minor <> v_obligation.amount_minor
        or v_entry.entry_type <> 'creator_payment'
        or v_entry.deal_id <> v_deal.id then
      raise exception 'creator_payment_ledger_conflict' using errcode = '23505';
    end if;
    return true;
  end if;

  insert into cosign_private.creator_wallet_ledger_entries (
    owner_user_id, currency_code, amount_minor, entry_type, source_key, deal_id
  ) values (
    v_deal.creator_user_id, v_obligation.currency_code, v_obligation.amount_minor,
    'creator_payment', v_source_key, v_deal.id
  ) on conflict (source_key) do nothing;
  get diagnostics v_inserted = row_count;
  if v_inserted = 0 then
    select * into v_entry from cosign_private.creator_wallet_ledger_entries entry
    where entry.source_key = v_source_key;
    if v_entry.id is null
        or v_entry.owner_user_id <> v_deal.creator_user_id
        or v_entry.currency_code <> v_obligation.currency_code
        or v_entry.amount_minor <> v_obligation.amount_minor
        or v_entry.entry_type <> 'creator_payment'
        or v_entry.deal_id <> v_deal.id then
      raise exception 'creator_payment_ledger_conflict' using errcode = '23505';
    end if;
  end if;

  select count(*)::integer into v_cycle_count
  from cosign_private.resolve_supported_deal_payment_cycles(
    v_contract.commercial_terms, v_deal.id
  );
  if v_cycle_count = 0 then
    return false;
  end if;
  if (
    select count(*) from public.deal_payment_obligations obligation
    where obligation.deal_id = v_deal.id
      and obligation.contract_version = v_obligation.contract_version
  ) <> v_cycle_count then
    if v_deal.stage = 'in_progress'::public.cosign_deal_stage
        and v_obligation.payment_cycle_schedule <> 'on_completion' then
      return true;
    end if;
    raise exception 'creator_payment_cycles_incomplete' using errcode = '55000';
  end if;
  if v_deal.stage = 'in_progress'::public.cosign_deal_stage then
    return true;
  end if;
  if exists (
    select 1 from public.deal_payment_obligations obligation
    where obligation.deal_id = v_deal.id
      and obligation.contract_version = v_obligation.contract_version
      and obligation.funding_status <> 'cleared'
  ) then
    return true;
  end if;

  update public.deals deal set stage = 'completed'::public.cosign_deal_stage
  where deal.id = v_deal.id and deal.stage in ('payment_due', 'payment_in_progress');
  if not found then
    raise exception 'creator_payment_deal_completion_conflict' using errcode = '40001';
  end if;
  update public.contract_versions contract set
    state = 'completed_archive'::public.cosign_contract_state
  where contract.deal_id = v_deal.id
    and contract.version = v_obligation.contract_version
    and contract.state = 'signed'::public.cosign_contract_state;
  if not found then
    raise exception 'creator_payment_contract_archive_conflict' using errcode = '40001';
  end if;
  return true;
end;
$$;
revoke all on function cosign_private.credit_cleared_creator_payment(uuid)
  from public, anon, authenticated, service_role;

-- The reservation and quote still return the existing provider-neutral shape,
-- but validate the exact installment represented by the obligation.
do $$
declare
  v_function regprocedure;
  v_definition text;
  v_pattern text :=
    'cosign_private[.]resolve_supported_deal_payment_terms[[:space:]]*[(][[:space:]]*v_contract[.]commercial_terms[[:space:]]*[)]';
  v_replacement text :=
    'cosign_private.resolve_supported_deal_payment_cycle(v_contract.commercial_terms, v_deal.id, v_obligation.installment_sequence)';
  v_matches integer;
begin
  foreach v_function in array array[
    'public.begin_my_stripe_test_payment_intent(uuid)'::regprocedure,
    'cosign_private.quote_my_stripe_test_payment_intent_unverified(uuid)'::regprocedure
  ] loop
    v_definition := pg_catalog.pg_get_functiondef(v_function);
    v_matches := (
      pg_catalog.length(v_definition)
      - pg_catalog.length(pg_catalog.regexp_replace(v_definition, v_pattern, '', 'g'))
    );
    if v_matches = 0 then
      raise exception 'deal_payment_cycle_quote_migration_definition_mismatch';
    end if;
    v_definition := pg_catalog.regexp_replace(v_definition, v_pattern, v_replacement, 'g');
    execute v_definition;
  end loop;
end;
$$;

-- Preflight and the legacy report/cancel actions consistently address the
-- earliest outstanding cycle; retries still resolve through their persisted
-- request-to-obligation binding.
do $$
declare
  v_definition text;
  v_pattern text :=
    'select[[:space:]]*[*][[:space:]]*into[[:space:]]+v_obligation[[:space:]]+from[[:space:]]+public[.]deal_payment_obligations[[:space:]]+obligation[[:space:]]+where[[:space:]]+obligation[.]deal_id[[:space:]]*=[[:space:]]*p_deal_id[[:space:]]*;';
  v_replacement text :=
    'select * into v_obligation from public.deal_payment_obligations obligation where obligation.deal_id = p_deal_id and obligation.contract_version = v_deal.current_contract_version order by (obligation.funding_status = ''cleared'') asc, obligation.installment_sequence asc limit 1;';
  v_terms_pattern text :=
    'select[[:space:]]+terms[.]is_supported,[[:space:]]*terms[.]amount_minor,[[:space:]]*terms[.]currency_code[[:space:]]+into[[:space:]]+v_terms_supported,[[:space:]]*v_amount,[[:space:]]*v_currency[[:space:]]+from[[:space:]]+cosign_private[.]resolve_supported_deal_payment_terms[[:space:]]*[(][[:space:]]*v_contract[.]commercial_terms[[:space:]]*[)][[:space:]]+terms;';
  v_terms_replacement text :=
    'select exists (select 1 from cosign_private.resolve_supported_deal_payment_cycles(v_contract.commercial_terms, v_deal.id)), case when exists (select 1 from cosign_private.resolve_supported_deal_payment_cycles(v_contract.commercial_terms, v_deal.id)) then (v_contract.commercial_terms ->> ''flat_pay_minor'')::bigint else null end, case when exists (select 1 from cosign_private.resolve_supported_deal_payment_cycles(v_contract.commercial_terms, v_deal.id)) then v_contract.commercial_terms ->> ''currency_code'' else null end into v_terms_supported, v_amount, v_currency;';
  v_matches integer;
begin
  v_definition := pg_catalog.pg_get_functiondef(
    'public.get_deal_payment_preflight(uuid)'::regprocedure
  );
  v_matches := (
    pg_catalog.length(v_definition)
    - pg_catalog.length(pg_catalog.regexp_replace(v_definition, v_pattern, '', 'g'))
  );
  if v_matches = 0 then
    raise exception 'deal_payment_cycle_preflight_migration_definition_mismatch';
  end if;
  v_definition := pg_catalog.regexp_replace(v_definition, v_pattern, v_replacement, 'g');
  v_matches := pg_catalog.length(v_definition)
    - pg_catalog.length(pg_catalog.regexp_replace(v_definition, v_terms_pattern, '', 'g'));
  if v_matches = 0 then
    raise exception 'deal_payment_cycle_terms_preflight_migration_definition_mismatch';
  end if;
  v_definition := pg_catalog.regexp_replace(v_definition, v_terms_pattern, v_terms_replacement, 'g');
  execute v_definition;
end;
$$;

create function public.list_deal_payment_cycles(p_deal_id uuid)
returns table (
  deal_id uuid,
  contract_version integer,
  installment_sequence integer,
  installment_count integer,
  payment_schedule text,
  due_on date,
  amount_minor bigint,
  currency_code text,
  contract_total_amount_minor bigint,
  obligation_id uuid,
  funding_status text,
  submission_status text,
  payment_version integer,
  deliverable_count integer,
  approved_deliverable_count integer,
  cycle_state text
)
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_deal public.deals%rowtype;
  v_contract public.contract_versions%rowtype;
  v_cycle record;
  v_obligation public.deal_payment_obligations%rowtype;
  v_cycle_count integer;
  v_contract_total bigint;
  v_approved_count integer;
  v_state text;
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
  select contract.* into v_contract from public.contract_versions contract
  where contract.deal_id = v_deal.id and contract.version = v_deal.current_contract_version
    and contract.state in (
      'signed'::public.cosign_contract_state,
      'completed_archive'::public.cosign_contract_state
    ) and contract.signed_at is not null and contract.legal_template_version is not null;
  if v_contract.deal_id is null then
    return;
  end if;
  select count(*)::integer, coalesce(sum(cycle.amount_minor), 0)::bigint
    into v_cycle_count, v_contract_total
  from cosign_private.resolve_supported_deal_payment_cycles(
    v_contract.commercial_terms, v_deal.id
  ) cycle;
  if coalesce(v_cycle_count, 0) = 0 then return; end if;

  for v_cycle in
    select cycle.* from cosign_private.resolve_supported_deal_payment_cycles(
      v_contract.commercial_terms, v_deal.id
    ) cycle order by cycle.installment_sequence
  loop
    select obligation.* into v_obligation
    from public.deal_payment_obligations obligation
    where obligation.deal_id = v_deal.id
      and obligation.contract_version = v_contract.version
      and obligation.installment_sequence = v_cycle.installment_sequence;
    select count(*)::integer into v_approved_count
    from unnest(v_cycle.deliverable_ids) assigned(id)
    join public.deal_deliverables item
      on item.id = assigned.id and item.deal_id = v_deal.id
      and item.state = 'approved';

    v_state := case
      when v_deal.stage = 'brand_dispute'::public.cosign_deal_stage then 'disputed'
      when v_obligation.id is not null and (
        v_obligation.amount_minor <> v_cycle.amount_minor
        or v_obligation.currency_code <> v_cycle.currency_code
        or v_obligation.installment_due_on is distinct from v_cycle.installment_due_on
        or v_obligation.payment_cycle_schedule is distinct from
          coalesce(v_contract.commercial_terms #>> '{draft_terms,payment_schedule}', 'on_completion')
        or v_obligation.deliverable_ids is distinct from v_cycle.deliverable_ids
      ) then 'payment_setup'
      when v_obligation.id is null and v_deal.stage in (
        'payment_due'::public.cosign_deal_stage,
        'payment_in_progress'::public.cosign_deal_stage
      ) then 'payment_setup'
      when v_obligation.id is null and v_approved_count = pg_catalog.cardinality(v_cycle.deliverable_ids)
        then 'awaiting_approval'
      when v_obligation.id is null then 'work_in_progress'
      when v_obligation.funding_status = 'cleared' then 'paid'
      when v_obligation.funding_status = 'received' then 'processing'
      when v_obligation.funding_status = 'returned' then 'returned'
      when v_cycle.installment_due_on is not null and v_cycle.installment_due_on >
        (pg_catalog.clock_timestamp() at time zone 'UTC')::date
        then 'scheduled'
      when v_approved_count < pg_catalog.cardinality(v_cycle.deliverable_ids)
        then 'work_in_progress'
      else 'payment_due'
    end;
    return query select v_deal.id, v_contract.version,
      v_cycle.installment_sequence, v_cycle_count,
      coalesce(v_contract.commercial_terms #>> '{draft_terms,payment_schedule}', 'on_completion'),
      v_cycle.installment_due_on, v_cycle.amount_minor, v_cycle.currency_code,
      v_contract_total,
      v_obligation.id, v_obligation.funding_status, v_obligation.submission_status,
      v_obligation.version, pg_catalog.cardinality(v_cycle.deliverable_ids),
      v_approved_count, v_state;
  end loop;
end;
$$;
revoke all on function public.list_deal_payment_cycles(uuid) from public, anon;
grant execute on function public.list_deal_payment_cycles(uuid) to authenticated;

-- Do not create a PaymentIntent or fee quote before its signed due date.
do $$
declare
  v_function regprocedure;
  v_definition text;
  v_pattern text :=
    'select[[:space:]]*[*][[:space:]]*into[[:space:]]+v_contract[[:space:]]+from[[:space:]]+public[.]contract_versions[[:space:]]+contract[[:space:]]+where[[:space:]]+contract[.]deal_id[[:space:]]*=[[:space:]]*v_deal[.]id[[:space:]]+and[[:space:]]+contract[.]version[[:space:]]*=[[:space:]]*v_obligation[.]contract_version';
  v_replacement text :=
    'if v_obligation.installment_due_on is not null and v_obligation.installment_due_on > (pg_catalog.clock_timestamp() at time zone ''UTC'')::date then raise exception ''payment_cycle_not_due'' using errcode = ''55000''; end if; if exists (select 1 from unnest(v_obligation.deliverable_ids) assigned(id) left join public.deal_deliverables item on item.id = assigned.id and item.deal_id = v_deal.id where item.id is null or item.state <> ''approved'') then raise exception ''payment_cycle_work_not_approved'' using errcode = ''55000''; end if; select * into v_contract from public.contract_versions contract where contract.deal_id = v_deal.id and contract.version = v_obligation.contract_version';
  v_stage_pattern text :=
    'v_deal[.]stage[[:space:]]*<>[[:space:]]*''payment_due''::public[.]cosign_deal_stage';
  v_stage_replacement text :=
    'not (v_deal.stage in (''payment_due''::public.cosign_deal_stage, ''payment_in_progress''::public.cosign_deal_stage) or (v_obligation.payment_cycle_schedule <> ''on_completion'' and v_deal.stage = ''in_progress''::public.cosign_deal_stage))';
  v_matches integer;
begin
  foreach v_function in array array[
    'public.begin_my_stripe_test_payment_intent(uuid)'::regprocedure,
    'cosign_private.quote_my_stripe_test_payment_intent_unverified(uuid)'::regprocedure
  ] loop
    v_definition := pg_catalog.pg_get_functiondef(v_function);
    v_matches := pg_catalog.length(v_definition)
      - pg_catalog.length(pg_catalog.regexp_replace(v_definition, v_pattern, '', 'g'));
    if v_matches = 0 then
      raise exception 'deal_payment_cycle_due_date_migration_definition_mismatch';
    end if;
    v_definition := pg_catalog.regexp_replace(v_definition, v_pattern, v_replacement, 'g');
    v_matches := pg_catalog.length(v_definition)
      - pg_catalog.length(pg_catalog.regexp_replace(v_definition, v_stage_pattern, '', 'g'));
    if v_matches = 0 then
      raise exception 'deal_payment_cycle_stage_migration_definition_mismatch';
    end if;
    v_definition := pg_catalog.regexp_replace(v_definition, v_stage_pattern, v_stage_replacement, 'g');
    execute v_definition;
  end loop;
end;
$$;

create or replace function cosign_private.require_supported_payment_terms_to_send()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_cycle_count integer;
begin
  if old.state <> 'draft_generated'::public.cosign_contract_state
      or new.state <> 'sent'::public.cosign_contract_state then
    return new;
  end if;
  select count(*)::integer into v_cycle_count
  from cosign_private.resolve_supported_deal_payment_cycles(new.commercial_terms, new.deal_id);
  if coalesce(v_cycle_count, 0) = 0 then
    raise exception 'unsupported_contract_payment_terms' using errcode = '55000';
  end if;
  return new;
end;
$$;
revoke all on function cosign_private.require_supported_payment_terms_to_send()
  from public, anon, authenticated;

comment on function cosign_private.resolve_supported_deal_payment_cycles(jsonb, uuid) is
  'Resolves an exact signed schedule into immutable per-cycle amounts, due dates, and deal-pinned deliverables; unsupported or incomplete schedules return no rows.';
comment on function cosign_private.require_supported_payment_terms_to_send() is
  'Allows only signed payment schedules that resolve exactly to the immutable installment and deliverable cycle model.';

commit;
