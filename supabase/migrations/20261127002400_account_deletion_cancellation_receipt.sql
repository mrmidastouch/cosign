-- Recover the exact owner-scoped deletion request projection after a client
-- lost a cancellation response or needs to resolve the saved request state.
create or replace function public.get_my_account_deletion_cancellation_receipt(
  p_request_id uuid
)
returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_actor uuid := auth.uid();
  v_request cosign_private.account_deletion_requests%rowtype;
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_request_id is null then
    raise exception 'account_deletion_cancellation_unavailable' using errcode = '42501';
  end if;

  select * into v_request
  from cosign_private.account_deletion_requests request
  where request.owner_user_id = v_actor
    and request.request_id = p_request_id;
  if not found then
    raise exception 'account_deletion_cancellation_unavailable' using errcode = '42501';
  end if;

  return pg_catalog.jsonb_build_object(
    'request_id', v_request.request_id,
    'status', v_request.status,
    'cancelled_at', v_request.cancelled_at
  );
end;
$$;
revoke all on function public.get_my_account_deletion_cancellation_receipt(uuid)
  from public, anon, authenticated, service_role;
grant execute on function public.get_my_account_deletion_cancellation_receipt(uuid)
  to authenticated;
comment on function public.get_my_account_deletion_cancellation_receipt(uuid) is
  'Returns only the signed-in owner’s exact historical request ID, state, and cancellation time; other owners and missing requests are unavailable, and the read performs no mutation.';
