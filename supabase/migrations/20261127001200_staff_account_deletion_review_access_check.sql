-- Verify the capability for an open staff queue without reading or auditing a page.
create function public.can_review_account_deletion_requests()
returns boolean
language plpgsql stable security definer set search_path = ''
as $$
begin
  perform cosign_private.require_staff_capability('account_deletion:review');
  return true;
exception when insufficient_privilege then
  return false;
end;
$$;

revoke all on function public.can_review_account_deletion_requests() from public, anon, authenticated;
grant execute on function public.can_review_account_deletion_requests() to authenticated;

-- Name the constraint explicitly because request_id is also an output variable.
create or replace function public.acknowledge_account_deletion_request_review(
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
    on conflict on constraint account_deletion_review_acknowledgements_pkey do nothing;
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
