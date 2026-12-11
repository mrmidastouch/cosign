create or replace function public.get_my_account_deletion_status()
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_status jsonb;
  v_acknowledged_at timestamptz;
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;

  v_status := cosign_private.account_deletion_status_for(v_actor);

  select acknowledgement.acknowledged_at into v_acknowledged_at
    from cosign_private.account_deletion_requests request
    join cosign_private.account_deletion_review_acknowledgements acknowledgement
      on acknowledgement.request_id = request.request_id
    where request.owner_user_id = v_actor
      and request.request_id = (v_status #>> '{request,request_id}')::uuid
      and request.status = 'confirmed_pending_review'
      and request.cancellation_deadline_at is null
      and acknowledgement.acknowledged_at >= request.confirmed_at;

  if v_acknowledged_at is null then
    return v_status;
  end if;

  return pg_catalog.jsonb_set(v_status, '{request,staff_review_acknowledged_at}',
    pg_catalog.to_jsonb(v_acknowledged_at));
end;
$$;

revoke all on function public.get_my_account_deletion_status()
  from public, anon, authenticated, service_role;
grant execute on function public.get_my_account_deletion_status() to authenticated;

comment on function public.get_my_account_deletion_status() is
  'Returns the signed-in owner’s current deletion request and, for a deadline-free confirmed request, when staff acknowledged reading it.';
