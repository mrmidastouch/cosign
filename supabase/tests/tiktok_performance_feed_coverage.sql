-- Disposable-only migration regression. No provider requests or real tokens.
begin;

do $$
declare
  v_creator constant uuid := '67000000-0000-4000-8000-000000000001';
  v_connection uuid;
  v_videos jsonb := pg_catalog.jsonb_build_array(pg_catalog.jsonb_build_object(
    'content_id', '9876543210',
    'content_url', 'https://www.tiktok.com/@creator/video/9876543210',
    'content_created_at', now() - interval '1 day',
    'view_count', 1300, 'like_count', 115,
    'comment_count', 10, 'share_count', 5
  ));
  v_count integer;
begin
  if not exists (
      select 1 from pg_catalog.pg_attribute
      where attrelid = 'cosign_private.creator_performance_sync_state'::regclass
        and attname = 'feed_coverage_complete' and not attisdropped
  )
      or not has_function_privilege(
        'service_role',
        'public.record_tiktok_performance_snapshot_with_coverage(uuid,uuid,text,text[],jsonb,boolean)',
        'execute')
      or has_function_privilege(
        'authenticated',
        'public.record_tiktok_performance_snapshot_with_coverage(uuid,uuid,text,text[],jsonb,boolean)',
        'execute')
      or has_function_privilege(
        'anon',
        'public.record_tiktok_performance_snapshot_with_coverage(uuid,uuid,text,text[],jsonb,boolean)',
        'execute') then
    raise exception 'feed coverage column or service-only RPC grants are incorrect';
  end if;

  select connection.id into strict v_connection
  from public.creator_social_connections connection
  where connection.provider_account_id = 'feed-coverage-backfill-test-only';

  if not exists (
    select 1 from cosign_private.creator_performance_sync_state sync
    where sync.connection_id = v_connection
      and sync.state = 'partial' and not sync.feed_coverage_complete
  ) then
    raise exception 'legacy ready snapshot was not downgraded to unknown coverage';
  end if;

  perform set_config('request.jwt.claim.role', 'service_role', false);
  v_count := public.record_tiktok_performance_snapshot_with_coverage(
    v_creator, v_connection, 'feed-coverage-backfill-test-only',
    array['user.info.basic', 'video.list'], v_videos, true);
  if v_count <> 1 or not exists (
      select 1 from cosign_private.creator_performance_sync_state sync
      where sync.connection_id = v_connection
        and sync.state = 'ready' and sync.feed_coverage_complete
  ) then
    raise exception 'fully paged provider feed did not retain complete coverage';
  end if;

  v_count := public.record_tiktok_performance_snapshot_with_coverage(
    v_creator, v_connection, 'feed-coverage-backfill-test-only',
    array['user.info.basic', 'video.list'], v_videos, false);
  if v_count <> 1 or not exists (
      select 1 from cosign_private.creator_performance_sync_state sync
      where sync.connection_id = v_connection
        and sync.state = 'partial' and not sync.feed_coverage_complete
  ) then
    raise exception 'incomplete page coverage was marked complete';
  end if;

  -- A legacy refresh must invalidate earlier full-coverage confidence.
  v_count := public.record_tiktok_performance_snapshot(
    v_creator, v_connection, 'feed-coverage-backfill-test-only',
    array['user.info.basic', 'video.list'], v_videos);
  if v_count <> 1 or not exists (
      select 1 from cosign_private.creator_performance_sync_state sync
      where sync.connection_id = v_connection
        and sync.state = 'partial' and not sync.feed_coverage_complete
  ) then
    raise exception 'legacy snapshot refresh inherited full-feed coverage';
  end if;

  begin
    perform public.record_tiktok_performance_snapshot_with_coverage(
      v_creator, v_connection, 'feed-coverage-backfill-test-only',
      array['user.info.basic', 'video.list'], v_videos, null);
    raise exception 'null feed coverage was accepted';
  exception when sqlstate '22023' then
    null;
  end;

  -- Even direct writes cannot declare ready before the provider feed is known
  -- to be fully paged. The service wrapper is the only trusted completion.
  delete from cosign_private.creator_performance_sync_state sync
  where sync.connection_id = v_connection;
  insert into cosign_private.creator_performance_sync_state (
    connection_id, creator_user_id, last_attempt_at, last_success_at,
    state, failure_code
  ) values (v_connection, v_creator, now(), now(), 'ready', null);
  if not exists (
      select 1 from cosign_private.creator_performance_sync_state sync
      where sync.connection_id = v_connection
        and sync.state = 'partial' and not sync.feed_coverage_complete
  ) then
    raise exception 'new ready row bypassed the conservative coverage guard';
  end if;

  update cosign_private.creator_performance_sync_state sync
  set state = 'ready', feed_coverage_complete = false
  where sync.connection_id = v_connection;
  if not exists (
      select 1 from cosign_private.creator_performance_sync_state sync
      where sync.connection_id = v_connection
        and sync.state = 'partial' and not sync.feed_coverage_complete
  ) then
    raise exception 'incomplete coverage update bypassed the guard';
  end if;
end;
$$;

rollback;
