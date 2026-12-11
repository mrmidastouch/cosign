-- Store dated installment allocations in an immutable private draft version.
-- This only prepares exact terms for Brand review; existing send/settlement
-- gates still reject schedules the one-obligation payment model cannot serve.

begin;

create table cosign_private.brand_contract_draft_payment_plan_requests (
  actor_user_id uuid not null references auth.users (id) on delete restrict,
  request_id uuid not null,
  deal_id uuid not null references public.deals (id) on delete restrict,
  expected_version integer not null check (expected_version > 0),
  payment_schedule text not null check (payment_schedule in (
    'weekly', 'biweekly', 'monthly', 'on_completion'
  )),
  payment_installments jsonb not null check (
    pg_catalog.jsonb_typeof(payment_installments) = 'array'
    and pg_catalog.jsonb_array_length(payment_installments) <= 52
  ),
  additional_terms text check (additional_terms is null or (
    additional_terms = pg_catalog.btrim(additional_terms)
    and char_length(additional_terms) between 1 and 5000
  )),
  resulting_version integer not null check (resulting_version > expected_version),
  created_at timestamptz not null default now(),
  primary key (actor_user_id, request_id),
  foreign key (deal_id, resulting_version)
    references public.contract_versions (deal_id, version) on delete restrict
);
alter table cosign_private.brand_contract_draft_payment_plan_requests
  enable row level security;
revoke all on cosign_private.brand_contract_draft_payment_plan_requests
  from public, anon, authenticated;

create function public.save_brand_contract_draft_payment_plan(
  p_deal_id uuid,
  p_expected_version integer,
  p_request_id uuid,
  p_payment_schedule text,
  p_payment_installments jsonb,
  p_additional_terms text
)
returns table (
  deal_id uuid,
  contract_version integer,
  contract_state public.cosign_contract_state,
  payment_schedule text,
  payment_installments jsonb,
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
  v_prior cosign_private.brand_contract_draft_payment_plan_requests%rowtype;
  v_result public.contract_versions%rowtype;
  v_schedule text := p_payment_schedule;
  v_installments jsonb := p_payment_installments;
  v_additional_terms text := nullif(pg_catalog.btrim(p_additional_terms), '');
  v_count integer;
  v_sequence integer := 0;
  v_item jsonb;
  v_sequence_text text;
  v_amount_text text;
  v_due_text text;
  v_deliverable_json jsonb;
  v_deliverable_id uuid;
  v_cycle_deliverable_ids uuid[];
  v_assigned_deliverable_ids uuid[] := array[]::uuid[];
  v_amount bigint;
  v_total bigint := 0;
  v_flat_pay_minor bigint;
  v_first_due date;
  v_due date;
  v_expected_due date;
  v_next_version integer;
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_deal_id is null or p_expected_version is null
      or p_expected_version < 1 or p_request_id is null
      or v_schedule is null
      or v_schedule not in ('weekly', 'biweekly', 'monthly', 'on_completion')
      or v_installments is null
      or pg_catalog.jsonb_typeof(v_installments) is distinct from 'array'
      or p_additional_terms is null
      or char_length(coalesce(v_additional_terms, '')) > 5000 then
    raise exception 'invalid_brand_contract_draft_request'
      using errcode = '22023';
  end if;

  if (v_schedule = 'on_completion' and pg_catalog.jsonb_array_length(v_installments) <> 0)
      or (v_schedule <> 'on_completion'
        and pg_catalog.jsonb_array_length(v_installments) not between 2 and 52) then
    raise exception 'invalid_brand_contract_payment_installments'
      using errcode = '22023';
  end if;

  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(
    v_actor::text || ':' || p_request_id::text, 0
  ));

  -- Re-check membership before looking up a retry so revoked Brand access
  -- applies immediately, including to previously completed request IDs.
  select deal.* into v_deal
  from public.deals deal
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

  select * into v_prior
  from cosign_private.brand_contract_draft_payment_plan_requests request
  where request.actor_user_id = v_actor and request.request_id = p_request_id;
  if v_prior.request_id is not null then
    if v_prior.deal_id <> p_deal_id
        or v_prior.expected_version <> p_expected_version
        or v_prior.payment_schedule <> v_schedule
        or v_prior.payment_installments is distinct from v_installments
        or v_prior.additional_terms is distinct from v_additional_terms then
      raise exception 'brand_contract_draft_request_conflict'
        using errcode = '23505';
    end if;
    select * into v_result from public.contract_versions contract
    where contract.deal_id = p_deal_id and contract.version = v_prior.resulting_version;
    if v_result.deal_id is null then
      raise exception 'brand_contract_draft_version_unavailable'
        using errcode = '55000';
    end if;
    return query select p_deal_id, v_result.version, v_result.state,
      v_prior.payment_schedule,
      coalesce(v_result.commercial_terms #> '{draft_terms,payment_installments}', '[]'::jsonb),
      v_result.commercial_terms #>> '{draft_terms,additional_terms}';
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

  if v_schedule <> 'on_completion' then
    if nullif(pg_catalog.btrim(coalesce(v_current.commercial_terms ->> 'commission_terms', '')), '') is not null
        or coalesce(v_current.commercial_terms ->> 'flat_pay_minor', '') !~ '^[0-9]{1,16}$' then
      raise exception 'unsupported_contract_payment_terms'
        using errcode = '55000';
    end if;
    v_flat_pay_minor := (v_current.commercial_terms ->> 'flat_pay_minor')::bigint;
    if v_flat_pay_minor <= 0 or v_flat_pay_minor > 9007199254740991 then
      raise exception 'unsupported_contract_payment_terms'
        using errcode = '55000';
    end if;

    v_count := pg_catalog.jsonb_array_length(v_installments);
    for v_item in
      select item.value
      from pg_catalog.jsonb_array_elements(v_installments) with ordinality as item(value, ordinal)
      order by item.ordinal
    loop
      v_sequence := v_sequence + 1;
      if pg_catalog.jsonb_typeof(v_item) is distinct from 'object' then
        raise exception 'invalid_brand_contract_payment_installments'
          using errcode = '22023';
      end if;
      if not (v_item ?& array[
            'sequence', 'amount_minor', 'due_on', 'deliverable_ids'
          ])
          or (v_item - 'sequence' - 'amount_minor' - 'due_on'
            - 'deliverable_ids') <> '{}'::jsonb then
        raise exception 'invalid_brand_contract_payment_installments'
          using errcode = '22023';
      end if;
      if pg_catalog.jsonb_typeof(v_item -> 'sequence') is distinct from 'number'
          or pg_catalog.jsonb_typeof(v_item -> 'amount_minor') is distinct from 'number'
          or pg_catalog.jsonb_typeof(v_item -> 'due_on') is distinct from 'string'
          or pg_catalog.jsonb_typeof(v_item -> 'deliverable_ids') is distinct from 'array'
          or pg_catalog.jsonb_array_length(v_item -> 'deliverable_ids') not between 1 and 50 then
        raise exception 'invalid_brand_contract_payment_installments'
          using errcode = '22023';
      end if;

      v_sequence_text := v_item ->> 'sequence';
      v_amount_text := v_item ->> 'amount_minor';
      v_due_text := v_item ->> 'due_on';
      if v_sequence_text !~ '^(0|[1-9][0-9]{0,1})$'
          or v_amount_text !~ '^[1-9][0-9]{0,15}$' then
        raise exception 'invalid_brand_contract_payment_installments'
          using errcode = '22023';
      end if;
      if v_sequence_text::integer <> v_sequence then
        raise exception 'invalid_brand_contract_payment_installments'
          using errcode = '22023';
      end if;
      v_amount := v_amount_text::bigint;
      if v_amount > 9007199254740991
          or v_total > 9007199254740991 - v_amount then
        raise exception 'invalid_brand_contract_payment_installments'
          using errcode = '22023';
      end if;
      v_total := v_total + v_amount;

      if v_due_text !~ '^\d{4}-\d{2}-\d{2}$' then
        raise exception 'invalid_brand_contract_payment_installments'
          using errcode = '22023';
      end if;
      begin
        v_due := v_due_text::date;
      exception when others then
        raise exception 'invalid_brand_contract_payment_installments'
          using errcode = '22023';
      end;
      if pg_catalog.to_char(v_due, 'YYYY-MM-DD') <> v_due_text then
        raise exception 'invalid_brand_contract_payment_installments'
          using errcode = '22023';
      end if;
      if v_sequence = 1 then
        v_first_due := v_due;
        -- Keep the database authoritative: clients constrain the date picker,
        -- but a direct RPC caller must not be able to save an already-due plan.
        if v_first_due < current_date then
          raise exception 'invalid_brand_contract_payment_installments'
            using errcode = '22023';
        end if;
      end if;
      v_expected_due := case v_schedule
        when 'weekly' then v_first_due + ((v_sequence - 1) * 7)
        when 'biweekly' then v_first_due + ((v_sequence - 1) * 14)
        when 'monthly' then (v_first_due::timestamp
          + pg_catalog.make_interval(months => (v_sequence - 1)))::date
      end;
      if v_due <> v_expected_due then
        raise exception 'invalid_brand_contract_payment_installments'
          using errcode = '22023';
      end if;
    end loop;
    if v_sequence <> v_count or v_total <> v_flat_pay_minor then
      raise exception 'invalid_brand_contract_payment_installments'
        using errcode = '22023';
    end if;

    -- Every payment cycle names the immutable deal-pinned work it covers.
    -- A deliverable may appear in multiple cycles, but every cycle must own at
    -- least one item and every pinned item must be represented somewhere.
    for v_item in
      select item.value
      from pg_catalog.jsonb_array_elements(v_installments) with ordinality as item(value, ordinal)
      order by item.ordinal
    loop
      v_cycle_deliverable_ids := array[]::uuid[];
      for v_deliverable_json in
        select deliverable.value
        from pg_catalog.jsonb_array_elements(v_item -> 'deliverable_ids') as deliverable(value)
      loop
        if pg_catalog.jsonb_typeof(v_deliverable_json) is distinct from 'string'
            or coalesce(v_deliverable_json #>> '{}', '') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
          raise exception 'invalid_brand_contract_payment_installments'
            using errcode = '22023';
        end if;
        v_deliverable_id := (v_deliverable_json #>> '{}')::uuid;
        if v_deliverable_id = any(v_cycle_deliverable_ids)
            or not exists (
              select 1 from public.deal_deliverables deliverable
              where deliverable.id = v_deliverable_id
                and deliverable.deal_id = v_deal.id
            ) then
          raise exception 'invalid_brand_contract_payment_installments'
            using errcode = '22023';
        end if;
        v_cycle_deliverable_ids := pg_catalog.array_append(
          v_cycle_deliverable_ids, v_deliverable_id
        );
        if not v_deliverable_id = any(v_assigned_deliverable_ids) then
          v_assigned_deliverable_ids := pg_catalog.array_append(
            v_assigned_deliverable_ids, v_deliverable_id
          );
        end if;
      end loop;
    end loop;
    if exists (
      select 1 from public.deal_deliverables deliverable
      where deliverable.deal_id = v_deal.id
        and not deliverable.id = any(v_assigned_deliverable_ids)
    ) or not exists (
      select 1 from public.deal_deliverables deliverable
      where deliverable.deal_id = v_deal.id
    ) then
      raise exception 'invalid_brand_contract_payment_installments'
        using errcode = '22023';
    end if;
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
        'payment_installments', v_installments,
        'additional_terms', v_additional_terms
      )
    ), null, v_actor
  );
  update public.deals set current_contract_version = v_next_version
    where id = v_deal.id;
  insert into cosign_private.brand_contract_draft_payment_plan_requests (
    actor_user_id, request_id, deal_id, expected_version, payment_schedule,
    payment_installments, additional_terms, resulting_version
  ) values (
    v_actor, p_request_id, v_deal.id, v_current.version, v_schedule,
    v_installments, v_additional_terms, v_next_version
  );
  insert into public.audit_events (
    actor_user_id, action, subject_type, subject_id, request_id, details
  ) values (
    v_actor, 'brand_contract_payment_plan_saved', 'deal', v_deal.id,
    p_request_id, pg_catalog.jsonb_build_object(
      'prior_version', v_current.version,
      'contract_version', v_next_version,
      'payment_schedule', v_schedule,
      'payment_count', pg_catalog.jsonb_array_length(v_installments),
      'additional_terms_length', char_length(coalesce(v_additional_terms, ''))
    )
  );

  return query select v_deal.id, v_next_version,
    'draft_generated'::public.cosign_contract_state,
    v_schedule, v_installments, v_additional_terms;
end;
$$;
revoke all on function public.save_brand_contract_draft_payment_plan(
  uuid, integer, uuid, text, jsonb, text
) from public, anon;
grant execute on function public.save_brand_contract_draft_payment_plan(
  uuid, integer, uuid, text, jsonb, text
) to authenticated;

comment on function public.save_brand_contract_draft_payment_plan(
  uuid, integer, uuid, text, jsonb, text
) is 'Saves immutable, private Brand draft terms with an exact installment allocation. Sending remains blocked until the payment settlement model supports installments.';

commit;
