-- Disposable regression for the authenticated native Instagram OAuth receipt.
-- Provider values are synthetic; the entire fixture rolls back.
begin;

insert into auth.users (id, email, created_at, updated_at, confirmed_at)
values
  ('8a970000-0000-4000-8000-000000000001', 'instagram-ios-receipt-owner@example.test', now(), now(), now()),
  ('8a970000-0000-4000-8000-000000000002', 'instagram-ios-receipt-other@example.test', now(), now(), now());
insert into public.profiles (id, kind, handle, display_name, owner_user_id, published_at)
values
  ('8a980000-0000-4000-8000-000000000001', 'creator', 'instagram-ios-receipt-owner',
    'Instagram iOS Receipt Owner', '8a970000-0000-4000-8000-000000000001', now()),
  ('8a980000-0000-4000-8000-000000000002', 'creator', 'instagram-ios-receipt-other',
    'Instagram iOS Receipt Other', '8a970000-0000-4000-8000-000000000002', now());
insert into public.creator_accounts (user_id, profile_id, onboarding_state)
values
  ('8a970000-0000-4000-8000-000000000001', '8a980000-0000-4000-8000-000000000001', 'complete'),
  ('8a970000-0000-4000-8000-000000000002', '8a980000-0000-4000-8000-000000000002', 'complete');

select pg_catalog.set_config('request.jwt.claim.role', 'service_role', false);
select pg_catalog.set_config('request.jwt.claims', '{"role":"service_role"}', false);
set role service_role;
do $$
declare
  v_owner constant uuid := '8a970000-0000-4000-8000-000000000001';
  v_other constant uuid := '8a970000-0000-4000-8000-000000000002';
  v_completed_state constant text := pg_catalog.repeat('a', 64);
  v_pending_state constant text := pg_catalog.repeat('b', 64);
  v_processing_state constant text := pg_catalog.repeat('c', 64);
  v_expired_state constant text := pg_catalog.repeat('d', 64);
  v_stale_state constant text := pg_catalog.repeat('e', 64);
  v_expired_credential_state constant text := pg_catalog.repeat('f', 64);
  v_disconnected_state constant text := pg_catalog.repeat('1', 64);
  v_superseded_state constant text := pg_catalog.repeat('2', 64);
  v_superseding_state constant text := pg_catalog.repeat('3', 64);
  v_web_state constant text := pg_catalog.repeat('4', 64);
  v_rows jsonb;
  v_claim_count integer;
  v_web_surface text;
begin
  if to_regprocedure(
      'public.store_instagram_unified_oauth_connections(text,text,text,text,jsonb,timestamptz,text[])'
    ) is null
      or not has_function_privilege(
        'service_role',
        'public.store_instagram_unified_oauth_connections(text,text,text,text,jsonb,timestamptz,text[])',
        'execute'
      )
      or has_function_privilege(
        'authenticated',
        'public.store_instagram_unified_oauth_connections(text,text,text,text,jsonb,timestamptz,text[])',
        'execute'
      )
      or has_function_privilege(
        'anon',
        'public.store_instagram_unified_oauth_connections(text,text,text,text,jsonb,timestamptz,text[])',
        'execute'
      ) then
    raise exception 'existing public Instagram Unified Login store name or service-only grant changed';
  end if;
  if not has_function_privilege(
      'authenticated', 'public.get_my_instagram_ios_oauth_completion(text)', 'execute'
    )
      or has_function_privilege(
        'anon', 'public.get_my_instagram_ios_oauth_completion(text)', 'execute'
      )
      or has_function_privilege(
        'service_role', 'public.get_my_instagram_ios_oauth_completion(text)', 'execute'
      ) then
    raise exception 'Instagram iOS receipt grants are not authenticated-only';
  end if;
  if not has_function_privilege(
      'service_role', 'public.create_instagram_oauth_attempt_for_surface(text,uuid,text)', 'execute'
    )
      or not has_function_privilege(
        'service_role', 'public.claim_instagram_oauth_attempt(text)', 'execute'
      )
      or has_table_privilege(
        'authenticated', 'cosign_private.instagram_oauth_attempts', 'select'
      )
      or has_table_privilege(
        'service_role', 'cosign_private.instagram_oauth_attempts', 'select'
      )
      or has_table_privilege(
        'authenticated', 'cosign_private.instagram_connection_credentials', 'select'
      ) then
    raise exception 'Instagram attempt/store path grants or private table boundary changed';
  end if;

  perform public.create_instagram_oauth_attempt(v_completed_state, v_owner);
  select pg_catalog.count(*) into v_claim_count
    from public.claim_instagram_oauth_attempt(v_completed_state);
  if v_claim_count <> 1 then
    raise exception 'native completed attempt did not claim exactly once';
  end if;
  v_rows := public.store_instagram_unified_oauth_connections(
    v_completed_state, '17700000000000001', '17841400000000001', '123456789012345',
    pg_catalog.jsonb_build_array(
      pg_catalog.jsonb_build_object(
        'provider_account_id', '17900000000000001', 'display_handle', 'ios_receipt_one',
        'encrypted_tokens', pg_catalog.repeat('B', 48), 'nonce', 'abcdefghijklmnop'
      ),
      pg_catalog.jsonb_build_object(
        'provider_account_id', '17900000000000002', 'display_handle', 'ios_receipt_two',
        'encrypted_tokens', pg_catalog.repeat('C', 48), 'nonce', 'bcdefghijklmnopq'
      )
    ),
    pg_catalog.now() + interval '60 days', array['instagram_basic']::text[]
  );
  if pg_catalog.jsonb_array_length(v_rows) <> 2
      or exists (
        select 1 from pg_catalog.jsonb_array_elements(v_rows) as row_value(value)
        where row_value.value ->> 'platform' <> 'instagram'
          or row_value.value ->> 'state' <> 'connected'
          or row_value.value ? 'access_token'
          or row_value.value ? 'encrypted_tokens'
          or row_value.value ? 'provider_account_id'
      ) then
    raise exception 'existing public store did not retain safe metadata for multiple selected accounts';
  end if;
  perform public.create_instagram_oauth_attempt(v_pending_state, v_owner);
  perform public.create_instagram_oauth_attempt(v_processing_state, v_owner);
  select pg_catalog.count(*) into v_claim_count
    from public.claim_instagram_oauth_attempt(v_processing_state);
  if v_claim_count <> 1 then
    raise exception 'processing attempt did not claim exactly once';
  end if;
  perform public.create_instagram_oauth_attempt(v_expired_state, v_owner);

  perform public.create_instagram_oauth_attempt(v_stale_state, v_other);
  perform public.claim_instagram_oauth_attempt(v_stale_state);
  perform public.store_instagram_unified_oauth_connections(
    v_stale_state, '17700000000000001', '17841400000000001', '123456789012345',
    pg_catalog.jsonb_build_array(pg_catalog.jsonb_build_object(
      'provider_account_id', '17900000000000003', 'display_handle', 'ios_stale',
      'encrypted_tokens', pg_catalog.repeat('D', 48), 'nonce', 'cdefghijklmnopqr'
    )), pg_catalog.now() + interval '60 days', array['instagram_basic']::text[]
  );

  perform public.create_instagram_oauth_attempt(v_expired_credential_state, v_other);
  perform public.claim_instagram_oauth_attempt(v_expired_credential_state);
  perform public.store_instagram_unified_oauth_connections(
    v_expired_credential_state, '17700000000000001', '17841400000000001', '123456789012345',
    pg_catalog.jsonb_build_array(pg_catalog.jsonb_build_object(
      'provider_account_id', '17900000000000004', 'display_handle', 'ios_expired',
      'encrypted_tokens', pg_catalog.repeat('E', 48), 'nonce', 'defghijklmnopqrs'
    )), pg_catalog.now() + interval '60 days', array['instagram_basic']::text[]
  );

  perform public.create_instagram_oauth_attempt(v_disconnected_state, v_other);
  perform public.claim_instagram_oauth_attempt(v_disconnected_state);
  perform public.store_instagram_unified_oauth_connections(
    v_disconnected_state, '17700000000000001', '17841400000000001', '123456789012345',
    pg_catalog.jsonb_build_array(pg_catalog.jsonb_build_object(
      'provider_account_id', '17900000000000005', 'display_handle', 'ios_disconnected',
      'encrypted_tokens', pg_catalog.repeat('F', 48), 'nonce', 'efghijklmnopqrst'
    )), pg_catalog.now() + interval '60 days', array['instagram_basic']::text[]
  );

  perform public.create_instagram_oauth_attempt(v_superseded_state, v_other);
  perform public.claim_instagram_oauth_attempt(v_superseded_state);
  perform public.store_instagram_unified_oauth_connections(
    v_superseded_state, '17700000000000001', '17841400000000001', '123456789012345',
    pg_catalog.jsonb_build_array(pg_catalog.jsonb_build_object(
      'provider_account_id', '17900000000000006', 'display_handle', 'ios_superseded',
      'encrypted_tokens', pg_catalog.repeat('G', 48), 'nonce', 'fghijklmnopqrstu'
    )), pg_catalog.now() + interval '60 days', array['instagram_basic']::text[]
  );
  perform public.create_instagram_oauth_attempt(v_superseding_state, v_other);
  perform public.claim_instagram_oauth_attempt(v_superseding_state);
  perform pg_catalog.pg_sleep(0.01);
  perform public.store_instagram_unified_oauth_connections(
    v_superseding_state, '17700000000000001', '17841400000000001', '123456789012345',
    pg_catalog.jsonb_build_array(pg_catalog.jsonb_build_object(
      'provider_account_id', '17900000000000006', 'display_handle', 'ios_superseding',
      'encrypted_tokens', pg_catalog.repeat('H', 48), 'nonce', 'ghijklmnopqrstuv'
    )), pg_catalog.now() + interval '60 days', array['instagram_basic']::text[]
  );

  -- Keep the established web-surface creator and store entry points callable.
  perform public.create_instagram_oauth_attempt_for_surface(v_web_state, v_owner, 'web');
  select claim.completion_surface into v_web_surface
    from public.claim_instagram_oauth_attempt(v_web_state) as claim;
  if v_web_surface <> 'web' then
    raise exception 'the existing web attempt lost its completion surface';
  end if;
  v_rows := public.store_instagram_unified_oauth_connections(
    v_web_state, '17700000000000001', '17841400000000001', '123456789012345',
    pg_catalog.jsonb_build_array(pg_catalog.jsonb_build_object(
      'provider_account_id', '17900000000000007', 'display_handle', 'web_store_still_works',
      'encrypted_tokens', pg_catalog.repeat('I', 48), 'nonce', 'hijklmnopqrstuvw'
    )), pg_catalog.now() + interval '60 days', array['instagram_basic']::text[]
  );
  if pg_catalog.jsonb_array_length(v_rows) <> 1 then
    raise exception 'the existing web store behavior was changed by the iOS receipt wrapper';
  end if;
end;
$$;
reset role;

do $$
declare
  v_ids uuid[];
  v_selected_count integer;
begin
  select attempt.result_connection_ids into v_ids
    from cosign_private.instagram_oauth_attempts attempt
    where attempt.state_hash = pg_catalog.repeat('a', 64)
      and attempt.creator_user_id = '8a970000-0000-4000-8000-000000000001'
      and attempt.completion_surface = 'ios'
      and attempt.status = 'completed';
  select pg_catalog.count(*) into v_selected_count
    from public.creator_social_connections connection
    where connection.id = any(v_ids)
      and connection.creator_user_id = '8a970000-0000-4000-8000-000000000001'
      and connection.platform = 'instagram'
      and connection.provider_account_id in ('17900000000000001', '17900000000000002');
  if pg_catalog.cardinality(v_ids) <> 2 or v_selected_count <> 2 then
    raise exception 'receipt did not retain exactly this attempt’s two selected connection IDs';
  end if;
  if not exists (
      select 1 from cosign_private.instagram_oauth_attempts attempt
      where attempt.state_hash = pg_catalog.repeat('4', 64)
        and attempt.creator_user_id = '8a970000-0000-4000-8000-000000000001'
        and attempt.completion_surface = 'web'
        and attempt.status = 'completed'
        and attempt.result_connection_ids is null
    ) then
    raise exception 'the existing web store result was incorrectly recorded as an iOS receipt';
  end if;
end;
$$;

-- Exercise expiry and revoked/superseded results as real post-store states.
update cosign_private.instagram_oauth_attempts
  set created_at = pg_catalog.now() - interval '20 minutes',
      expires_at = pg_catalog.now() - interval '10 minutes'
  where state_hash = pg_catalog.repeat('d', 64);
update cosign_private.instagram_oauth_attempts attempt
  set completed_at = pg_catalog.now() - interval '11 minutes'
  where attempt.state_hash = pg_catalog.repeat('e', 64);
update public.creator_social_connections connection
  set ownership_verified_at = attempt.completed_at
  from cosign_private.instagram_oauth_attempts attempt
  where attempt.state_hash = pg_catalog.repeat('e', 64)
    and connection.id = any(attempt.result_connection_ids);
update cosign_private.instagram_connection_credentials credentials
  set access_expires_at = pg_catalog.now() - interval '1 minute'
  where credentials.connection_id in (
    select unnest(attempt.result_connection_ids)
    from cosign_private.instagram_oauth_attempts attempt
    where attempt.state_hash = pg_catalog.repeat('f', 64)
  );
update public.creator_social_connections connection
  set state = 'disconnected', disconnected_at = pg_catalog.now()
  where connection.provider_account_id = '17900000000000005'
    and connection.creator_user_id = '8a970000-0000-4000-8000-000000000002';

-- Read the other Creator's stale/revoked attempts as that owner first;
-- otherwise an owner mismatch could mask a broken lifecycle-state filter.
select pg_catalog.set_config('request.jwt.claim.sub', '8a970000-0000-4000-8000-000000000002', false);
select pg_catalog.set_config('request.jwt.claim.role', 'authenticated', false);
select pg_catalog.set_config('request.jwt.claims',
  '{"sub":"8a970000-0000-4000-8000-000000000002","role":"authenticated"}', false);
set role authenticated;
do $$
declare
  v_receipt jsonb;
begin
  for v_receipt in
    select public.get_my_instagram_ios_oauth_completion(state_hash)
    from (values
      (pg_catalog.repeat('e', 64)),
      (pg_catalog.repeat('f', 64)),
      (pg_catalog.repeat('1', 64)),
      (pg_catalog.repeat('2', 64))
    ) as cases(state_hash)
  loop
    if v_receipt ->> 'status' <> 'unavailable' then
      raise exception 'stale, expired-credential, disconnected, or superseded result was exposed';
    end if;
  end loop;
  v_receipt := public.get_my_instagram_ios_oauth_completion(pg_catalog.repeat('3', 64));
  if v_receipt ->> 'status' <> 'completed' then
    raise exception 'the new selected-account result did not supersede only the old receipt';
  end if;
end;
$$;
reset role;

select pg_catalog.set_config('request.jwt.claim.sub', '8a970000-0000-4000-8000-000000000001', false);
select pg_catalog.set_config('request.jwt.claim.role', 'authenticated', false);
select pg_catalog.set_config('request.jwt.claims',
  '{"sub":"8a970000-0000-4000-8000-000000000001","role":"authenticated"}', false);
set role authenticated;
do $$
declare
  v_other constant uuid := '8a970000-0000-4000-8000-000000000002';
  v_receipt jsonb;
begin
  v_receipt := public.get_my_instagram_ios_oauth_completion(pg_catalog.repeat('a', 64));
  if v_receipt <> pg_catalog.jsonb_build_object('status', 'completed')
      or v_receipt ?| array['connection_ids', 'provider_account_id', 'encrypted_tokens', 'nonce'] then
    raise exception 'same-owner multi-account completion did not return a minimal completed receipt';
  end if;
  v_receipt := public.get_my_instagram_ios_oauth_completion(pg_catalog.repeat('b', 64));
  if v_receipt ->> 'status' <> 'pending' then
    raise exception 'a live pending native attempt did not return pending';
  end if;
  v_receipt := public.get_my_instagram_ios_oauth_completion(pg_catalog.repeat('c', 64));
  if v_receipt ->> 'status' <> 'processing' then
    raise exception 'a recently claimed native attempt did not return processing';
  end if;
  if public.get_my_instagram_ios_oauth_completion(pg_catalog.repeat('d', 64)) ->> 'status'
        <> 'unavailable'
      or public.get_my_instagram_ios_oauth_completion(pg_catalog.repeat('4', 64)) ->> 'status'
        <> 'unavailable' then
    raise exception 'expired or web-surface attempt was exposed as an iOS completion';
  end if;
  if public.get_my_instagram_ios_oauth_completion('not-a-state-hash') ->> 'status'
        <> 'unavailable'
      or public.get_my_instagram_ios_oauth_completion(pg_catalog.repeat('9', 64)) ->> 'status'
        <> 'unavailable' then
    raise exception 'malformed or unknown state hash did not fail closed';
  end if;
  -- Switch identity only for the final exact cross-owner receipt probe.
  perform pg_catalog.set_config('request.jwt.claim.sub', v_other::text, true);
  perform pg_catalog.set_config('request.jwt.claims', pg_catalog.jsonb_build_object(
    'sub', v_other, 'role', 'authenticated'
  )::text, true);
  v_receipt := public.get_my_instagram_ios_oauth_completion(pg_catalog.repeat('a', 64));
  if v_receipt ->> 'status' <> 'unavailable' then
    raise exception 'another Creator read the owner’s completed Instagram receipt';
  end if;
end;
$$;
reset role;
rollback;
select 'instagram_ios_oauth_completion_receipt PASS' as result;
