-- Disposable regression for authenticated iOS TikTok OAuth completion
-- readback. Provider values are synthetic, no network calls occur, and all
-- fixture writes are rolled back.
begin;

create function pg_temp.tiktok_receipt_state()
returns jsonb language sql stable as $$
  select pg_catalog.jsonb_build_object(
    'attempts', (select jsonb_agg(attempt order by attempt.state_hash) from cosign_private.tiktok_oauth_attempts attempt),
    'connections', (select jsonb_agg(connection order by connection.id)
      from public.creator_social_connections connection where connection.platform = 'tiktok'),
    'credentials', (select jsonb_agg(credential order by credential.connection_id)
      from cosign_private.tiktok_connection_credentials credential),
    'sync_schedule', (select jsonb_agg(schedule order by schedule.connection_id)
      from cosign_private.creator_performance_sync_schedule schedule),
    'audit_count', (select count(*) from public.audit_events),
    'progress_count', (select count(*) from cosign_private.creator_verified_progress_events),
    'credit_count', (select count(*) from cosign_private.creator_credit_ledger_entries),
    'credit_event_count', (select count(*) from cosign_private.creator_credit_ledger_events),
    'notifications_count', (select count(*) from public.in_app_notifications),
    'outbox_count', (select count(*) from cosign_private.notification_delivery_outbox)
  );
$$;

insert into auth.users (id, email, created_at, updated_at, confirmed_at)
values
  ('7f970000-0000-4000-8000-000000000001', 'tiktok-receipt-owner@example.test', now(), now(), now()),
  ('7f970000-0000-4000-8000-000000000002', 'tiktok-receipt-other@example.test', now(), now(), now());
insert into public.profiles (id, kind, handle, display_name, owner_user_id, published_at)
values
  ('7f980000-0000-4000-8000-000000000001', 'creator', 'tiktok-receipt-owner',
    'TikTok Receipt Owner', '7f970000-0000-4000-8000-000000000001', now()),
  ('7f980000-0000-4000-8000-000000000002', 'creator', 'tiktok-receipt-other',
    'TikTok Receipt Other', '7f970000-0000-4000-8000-000000000002', now());
insert into public.creator_accounts (user_id, profile_id, onboarding_state)
values
  ('7f970000-0000-4000-8000-000000000001', '7f980000-0000-4000-8000-000000000001', 'complete'),
  ('7f970000-0000-4000-8000-000000000002', '7f980000-0000-4000-8000-000000000002', 'complete');

select pg_catalog.set_config('request.jwt.claim.role', 'service_role', false);
select pg_catalog.set_config('request.jwt.claims', '{"role":"service_role"}', false);
set role service_role;
do $$
declare
  v_owner constant uuid := '7f970000-0000-4000-8000-000000000001';
  v_other constant uuid := '7f970000-0000-4000-8000-000000000002';
  v_completed_state constant text := pg_catalog.repeat('a', 64);
  v_pending_state constant text := pg_catalog.repeat('b', 64);
  v_processing_state constant text := pg_catalog.repeat('c', 64);
  v_failed_state constant text := pg_catalog.repeat('d', 64);
  v_cancelled_state constant text := pg_catalog.repeat('e', 64);
  v_web_state constant text := pg_catalog.repeat('f', 64);
  v_completed jsonb;
  v_connection_id uuid;
  v_claim_count integer;
begin
  perform public.create_tiktok_performance_oauth_attempt(v_completed_state, v_owner, 'ios', null);
  select count(*) into v_claim_count
    from public.claim_tiktok_oauth_attempt(v_completed_state, 'ios', v_owner);
  if v_claim_count <> 1 then raise exception 'completed iOS attempt did not claim exactly once'; end if;
  v_completed := public.store_tiktok_oauth_connection(
    v_completed_state, 'tiktok-receipt-provider-account', 'Receipt Fixture Account',
    pg_catalog.repeat('A', 48), 'abcdefghijklmnop', now() + interval '1 day',
    now() + interval '365 days', array['user.info.basic', 'video.list']
  );
  v_connection_id := (v_completed ->> 'id')::uuid;

  perform public.create_tiktok_performance_oauth_attempt(v_pending_state, v_owner, 'ios', v_connection_id);
  perform public.create_tiktok_performance_oauth_attempt(v_processing_state, v_owner, 'ios', v_connection_id);
  select count(*) into v_claim_count
    from public.claim_tiktok_oauth_attempt(v_processing_state, 'ios', v_owner);
  if v_claim_count <> 1 then raise exception 'processing iOS attempt did not claim exactly once'; end if;

  perform public.create_tiktok_performance_oauth_attempt(v_failed_state, v_owner, 'ios', v_connection_id);
  select count(*) into v_claim_count
    from public.claim_tiktok_oauth_attempt(v_failed_state, 'ios', v_owner);
  if v_claim_count <> 1 then raise exception 'failed iOS attempt did not claim exactly once'; end if;
  if not public.fail_tiktok_oauth_attempt(v_failed_state, 'connection_store_failed') then
    raise exception 'processing fixture attempt did not enter failed state';
  end if;

  perform public.create_tiktok_oauth_attempt(v_cancelled_state, v_owner, 'ios');
  if not public.cancel_tiktok_oauth_attempt(v_cancelled_state, v_owner) then
    raise exception 'pending fixture attempt did not enter cancelled state';
  end if;

  perform public.create_tiktok_oauth_attempt(v_web_state, v_other, 'web');
  perform pg_catalog.set_config('cosign.test.tiktok_receipt_connection_id', v_connection_id::text, true);
end;
$$;
reset role;

do $$
declare
  v_owner constant uuid := '7f970000-0000-4000-8000-000000000001';
  v_connection_id uuid := current_setting('cosign.test.tiktok_receipt_connection_id')::uuid;
  v_completed_at timestamptz;
  v_ownership_verified_at timestamptz;
begin
  select attempt.completed_at, connection.ownership_verified_at
    into v_completed_at, v_ownership_verified_at
    from cosign_private.tiktok_oauth_attempts attempt
    join public.creator_social_connections connection
      on connection.id = attempt.result_connection_id
      and connection.creator_user_id = attempt.creator_user_id
    where attempt.state_hash = pg_catalog.repeat('a', 64)
      and attempt.creator_user_id = v_owner
      and attempt.status = 'completed';
  if v_completed_at is null or v_ownership_verified_at is distinct from v_completed_at
      or not exists (
      select 1
      from public.creator_social_connections connection
      join cosign_private.tiktok_connection_credentials credentials
        on credentials.connection_id = connection.id
        and credentials.creator_user_id = connection.creator_user_id
      where connection.id = v_connection_id
        and connection.creator_user_id = v_owner
        and connection.platform = 'tiktok'
        and connection.state in ('connected', 'healthy', 'permission_limited')
        and not credentials.revocation_pending
        and credentials.granted_scopes = array['user.info.basic', 'video.list']::text[]
    ) then
    raise exception 'service-role OAuth fixture did not preserve active exact-scope completion evidence';
  end if;
  perform pg_catalog.set_config('cosign.test.tiktok_receipt_baseline', pg_temp.tiktok_receipt_state()::text, true);
end;
$$;

do $$
begin
  if not has_function_privilege(
      'authenticated',
      'public.get_my_tiktok_oauth_completion_receipt(text,text[],uuid)', 'execute'
    ) then
    raise exception 'authenticated cannot read its TikTok OAuth completion receipt';
  end if;
  if has_function_privilege(
      'anon', 'public.get_my_tiktok_oauth_completion_receipt(text,text[],uuid)', 'execute'
    ) or has_function_privilege(
      'service_role', 'public.get_my_tiktok_oauth_completion_receipt(text,text[],uuid)', 'execute'
    ) then
    raise exception 'TikTok OAuth completion receipt is granted outside the authenticated client';
  end if;
  if has_table_privilege('authenticated', 'cosign_private.tiktok_oauth_attempts', 'select')
      or has_table_privilege('anon', 'cosign_private.tiktok_oauth_attempts', 'select')
      or has_table_privilege('service_role', 'cosign_private.tiktok_oauth_attempts', 'select')
      or has_table_privilege('authenticated', 'cosign_private.tiktok_connection_credentials', 'select')
      or has_table_privilege('anon', 'cosign_private.tiktok_connection_credentials', 'select')
      or has_table_privilege('service_role', 'cosign_private.tiktok_connection_credentials', 'select') then
    raise exception 'TikTok receipt test found direct private attempt or credential table grants';
  end if;
end;
$$;

select pg_catalog.set_config('request.jwt.claim.sub', '7f970000-0000-4000-8000-000000000001', false);
select pg_catalog.set_config('request.jwt.claim.role', 'authenticated', false);
select pg_catalog.set_config('request.jwt.claims',
  '{"sub":"7f970000-0000-4000-8000-000000000001","role":"authenticated"}', false);
set role authenticated;
do $$
declare
  v_owner constant uuid := '7f970000-0000-4000-8000-000000000001';
  v_other constant uuid := '7f970000-0000-4000-8000-000000000002';
  v_completed_state constant text := pg_catalog.repeat('a', 64);
  v_pending_state constant text := pg_catalog.repeat('b', 64);
  v_processing_state constant text := pg_catalog.repeat('c', 64);
  v_failed_state constant text := pg_catalog.repeat('d', 64);
  v_cancelled_state constant text := pg_catalog.repeat('e', 64);
  v_web_state constant text := pg_catalog.repeat('f', 64);
  v_connection_id uuid := current_setting('cosign.test.tiktok_receipt_connection_id')::uuid;
  v_receipt jsonb;
  v_denied record;
begin
  -- Authenticated callers must not receive tokens or create audit evidence by
  -- polling; the route returns only the state receipt and connection identity.
  v_receipt := public.get_my_tiktok_oauth_completion_receipt(
    v_completed_state, array['user.info.basic', 'video.list']::text[], null
  );
  if v_receipt is distinct from pg_catalog.jsonb_build_object(
      'status', 'completed', 'connection_id', v_connection_id
    ) then
    raise exception 'completed receipt payload differs from the exact status and recorded connection';
  end if;
  if v_receipt ?| array[
      'encrypted_tokens', 'nonce', 'access_expires_at', 'refresh_expires_at',
      'granted_scopes', 'provider_account_id'
    ] then
    raise exception 'TikTok completion receipt returned private credentials or provider identity';
  end if;

  v_receipt := public.get_my_tiktok_oauth_completion_receipt(
    v_pending_state, array['user.info.basic', 'video.list']::text[], v_connection_id
  );
  if v_receipt is distinct from '{"status":"pending"}'::jsonb then
    raise exception 'pending iOS attempt did not return pending receipt';
  end if;
  v_receipt := public.get_my_tiktok_oauth_completion_receipt(
    v_processing_state, array['user.info.basic', 'video.list']::text[], v_connection_id
  );
  if v_receipt is distinct from '{"status":"processing"}'::jsonb then
    raise exception 'claimed iOS attempt did not return processing receipt';
  end if;
  v_receipt := public.get_my_tiktok_oauth_completion_receipt(
    v_failed_state, array['user.info.basic', 'video.list']::text[], v_connection_id
  );
  if v_receipt is distinct from '{"status":"failed"}'::jsonb then
    raise exception 'failed iOS attempt did not return failed receipt';
  end if;
  v_receipt := public.get_my_tiktok_oauth_completion_receipt(
    v_cancelled_state, array['user.info.basic']::text[], null
  );
  if v_receipt is distinct from '{"status":"cancelled"}'::jsonb then
    raise exception 'cancelled iOS attempt did not return cancelled receipt';
  end if;

  v_receipt := public.get_my_tiktok_oauth_completion_receipt(
    v_completed_state, array['user.info.basic']::text[], null
  );
  if v_receipt is distinct from '{"status":"unavailable"}'::jsonb then
    raise exception 'completed attempt was exposed with mismatched requested scopes';
  end if;
  v_receipt := public.get_my_tiktok_oauth_completion_receipt(
    v_completed_state, array['user.info.basic', 'video.list']::text[],
    '7f990000-0000-4000-8000-000000000001'
  );
  if v_receipt is distinct from '{"status":"unavailable"}'::jsonb then
    raise exception 'completed attempt was exposed with a mismatched target connection';
  end if;
  v_receipt := public.get_my_tiktok_oauth_completion_receipt(
    v_web_state, array['user.info.basic']::text[], null
  );
  if v_receipt is distinct from '{"status":"unavailable"}'::jsonb then
    raise exception 'web OAuth attempt was returned through the native iOS receipt';
  end if;

  for v_denied in select * from (values
    (null::text, array['user.info.basic', 'video.list'], null::uuid),
    ('raw-state-that-is-not-a-digest', array['user.info.basic', 'video.list'], null),
    (upper(v_completed_state), array['user.info.basic', 'video.list'], null),
    (repeat('1', 64), array['user.info.basic', 'video.list'], null),
    (v_completed_state, array['video.list', 'user.info.basic'], null),
    (v_completed_state, array['user.info.basic', 'video.list', 'video.list'], null),
    (v_pending_state, array['user.info.basic', 'video.list'], null)
  ) as denied(state_hash, scopes, target_id) loop
    if public.get_my_tiktok_oauth_completion_receipt(v_denied.state_hash, v_denied.scopes, v_denied.target_id)
        is distinct from '{"status":"unavailable"}'::jsonb then
      raise exception 'Malformed or inexact saved TikTok recovery inputs resolved';
    end if;
  end loop;

  perform pg_catalog.set_config('request.jwt.claim.sub', v_other::text, true);
  perform pg_catalog.set_config('request.jwt.claims', pg_catalog.jsonb_build_object(
    'sub', v_other, 'role', 'authenticated'
  )::text, true);
  v_receipt := public.get_my_tiktok_oauth_completion_receipt(
    v_completed_state, array['user.info.basic', 'video.list']::text[], null
  );
  if v_receipt is distinct from '{"status":"unavailable"}'::jsonb then
    raise exception 'another Creator read a different owner’s active completed TikTok receipt';
  end if;
  v_receipt := public.get_my_tiktok_oauth_completion_receipt(
    v_web_state, array['user.info.basic']::text[], null
  );
  if v_receipt is distinct from '{"status":"unavailable"}'::jsonb then
    raise exception 'web-surface attempt was returned through an authenticated iOS receipt';
  end if;
end;
$$;
reset role;

select pg_catalog.set_config('request.jwt.claim.role', 'service_role', false);
select pg_catalog.set_config('request.jwt.claims', '{"role":"service_role"}', false);
do $$
begin
  if pg_temp.tiktok_receipt_state() is distinct from current_setting('cosign.test.tiktok_receipt_baseline')::jsonb then
    raise exception 'authenticated TikTok receipt reads changed attempt, connection, audit, credits or delivery state';
  end if;

  update cosign_private.tiktok_oauth_attempts
    set created_at = pg_catalog.clock_timestamp() - interval '15 minutes',
        expires_at = pg_catalog.clock_timestamp() - interval '5 minutes'
    where state_hash = pg_catalog.repeat('b', 64)
      and creator_user_id = '7f970000-0000-4000-8000-000000000001'
      and status = 'pending';
  perform pg_catalog.set_config('cosign.test.tiktok_receipt_baseline', pg_temp.tiktok_receipt_state()::text, true);
end;
$$;
reset role;

select pg_catalog.set_config('request.jwt.claim.sub', '7f970000-0000-4000-8000-000000000001', false);
select pg_catalog.set_config('request.jwt.claim.role', 'authenticated', false);
select pg_catalog.set_config('request.jwt.claims',
  '{"sub":"7f970000-0000-4000-8000-000000000001","role":"authenticated"}', false);
set role authenticated;
do $$
declare
  v_receipt jsonb;
begin
  v_receipt := public.get_my_tiktok_oauth_completion_receipt(
    pg_catalog.repeat('b', 64), array['user.info.basic', 'video.list']::text[],
    current_setting('cosign.test.tiktok_receipt_connection_id')::uuid
  );
  if v_receipt is distinct from '{"status":"unavailable"}'::jsonb then
    raise exception 'expired pending iOS state did not fail closed as unavailable';
  end if;
end;
$$;
reset role;

select pg_catalog.set_config('request.jwt.claim.role', 'service_role', false);
select pg_catalog.set_config('request.jwt.claims', '{"role":"service_role"}', false);
do $$
declare
  v_owner constant uuid := '7f970000-0000-4000-8000-000000000001';
  v_connection_id uuid := current_setting('cosign.test.tiktok_receipt_connection_id')::uuid;
  v_completed_state constant text := repeat('a', 64);
  v_processing_state constant text := repeat('c', 64);
  v_scopes constant text[] := array['user.info.basic', 'video.list'];
  v_case record;
  v_before jsonb;
begin
  if pg_temp.tiktok_receipt_state() is distinct from current_setting('cosign.test.tiktok_receipt_baseline')::jsonb then
    raise exception 'expired-state receipt read changed attempt, connection, audit, credits or delivery state';
  end if;
  -- Model a later launch without sleeping or extending either server window.
  -- The start window has closed, but a recent claim and a recent completion
  -- each have their own original period in which a receipt may still resolve.
  for v_case in select * from (values
    (interval '2 minutes', interval '9 minutes', '{"status":"processing"}'::jsonb,
      jsonb_build_object('status', 'completed', 'connection_id', v_connection_id)),
    (interval '3 minutes', interval '10 minutes', '{"status":"unavailable"}'::jsonb,
      '{"status":"unavailable"}'::jsonb)
  ) as recovery(claim_age, completion_age, processing_receipt, completion_receipt) loop
    update cosign_private.tiktok_oauth_attempts set created_at = now() - interval '20 minutes',
      expires_at = now() - interval '1 minute', claimed_at = now() - v_case.claim_age
    where state_hash = v_processing_state;
    update cosign_private.tiktok_oauth_attempts set created_at = now() - interval '20 minutes',
      expires_at = now() - interval '1 minute', claimed_at = now() - v_case.completion_age - interval '1 second',
      completed_at = now() - v_case.completion_age
    where state_hash = v_completed_state;
    update public.creator_social_connections set ownership_verified_at = now() - v_case.completion_age
    where id = v_connection_id;
    v_before := pg_temp.tiktok_receipt_state();

    perform set_config('request.jwt.claim.sub', v_owner::text, true);
    perform set_config('request.jwt.claim.role', 'authenticated', true);
    set local role authenticated;
    for v_read in 1..3 loop
      if public.get_my_tiktok_oauth_completion_receipt(v_processing_state, v_scopes, v_connection_id)
            is distinct from v_case.processing_receipt
          or public.get_my_tiktok_oauth_completion_receipt(v_completed_state, v_scopes, null)
            is distinct from v_case.completion_receipt then
        raise exception 'Repeated reads changed the original claim or completion window';
      end if;
    end loop;
    reset role;
    if pg_temp.tiktok_receipt_state() is distinct from v_before then
      raise exception 'Receipt reads after reopening changed attempt, connection, audit, credits or delivery state';
    end if;
  end loop;

  update cosign_private.tiktok_oauth_attempts set completed_at = now() - interval '1 minute',
    claimed_at = now() - interval '61 seconds' where state_hash = v_completed_state;
  update public.creator_social_connections set ownership_verified_at = now() - interval '1 minute'
  where id = v_connection_id;
  update cosign_private.tiktok_connection_credentials
    set revocation_pending = true
    where creator_user_id = '7f970000-0000-4000-8000-000000000001'
      and connection_id = current_setting('cosign.test.tiktok_receipt_connection_id')::uuid;
  perform pg_catalog.set_config('cosign.test.tiktok_receipt_baseline', pg_temp.tiktok_receipt_state()::text, true);
end;
$$;
reset role;

select pg_catalog.set_config('request.jwt.claim.sub', '7f970000-0000-4000-8000-000000000001', false);
select pg_catalog.set_config('request.jwt.claim.role', 'authenticated', false);
select pg_catalog.set_config('request.jwt.claims',
  '{"sub":"7f970000-0000-4000-8000-000000000001","role":"authenticated"}', false);
set role authenticated;
do $$
declare
  v_state constant text := pg_catalog.repeat('a', 64);
  v_receipt jsonb;
begin
  v_receipt := public.get_my_tiktok_oauth_completion_receipt(
    v_state, array['user.info.basic', 'video.list']::text[], null
  );
  if v_receipt is distinct from '{"status":"unavailable"}'::jsonb then
    raise exception 'receipt treated revocation-pending credentials as a completed active link';
  end if;
end;
$$;
reset role;

select pg_catalog.set_config('request.jwt.claim.role', 'service_role', false);
select pg_catalog.set_config('request.jwt.claims', '{"role":"service_role"}', false);
do $$
begin
  if pg_temp.tiktok_receipt_state() is distinct from current_setting('cosign.test.tiktok_receipt_baseline')::jsonb then
    raise exception 'revocation-pending receipt read changed attempt, connection, audit, credits or delivery state';
  end if;
  update cosign_private.tiktok_connection_credentials
    set revocation_pending = false
    where creator_user_id = '7f970000-0000-4000-8000-000000000001'
      and connection_id = current_setting('cosign.test.tiktok_receipt_connection_id')::uuid;
end;
$$;
reset role;

select pg_catalog.set_config('request.jwt.claim.role', 'service_role', false);
select pg_catalog.set_config('request.jwt.claims', '{"role":"service_role"}', false);
do $$
declare
  v_owner constant uuid := '7f970000-0000-4000-8000-000000000001';
  v_connection_id uuid := current_setting('cosign.test.tiktok_receipt_connection_id')::uuid;
  v_old_state constant text := repeat('a', 64);
  v_targeted_state constant text := repeat('c', 64);
  v_scopes constant text[] := array['user.info.basic', 'video.list'];
  v_replacement jsonb;
  v_before jsonb;
begin
  -- Complete the already claimed target-pinned attempt through the production
  -- write path. A newer ownership timestamp invalidates the old receipt.
  update cosign_private.tiktok_oauth_attempts set claimed_at = clock_timestamp(),
    expires_at = clock_timestamp() + interval '1 minute'
  where state_hash = v_targeted_state;
  set local role service_role;
  v_replacement := public.store_tiktok_oauth_connection(
    v_targeted_state, 'tiktok-receipt-provider-account', 'Restored Fixture Account',
    repeat('A', 48), 'abcdefghijklmnop', now() + interval '1 day', now() + interval '365 days', v_scopes
  );
  reset role;
  if (v_replacement ->> 'id')::uuid is distinct from v_connection_id then
    raise exception 'The exact targeted completion did not preserve the connection ID';
  end if;
  v_before := pg_temp.tiktok_receipt_state();
  perform set_config('request.jwt.claim.sub', v_owner::text, true);
  perform set_config('request.jwt.claim.role', 'authenticated', true);
  set local role authenticated;
  for v_read in 1..3 loop
    if public.get_my_tiktok_oauth_completion_receipt(v_old_state, v_scopes, null)
        is distinct from '{"status":"unavailable"}'::jsonb
        or public.get_my_tiktok_oauth_completion_receipt(v_targeted_state, v_scopes, null)
          is distinct from '{"status":"unavailable"}'::jsonb
        or public.get_my_tiktok_oauth_completion_receipt(v_targeted_state, v_scopes, v_connection_id)
          is distinct from jsonb_build_object('status', 'completed', 'connection_id', v_connection_id) then
      raise exception 'Only the exact unsuperseded, target-pinned receipt should prove a completed connection';
    end if;
  end loop;
  reset role;
  if pg_temp.tiktok_receipt_state() is distinct from v_before then
    raise exception 'Targeted or superseded receipt reads changed attempt, connection, audit, credits or delivery state';
  end if;
end;
$$;

select pg_catalog.set_config('request.jwt.claim.role', 'service_role', false);
select pg_catalog.set_config('request.jwt.claims', '{"role":"service_role"}', false);
do $$
declare
  v_owner constant uuid := '7f970000-0000-4000-8000-000000000001';
  v_connection_id uuid := current_setting('cosign.test.tiktok_receipt_connection_id')::uuid;
  v_material jsonb;
begin
  v_material := public.get_tiktok_disconnect_material(v_owner, v_connection_id);
  if v_material is null then raise exception 'disconnect fixture could not load service-only credentials'; end if;
  perform public.finish_tiktok_disconnect(v_owner, v_connection_id, true);
  perform pg_catalog.set_config('cosign.test.tiktok_receipt_baseline', pg_temp.tiktok_receipt_state()::text, true);
end;
$$;
reset role;

select pg_catalog.set_config('request.jwt.claim.sub', '7f970000-0000-4000-8000-000000000001', false);
select pg_catalog.set_config('request.jwt.claim.role', 'authenticated', false);
select pg_catalog.set_config('request.jwt.claims',
  '{"sub":"7f970000-0000-4000-8000-000000000001","role":"authenticated"}', false);
set role authenticated;
do $$
declare
  v_state constant text := pg_catalog.repeat('a', 64);
  v_connection_id uuid := current_setting('cosign.test.tiktok_receipt_connection_id')::uuid;
  v_other constant uuid := '7f970000-0000-4000-8000-000000000002';
  v_receipt jsonb;
begin
  v_receipt := public.get_my_tiktok_oauth_completion_receipt(
    v_state, array['user.info.basic', 'video.list']::text[], null
  );
  if v_receipt is distinct from '{"status":"unavailable"}'::jsonb
      or public.get_my_tiktok_oauth_completion_receipt(
        repeat('c', 64), array['user.info.basic', 'video.list'], v_connection_id
      ) is distinct from '{"status":"unavailable"}'::jsonb then
    raise exception 'receipt still claimed completion after the linked account was disconnected';
  end if;

  perform pg_catalog.set_config('request.jwt.claim.sub', v_other::text, true);
  perform pg_catalog.set_config('request.jwt.claims', pg_catalog.jsonb_build_object(
    'sub', v_other, 'role', 'authenticated'
  )::text, true);
  v_receipt := public.get_my_tiktok_oauth_completion_receipt(
    v_state, array['user.info.basic', 'video.list']::text[], null
  );
  if v_receipt is distinct from '{"status":"unavailable"}'::jsonb then
    raise exception 'another Creator read a different owner’s TikTok completion receipt';
  end if;
end;
$$;
reset role;

select pg_catalog.set_config('request.jwt.claim.role', 'service_role', false);
select pg_catalog.set_config('request.jwt.claims', '{"role":"service_role"}', false);
do $$
begin
  if pg_temp.tiktok_receipt_state() is distinct from current_setting('cosign.test.tiktok_receipt_baseline')::jsonb then
    raise exception 'disconnected or wrong-owner receipt reads changed attempt, connection, audit, credits or delivery state';
  end if;
end;
$$;
reset role;

rollback;
select 'tiktok_oauth_completion_receipt PASS' as result;
