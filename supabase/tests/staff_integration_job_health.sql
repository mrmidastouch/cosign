-- Run after 20261106000300_staff_integration_job_health.sql in the
-- disposable migration chain. All users, connections, and failures are synthetic.
begin;

insert into auth.users (id, email, email_confirmed_at)
values ('f6100000-0000-0000-0000-000000000031', 'integration-admin@example.test', now()),
       ('f6100000-0000-0000-0000-000000000032', 'integration-reader@example.test', now()),
       ('f6100000-0000-0000-0000-000000000033', 'integration-creator@example.test', now());
insert into public.profiles (
  id, kind, handle, display_name, owner_user_id, published_at
) values (
  'f6200000-0000-0000-0000-000000000033', 'creator',
  'integration_health_test_creator', 'Integration Health Test Creator',
  'f6100000-0000-0000-0000-000000000033', now()
);
insert into public.creator_accounts (user_id, profile_id)
values ('f6100000-0000-0000-0000-000000000033', 'f6200000-0000-0000-0000-000000000033');
insert into public.creator_social_connections (
  id, creator_user_id, platform, provider_account_id, display_handle,
  state, ownership_verified_at
) values
  ('f6300000-0000-0000-0000-000000000031', 'f6100000-0000-0000-0000-000000000033',
   'tiktok', 'synthetic-tiktok', '@synthetic_tiktok', 'connected', now()),
  ('f6300000-0000-0000-0000-000000000032', 'f6100000-0000-0000-0000-000000000033',
   'instagram', 'synthetic-instagram', '@synthetic_instagram', 'connected', now()),
  ('f6300000-0000-0000-0000-000000000033', 'f6100000-0000-0000-0000-000000000033',
   'youtube', 'synthetic-youtube', '@synthetic_youtube', 'connected', now());

insert into cosign_private.tiktok_oauth_attempts (
  state_hash, creator_user_id, completion_surface, status,
  created_at, expires_at, claimed_at, failure_code
) values
  (pg_catalog.repeat('a', 63) || '1', 'f6100000-0000-0000-0000-000000000033',
   'web', 'pending', now() - interval '1 hour', now() - interval '30 minutes', null, null),
  (pg_catalog.repeat('b', 63) || '2', 'f6100000-0000-0000-0000-000000000033',
   'ios', 'processing', now() - interval '20 minutes', now() + interval '1 hour',
   now() - interval '15 minutes', null),
  (pg_catalog.repeat('c', 63) || '3', 'f6100000-0000-0000-0000-000000000033',
   'ios', 'failed', now() - interval '1 day', now() + interval '1 day', null,
   'unrecognized-sensitive-provider-text');
insert into cosign_private.instagram_oauth_attempts (
  state_hash, creator_user_id, status, created_at, expires_at,
  claimed_at, completed_at, failure_code
) values (
  pg_catalog.repeat('d', 63) || '4', 'f6100000-0000-0000-0000-000000000033',
  'failed', now() - interval '1 day', now() + interval '1 day', null, null,
  'connection_store_failed'
);
insert into cosign_private.youtube_oauth_attempts (
  state_hash, creator_user_id, redirect_uri, status, created_at,
  expires_at, claimed_at, completed_at, failure_code
) values (
  pg_catalog.repeat('e', 63) || '5', 'f6100000-0000-0000-0000-000000000033',
  'https://example.test/functions/v1/youtube-connection/callback',
  'failed', now() - interval '1 day', now() + interval '1 day', null, null,
  'scope_unavailable'
);

insert into cosign_private.creator_performance_sync_state (
  connection_id, creator_user_id, last_attempt_at, last_success_at, state, failure_code
) values (
  'f6300000-0000-0000-0000-000000000031', 'f6100000-0000-0000-0000-000000000033',
  now() - interval '20 minutes', null, 'unavailable', 'provider_error'
);
insert into cosign_private.instagram_performance_sync_state (
  connection_id, creator_user_id, last_attempt_at, last_success_at, state, failure_code
) values (
  'f6300000-0000-0000-0000-000000000032', 'f6100000-0000-0000-0000-000000000033',
  now() - interval '20 minutes', null, 'syncing', null
);
insert into cosign_private.youtube_performance_sync_state (
  connection_id, creator_user_id, last_attempt_at, last_success_at, state, failure_code
) values (
  'f6300000-0000-0000-0000-000000000033', 'f6100000-0000-0000-0000-000000000033',
  now() - interval '1 day', now() - interval '1 day', 'ready', null
);

select set_config('request.jwt.claim.sub', 'f6100000-0000-0000-0000-000000000031', false);
select set_config('request.jwt.claim.aal', 'aal2', false);
insert into cosign_private.staff_accounts(user_id)
values ('f6100000-0000-0000-0000-000000000031');
insert into cosign_private.staff_capabilities(user_id, capability)
values ('f6100000-0000-0000-0000-000000000031', 'staff_access:manage');

set role authenticated;
do $$
begin
  perform public.set_cosign_staff_access(
    'f6100000-0000-0000-0000-000000000032', true,
    array['integration_health:read']::text[],
    'f6400000-0000-0000-0000-000000000031'
  );
end;
$$;
reset role;

select set_config('request.jwt.claim.sub', 'f6100000-0000-0000-0000-000000000032', false);
set role authenticated;
do $$
declare v_health jsonb;
begin
  v_health := public.get_staff_integration_job_health();
  if v_health ->> 'window_days' <> '7'
      or v_health #>> '{providers,tiktok,oauth,states,pending}' <> '1'
      or v_health #>> '{providers,tiktok,oauth,attention,expired_pending}' <> '1'
      or v_health #>> '{providers,tiktok,oauth,attention,stale_processing}' <> '1'
      or v_health #>> '{providers,tiktok,oauth,errors,unknown}' <> '1'
      or v_health #>> '{providers,tiktok,sync,states,unavailable}' <> '1'
      or v_health #>> '{providers,tiktok,sync,errors,provider_error}' <> '1'
      or v_health #>> '{providers,instagram,sync,stale_syncing}' <> '1'
      or v_health #>> '{providers,instagram,oauth,errors,connection_store_failed}' <> '1'
      or v_health #>> '{providers,youtube,oauth,errors,scope_unavailable}' <> '1'
      or v_health #>> '{providers,youtube,sync,states,ready}' <> '1' then
    raise exception 'integration/job aggregates did not match synthetic state: %', v_health;
  end if;
  if pg_catalog.strpos(v_health::text, 'unrecognized-sensitive-provider-text') > 0
      or (v_health ?| array[
        'creator_user_id', 'connection_id', 'state_hash', 'provider_account_id',
        'display_handle', 'access_token', 'encrypted_tokens', 'oauth_state'
      ]) then
    raise exception 'integration/job health exposed an identifier or raw provider value';
  end if;
  if not has_function_privilege('authenticated',
        'public.get_staff_integration_job_health()', 'execute')
      or has_function_privilege('anon',
        'public.get_staff_integration_job_health()', 'execute') then
    raise exception 'integration-health RPC grants are incorrect';
  end if;
  if has_table_privilege('authenticated', 'cosign_private.tiktok_oauth_attempts', 'select')
      or has_table_privilege('authenticated', 'cosign_private.creator_performance_sync_state', 'select') then
    raise exception 'integration-health capability granted direct provider table access';
  end if;
end;
$$;
reset role;

select set_config('request.jwt.claim.aal', 'aal1', false);
set role authenticated;
do $$
declare v_denied boolean := false;
begin
  begin
    perform public.get_staff_integration_job_health();
  exception when insufficient_privilege then
    v_denied := true;
  end;
  if not v_denied then raise exception 'AAL1 Staff user read integration/job health'; end if;
end;
$$;
reset role;

do $$
begin
  if (select count(*) from public.audit_events event
      where event.actor_user_id = 'f6100000-0000-0000-0000-000000000032'
        and event.action = 'staff_integration_job_health_read'
        and event.subject_type = 'integration_job_health') <> 1 then
    raise exception 'integration/job health read was not audited exactly once';
  end if;
end;
$$;

select 'staff_integration_job_health PASS' as result;
rollback;
