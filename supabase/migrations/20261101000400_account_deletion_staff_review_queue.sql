-- Give explicitly provisioned, MFA-verified staff a minimal, audited view of
-- deletion requests that have been confirmed by their owners. This queue is
-- visibility only: it cannot approve a request, schedule work, or erase data.

alter table cosign_private.staff_capabilities
  drop constraint if exists staff_capabilities_capability_check;
alter table cosign_private.staff_capabilities
  add constraint staff_capabilities_capability_check
  check (capability in (
    'creator_safety_reports:review',
    'support_tickets:review',
    'product_analytics:read',
    'account_deletion:review'
  ));

create function public.list_account_deletion_review_queue(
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
  eligible boolean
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
      request.requested_at, request.confirmed_at, request.cancellation_deadline_at
    from cosign_private.account_deletion_requests request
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
    eligible := coalesce((v_preflight ->> 'eligible')::boolean, false);
    v_count := v_count + 1;
    return next;
  end loop;

  insert into public.audit_events (
    actor_user_id, action, subject_type, subject_id, request_id, details
  ) values (
    v_actor, 'account_deletion_review_queue_read', 'account_deletion_review_queue',
    v_page_id, v_page_id,
    pg_catalog.jsonb_build_object('result_count', v_count)
  );
end;
$$;
revoke all on function public.list_account_deletion_review_queue(timestamptz, uuid, integer)
  from public, anon, authenticated;
grant execute on function public.list_account_deletion_review_queue(timestamptz, uuid, integer)
  to authenticated;
comment on function public.list_account_deletion_review_queue(timestamptz, uuid, integer) is
  'Lists only owner-confirmed deletion requests for explicitly provisioned MFA staff; returns no identity or message content and never authorizes or performs deletion.';
