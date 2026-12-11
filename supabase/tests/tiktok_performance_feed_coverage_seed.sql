-- Disposable-only pre-migration fixture. The following migration must turn
-- this legacy ready state into partial because its feed coverage is unknown.
begin;

insert into auth.users (id, email, created_at, updated_at, confirmed_at)
values ('67000000-0000-4000-8000-000000000001',
  'feed-coverage-owner@example.test', now(), now(), now());
insert into public.profiles (id, kind, handle, display_name, owner_user_id, published_at)
values ('67100000-0000-4000-8000-000000000001', 'creator', 'feed-coverage-owner',
  'Feed Coverage Owner', '67000000-0000-4000-8000-000000000001', now());
insert into public.creator_accounts (user_id, profile_id, onboarding_state)
values ('67000000-0000-4000-8000-000000000001',
  '67100000-0000-4000-8000-000000000001', 'complete');

select set_config('request.jwt.claim.role', 'service_role', false);
set role service_role;
do $$
declare
  v_state constant text := pg_catalog.repeat('a', 64);
  v_connection jsonb;
  v_connection_id uuid;
  v_sync jsonb;
begin
  perform public.create_tiktok_performance_oauth_attempt(
    v_state, '67000000-0000-4000-8000-000000000001', 'web');
  if (select count(*) from public.claim_tiktok_oauth_attempt(v_state, 'web', null)) <> 1 then
    raise exception 'pre-migration performance OAuth attempt could not be claimed';
  end if;
  v_connection := public.store_tiktok_oauth_connection(
    v_state, 'feed-coverage-backfill-test-only', 'Feed Coverage Test Creator',
    pg_catalog.repeat('T', 48), 'abcdefghijklmnop', now() + interval '1 day',
    now() + interval '365 days', array['user.info.basic', 'video.list']);
  v_connection_id := (v_connection ->> 'id')::uuid;
  v_sync := public.begin_tiktok_performance_sync(
    '67000000-0000-4000-8000-000000000001', v_connection_id);
  if v_sync ->> 'status' <> 'ready' then
    raise exception 'pre-migration performance sync did not start';
  end if;
  if public.record_tiktok_performance_snapshot(
      '67000000-0000-4000-8000-000000000001', v_connection_id,
      'feed-coverage-backfill-test-only',
      array['user.info.basic', 'video.list'],
      pg_catalog.jsonb_build_array(pg_catalog.jsonb_build_object(
        'content_id', '9876543210',
        'content_url', 'https://www.tiktok.com/@creator/video/9876543210',
        'content_created_at', now() - interval '1 day',
        'view_count', 1200, 'like_count', 110,
        'comment_count', 9, 'share_count', 4
      ))) <> 1 then
    raise exception 'pre-migration snapshot was not recorded';
  end if;
end;
$$;
reset role;

do $$
begin
  if not exists (
      select 1 from cosign_private.creator_performance_sync_state sync
      join public.creator_social_connections connection
        on connection.id = sync.connection_id
      where connection.provider_account_id = 'feed-coverage-backfill-test-only'
        and sync.state = 'ready'
  ) then
    raise exception 'legacy fixture did not reach ready before coverage migration';
  end if;
end;
$$;
commit;
