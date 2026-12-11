-- Let an authorized operator acknowledge reading a confirmed deletion request.
-- This is an audit-only action: it never approves, schedules, or executes erasure.
begin;

create table cosign_private.account_deletion_review_acknowledgements (
  request_id uuid primary key
    references cosign_private.account_deletion_requests (request_id) on delete cascade,
  acknowledged_at timestamptz not null default pg_catalog.clock_timestamp()
);
alter table cosign_private.account_deletion_review_acknowledgements enable row level security;
revoke all on cosign_private.account_deletion_review_acknowledgements
  from public, anon, authenticated, service_role;
comment on table cosign_private.account_deletion_review_acknowledgements is
  'Staff-only internal acknowledgement that a confirmed request was read; it has no approval, scheduling, or erasure effect.';

create function public.acknowledge_account_deletion_request_review(
  p_request_id uuid
)
returns table (
  request_id uuid,
  acknowledged_at timestamptz,
  already_acknowledged boolean
)
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := cosign_private.require_staff_capability('account_deletion:review');
  v_status text;
  v_cancellation_deadline_at timestamptz;
  v_acknowledged_at timestamptz;
  v_inserted integer;
begin
  if p_request_id is null then
    raise exception 'invalid_account_deletion_review_acknowledgement'
      using errcode = '22023';
  end if;

  select request.status, request.cancellation_deadline_at
    into v_status, v_cancellation_deadline_at
    from cosign_private.account_deletion_requests request
    where request.request_id = p_request_id
    for update;
  if not found or v_status <> 'confirmed_pending_review'
      or v_cancellation_deadline_at is not null then
    raise exception 'account_deletion_request_not_reviewable'
      using errcode = '55000';
  end if;

  insert into cosign_private.account_deletion_review_acknowledgements (request_id)
    values (p_request_id)
    on conflict (request_id) do nothing;
  get diagnostics v_inserted = row_count;

  select acknowledgement.acknowledged_at
    into strict v_acknowledged_at
    from cosign_private.account_deletion_review_acknowledgements acknowledgement
    where acknowledgement.request_id = p_request_id;

  insert into public.audit_events (
    actor_user_id, action, subject_type, subject_id, details
  ) values (
    v_actor,
    case when v_inserted = 1
      then 'account_deletion_request_review_acknowledged'
      else 'account_deletion_request_review_acknowledgement_retried'
    end,
    'account_deletion_request', p_request_id,
    pg_catalog.jsonb_build_object(
      'status', v_status,
      'non_destructive', true,
      'already_acknowledged', v_inserted = 0
    )
  );

  request_id := p_request_id;
  acknowledged_at := v_acknowledged_at;
  already_acknowledged := v_inserted = 0;
  return next;
end;
$$;
revoke all on function public.acknowledge_account_deletion_request_review(uuid)
  from public, anon, authenticated;
grant execute on function public.acknowledge_account_deletion_request_review(uuid)
  to authenticated;
comment on function public.acknowledge_account_deletion_request_review(uuid) is
  'AAL2 staff capability action that records only that an operator reviewed an owner-confirmed, deadline-free deletion request; it cannot approve, schedule, or execute deletion.';

create function public.list_account_deletion_review_queue_with_acknowledgement(
  p_before_at timestamptz default null,
  p_before_id uuid default null,
  p_limit integer default 26
)
returns table (
  request_id uuid,
  status text,
  requested_at timestamptz,
  confirmed_at timestamptz,
  cancellation_deadline_at timestamptz,
  workspace_ownership_transfer_count integer,
  active_deal_count integer,
  unresolved_payment_count integer,
  open_safety_case_count integer,
  connected_social_account_count integer,
  unresolved_support_ticket_count integer,
  open_wallet_withdrawal_count integer,
  eligible boolean,
  reviewed_at timestamptz
)
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := cosign_private.require_staff_capability('account_deletion:review');
  v_row record;
  v_preflight jsonb;
  v_count integer := 0;
  v_page_id uuid := pg_catalog.gen_random_uuid();
begin
  if p_limit is null or p_limit < 1 or p_limit > 26
      or (p_before_at is null) <> (p_before_id is null) then
    raise exception 'invalid_account_deletion_review_page' using errcode = '22023';
  end if;

  for v_row in
    select request.request_id, request.owner_user_id, request.status,
      request.requested_at, request.confirmed_at, request.cancellation_deadline_at,
      acknowledgement.acknowledged_at
    from cosign_private.account_deletion_requests request
    left join cosign_private.account_deletion_review_acknowledgements acknowledgement
      on acknowledgement.request_id = request.request_id
    where request.status in ('confirmed_pending_review', 'scheduled', 'processing')
      and request.confirmed_at is not null
      and (p_before_at is null
        or (request.confirmed_at, request.request_id) < (p_before_at, p_before_id))
    order by request.confirmed_at desc, request.request_id desc
    limit p_limit
  loop
    v_preflight := cosign_private.account_deletion_preflight_for(v_row.owner_user_id);

    insert into public.audit_events (
      actor_user_id, action, subject_type, subject_id, details
    ) values (
      v_actor, 'account_deletion_request_viewed', 'account_deletion_request',
      v_row.request_id, pg_catalog.jsonb_build_object(
        'purpose', 'staff_privacy_review', 'status', v_row.status
      )
    );

    request_id := v_row.request_id;
    status := v_row.status;
    requested_at := v_row.requested_at;
    confirmed_at := v_row.confirmed_at;
    cancellation_deadline_at := v_row.cancellation_deadline_at;
    workspace_ownership_transfer_count :=
      coalesce((v_preflight ->> 'workspace_ownership_transfer_count')::integer, 0);
    active_deal_count := coalesce((v_preflight ->> 'active_deal_count')::integer, 0);
    unresolved_payment_count :=
      coalesce((v_preflight ->> 'unresolved_payment_count')::integer, 0);
    open_safety_case_count :=
      coalesce((v_preflight ->> 'open_safety_case_count')::integer, 0);
    connected_social_account_count :=
      coalesce((v_preflight ->> 'connected_social_account_count')::integer, 0);
    unresolved_support_ticket_count :=
      coalesce((v_preflight ->> 'unresolved_support_ticket_count')::integer, 0);
    open_wallet_withdrawal_count :=
      coalesce((v_preflight ->> 'open_wallet_withdrawal_count')::integer, 0);
    eligible := coalesce((v_preflight ->> 'eligible')::boolean, false);
    reviewed_at := v_row.acknowledged_at;
    v_count := v_count + 1;
    return next;
  end loop;

  insert into public.audit_events (
    actor_user_id, action, subject_type, subject_id, request_id, details
  ) values (
    v_actor, 'account_deletion_review_queue_read', 'account_deletion_review_queue',
    v_page_id, v_page_id, pg_catalog.jsonb_build_object('result_count', v_count)
  );
end;
$$;
revoke all on function public.list_account_deletion_review_queue_with_acknowledgement(
  timestamptz, uuid, integer
) from public, anon, authenticated;
grant execute on function public.list_account_deletion_review_queue_with_acknowledgement(
  timestamptz, uuid, integer
) to authenticated;
comment on function public.list_account_deletion_review_queue_with_acknowledgement(
  timestamptz, uuid, integer
) is
  'Lists owner-confirmed deletion requests with hold counts and an audit-only review acknowledgement; it returns no account identity and never authorizes deletion.';

commit;
