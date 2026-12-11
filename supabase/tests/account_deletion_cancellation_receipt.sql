-- Disposable rollback-only regression for recovery of a lost cancellation
-- response after a newer deletion request has become the owner's current one.
begin;

insert into auth.users (id, email, created_at, updated_at, confirmed_at)
values
  ('00000000-0000-4000-8000-000000009951', 'cancel-receipt-owner@example.test', now(), now(), now()),
  ('00000000-0000-4000-8000-000000009952', 'cancel-receipt-other@example.test', now(), now(), now());

select pg_catalog.set_config('request.jwt.claim.sub',
  '00000000-0000-4000-8000-000000009951', true);
select pg_catalog.set_config('request.jwt.claim.role', 'authenticated', true);
set local role authenticated;

do $$
declare
  v_first_request constant uuid := '00000000-0000-4000-8000-000000009953';
  v_new_request constant uuid := '00000000-0000-4000-8000-000000009954';
  v_missing_request constant uuid := '00000000-0000-4000-8000-000000009955';
  v_expected_cancelled_at timestamptz := pg_catalog.transaction_timestamp();
  v_request jsonb;
  v_latest jsonb;
  v_receipt jsonb;
  v_receipt_retry jsonb;
  v_pending_receipt jsonb;
  v_denied boolean;
begin
  v_request := public.request_my_account_deletion(v_first_request);
  if v_request #>> '{request,request_id}' <> v_first_request::text
      or v_request #>> '{request,status}' <> 'requested' then
    raise exception 'first deletion request was not created';
  end if;

  -- The client loses the cancellation response. Do not retain it; a newer
  -- request becomes current before the original receipt is recovered.
  perform public.cancel_my_account_deletion(v_first_request);
  v_request := public.request_my_account_deletion(v_new_request);
  if v_request #>> '{request,request_id}' <> v_new_request::text
      or v_request #>> '{request,status}' <> 'requested' then
    raise exception 'a new deletion request did not start after cancellation';
  end if;

  v_latest := public.get_my_account_deletion_status();
  if v_latest #>> '{request,request_id}' <> v_new_request::text
      or v_latest #>> '{request,status}' <> 'requested' then
    raise exception 'current deletion status did not advance to the newer request';
  end if;

  v_receipt := public.get_my_account_deletion_cancellation_receipt(v_first_request);
  v_receipt_retry := public.get_my_account_deletion_cancellation_receipt(v_first_request);
  if v_receipt <> v_receipt_retry
      or (select pg_catalog.count(*) from pg_catalog.jsonb_object_keys(v_receipt)) <> 3
      or not (v_receipt ?& array['request_id', 'status', 'cancelled_at']::text[])
      or v_receipt ->> 'request_id' <> v_first_request::text
      or v_receipt ->> 'status' <> 'cancelled'
      or (v_receipt ->> 'cancelled_at')::timestamptz <> v_expected_cancelled_at then
    raise exception 'historical cancellation receipt was incomplete or did not preserve its exact state: %', v_receipt;
  end if;

  v_pending_receipt := public.get_my_account_deletion_cancellation_receipt(v_new_request);
  if v_pending_receipt ->> 'request_id' <> v_new_request::text
      or v_pending_receipt ->> 'status' <> 'requested'
      or v_pending_receipt -> 'cancelled_at' is distinct from 'null'::jsonb then
    raise exception 'exact owner pending request receipt did not preserve its pending state: %', v_pending_receipt;
  end if;

  -- A nonexistent ID and another owner's cancelled request both collapse to
  -- the same unavailable response.
  v_denied := false;
  begin
    perform public.get_my_account_deletion_cancellation_receipt(v_missing_request);
  exception when insufficient_privilege then
    if sqlerrm = 'account_deletion_cancellation_unavailable' then
      v_denied := true;
    else
      raise;
    end if;
  end;
  if not v_denied then
    raise exception 'missing deletion request did not return the unavailable error';
  end if;

  perform pg_catalog.set_config('request.jwt.claim.sub',
    '00000000-0000-4000-8000-000000009952', true);
  v_denied := false;
  begin
    perform public.get_my_account_deletion_cancellation_receipt(v_first_request);
  exception when insufficient_privilege then
    if sqlerrm = 'account_deletion_cancellation_unavailable' then
      v_denied := true;
    else
      raise;
    end if;
  end;
  if not v_denied then
    raise exception 'another owner read the cancelled deletion receipt';
  end if;

  if not has_function_privilege(
      'authenticated',
      'public.get_my_account_deletion_cancellation_receipt(uuid)', 'execute')
      or has_function_privilege(
        'anon', 'public.get_my_account_deletion_cancellation_receipt(uuid)', 'execute')
      or has_function_privilege(
        'service_role', 'public.get_my_account_deletion_cancellation_receipt(uuid)', 'execute') then
    raise exception 'cancellation receipt execution grants are not authenticated-only';
  end if;
end;
$$;
reset role;

-- The receipt is a stable read: only the normal request/cancellation events
-- exist, and the original and newer request rows retain their exact states.
do $$
begin
  if (select pg_catalog.count(*) from cosign_private.account_deletion_requests
      where owner_user_id = '00000000-0000-4000-8000-000000009951') <> 2
      or not exists (
        select 1 from cosign_private.account_deletion_requests
        where request_id = '00000000-0000-4000-8000-000000009953'
          and owner_user_id = '00000000-0000-4000-8000-000000009951'
          and status = 'cancelled' and cancelled_at = pg_catalog.transaction_timestamp()
      )
      or not exists (
        select 1 from cosign_private.account_deletion_requests
        where request_id = '00000000-0000-4000-8000-000000009954'
          and owner_user_id = '00000000-0000-4000-8000-000000009951'
          and status = 'requested' and cancelled_at is null
      )
      or (select pg_catalog.count(*) from public.audit_events
        where request_id in (
          '00000000-0000-4000-8000-000000009953',
          '00000000-0000-4000-8000-000000009954'
        ) and action in (
          'account_deletion_requested', 'account_deletion_cancelled'
        )) <> 3 then
    raise exception 'cancellation receipt read changed request history or wrote an extra audit event';
  end if;
end;
$$;

-- Even with an owner ID claim present, anon cannot execute the receipt RPC.
select pg_catalog.set_config('request.jwt.claim.sub',
  '00000000-0000-4000-8000-000000009951', true);
select pg_catalog.set_config('request.jwt.claim.role', 'anon', true);
set local role anon;
do $$
declare
  v_denied boolean := false;
begin
  begin
    perform public.get_my_account_deletion_cancellation_receipt(
      '00000000-0000-4000-8000-000000009953'
    );
  exception when insufficient_privilege then
    v_denied := true;
  end;
  if not v_denied then
    raise exception 'anon executed the authenticated cancellation receipt RPC';
  end if;
end;
$$;
reset role;

rollback;
select 'account_deletion_cancellation_receipt PASS' as result;
