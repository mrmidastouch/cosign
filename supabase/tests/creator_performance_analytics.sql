-- Disposable-only migration regression. No provider requests or real tokens.
begin;

do $$
begin
  if not (select relrowsecurity from pg_catalog.pg_class
      where oid = 'cosign_private.creator_performance_snapshots'::regclass)
      or not (select relrowsecurity from pg_catalog.pg_class
        where oid = 'cosign_private.creator_performance_sync_state'::regclass)
      or has_table_privilege('anon', 'cosign_private.creator_performance_snapshots', 'select')
      or has_table_privilege('authenticated', 'cosign_private.creator_performance_snapshots', 'select')
      or has_table_privilege('service_role', 'cosign_private.creator_performance_snapshots', 'select')
      or has_function_privilege('anon', 'public.begin_tiktok_performance_sync(uuid,uuid)', 'execute')
      or has_function_privilege('authenticated', 'public.record_tiktok_performance_snapshot(uuid,uuid,text,text[],jsonb)', 'execute')
      or not has_function_privilege('service_role', 'public.begin_tiktok_performance_sync(uuid,uuid)', 'execute')
      or not has_function_privilege('authenticated', 'public.get_my_creator_performance()', 'execute') then
    raise exception 'Creator performance tables or RPC grants are not owner-fenced';
  end if;
end;
$$;

insert into auth.users (id, email, created_at, updated_at, confirmed_at)
values
  ('66000000-0000-4000-8000-000000000001', 'performance-owner@example.test', now(), now(), now()),
  ('66000000-0000-4000-8000-000000000002', 'performance-other@example.test', now(), now(), now());
insert into public.profiles (id, kind, handle, display_name, owner_user_id, published_at)
values ('66100000-0000-4000-8000-000000000001', 'creator', 'performance-owner',
  'Performance Owner', '66000000-0000-4000-8000-000000000001', now());
insert into public.creator_accounts (user_id, profile_id, onboarding_state)
values ('66000000-0000-4000-8000-000000000001',
  '66100000-0000-4000-8000-000000000001', 'complete');

select set_config('request.jwt.claim.role', 'service_role', false);
set role service_role;
do $$
declare
  v_state constant text := pg_catalog.repeat('f', 64);
  v_attempt_scopes text[];
  v_connection jsonb;
  v_connection_id uuid;
  v_sync jsonb;
  v_saved_count integer;
begin
  perform public.create_tiktok_performance_oauth_attempt(
    v_state, '66000000-0000-4000-8000-000000000001', 'web');
  v_attempt_scopes := public.get_tiktok_oauth_attempt_scopes(v_state);
  if v_attempt_scopes <> array['user.info.basic', 'video.list']::text[] then
    raise exception 'performance consent did not request its explicit scope';
  end if;
  if (select count(*) from public.claim_tiktok_oauth_attempt(v_state, 'web', null)) <> 1 then
    raise exception 'performance OAuth attempt could not be claimed';
  end if;
  begin
    perform public.store_tiktok_oauth_connection(
      v_state, 'performance-open-id-test-only', 'Performance Test Creator',
      pg_catalog.repeat('T', 48), 'abcdefghijklmnop', now() + interval '1 day',
      now() + interval '365 days', array['user.info.basic']);
    raise exception 'performance OAuth attempt stored a grant missing video.list';
  exception when sqlstate '22023' then
    null;
  end;
  v_connection := public.store_tiktok_oauth_connection(
    v_state, 'performance-open-id-test-only', 'Performance Test Creator',
    pg_catalog.repeat('T', 48), 'abcdefghijklmnop', now() + interval '1 day',
    now() + interval '365 days', array['user.info.basic', 'video.list']);
  v_connection_id := (v_connection ->> 'id')::uuid;
  perform pg_catalog.set_config(
    'cosign.test.performance_connection_id', v_connection_id::text, false);
  v_sync := public.begin_tiktok_performance_sync(
    '66000000-0000-4000-8000-000000000001', v_connection_id);
  if v_sync ->> 'status' <> 'ready'
      or not ((v_sync -> 'granted_scopes') @> '["video.list"]'::jsonb) then
    raise exception 'authorized account did not enter performance sync';
  end if;
  v_saved_count := public.record_tiktok_performance_snapshot(
    '66000000-0000-4000-8000-000000000001', v_connection_id,
    'performance-open-id-test-only', array['user.info.basic', 'video.list'],
    pg_catalog.jsonb_build_array(pg_catalog.jsonb_build_object(
      'content_id', '1234567890',
      'content_url', 'https://www.tiktok.com/@creator/video/1234567890',
      'content_created_at', now() - interval '1 day',
      'view_count', 1200, 'like_count', 110, 'comment_count', 9, 'share_count', 4
    )));
  if v_saved_count <> 1 then raise exception 'provider snapshot was not saved'; end if;
end;
$$;
reset role;

select set_config('request.jwt.claim.role', 'authenticated', false);
select set_config('request.jwt.claim.sub', '66000000-0000-4000-8000-000000000002', false);
set role authenticated;
do $$
begin
  if (select count(*) from public.get_my_creator_performance()) <> 0 then
    raise exception 'another Creator can read the owner’s performance snapshots';
  end if;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub', '66000000-0000-4000-8000-000000000001', false);
set role authenticated;
do $$
begin
  if (select count(*) from public.get_my_creator_performance()) <> 1 then
    raise exception 'owner cannot read its own provider snapshot';
  end if;
end;
$$;
reset role;

select set_config('request.jwt.claim.role', 'service_role', false);
set role service_role;
select public.finish_tiktok_disconnect(
  '66000000-0000-4000-8000-000000000001',
  current_setting('cosign.test.performance_connection_id')::uuid, true);
reset role;

do $$
begin
  if exists (select 1 from cosign_private.creator_performance_snapshots
      where creator_user_id = '66000000-0000-4000-8000-000000000001')
      or exists (select 1 from cosign_private.creator_performance_sync_state
      where creator_user_id = '66000000-0000-4000-8000-000000000001') then
    raise exception 'disconnect did not purge provider snapshots and sync state';
  end if;
end;
$$;

rollback;
