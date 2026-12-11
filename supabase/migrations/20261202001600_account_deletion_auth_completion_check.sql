-- An Auth API response alone cannot prove that the account was removed.
create or replace function public.complete_account_deletion_erasure(
  p_request_id uuid,
  p_lease_token uuid
)
returns boolean
language plpgsql security definer set search_path = ''
as $$
declare
  v_request cosign_private.account_deletion_requests%rowtype;
  v_now timestamptz;
begin
  if auth.role() is distinct from 'service_role' then
    raise exception 'account_deletion_worker_required' using errcode = '42501';
  end if;
  if p_request_id is null or p_lease_token is null then
    raise exception 'invalid_account_deletion_worker_request' using errcode = '22023';
  end if;

  select * into v_request
    from cosign_private.account_deletion_requests request
    where request.request_id = p_request_id
    for update;
  if not found then
    raise exception 'account_deletion_worker_lease_lost' using errcode = '55000';
  end if;
  if v_request.status = 'completed' and v_request.erasure_phase = 'complete' then
    return true;
  end if;

  v_now := pg_catalog.clock_timestamp();
  if v_request.status is distinct from 'processing'
      or v_request.erasure_phase is distinct from 'auth'
      or v_request.relational_redaction_completed_at is null
      or v_request.owner_user_id is not null
      or v_request.erasure_subject_user_id is null
      or v_request.worker_lease_token is distinct from p_lease_token
      or v_request.worker_lease_until is null
      or v_request.worker_lease_until <= v_now then
    raise exception 'account_deletion_worker_lease_lost' using errcode = '55000';
  end if;

  if exists (select 1 from auth.users where id = v_request.erasure_subject_user_id) then
    return false;
  end if;

  update cosign_private.account_deletion_requests request
    set status = 'completed',
        erasure_phase = 'complete',
        erasure_subject_user_id = null,
        completed_at = v_now,
        worker_lease_until = null,
        worker_lease_token = null,
        last_error_code = null
    where request.request_id = p_request_id;

  insert into public.audit_events (
    actor_user_id, action, subject_type, subject_id, request_id, details
  ) values (
    null, 'account_deletion_completed', 'account_deletion_request',
    p_request_id, p_request_id,
    pg_catalog.jsonb_build_object('status', 'completed')
  );
  return true;
end;
$$;

comment on function public.complete_account_deletion_erasure(uuid, uuid) is
  'Finalizes the exact leased request when its Auth user is absent. Returns false while the Auth user still exists so the worker can retry.';
