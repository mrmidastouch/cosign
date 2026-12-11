-- Keep persisted snapshots and the service-role writer on the exact 28-day
-- reporting interval emitted by youtube-performance. The interval is UTC and
-- inclusive: start = end - 27 days.
begin;

do $$
begin
  if exists (
    select 1
    from cosign_private.youtube_performance_snapshots snapshot
    where snapshot.period_end <> snapshot.period_start + 27
  ) then
    raise exception 'existing_youtube_snapshot_period_mismatch';
  end if;
end;
$$;

alter table cosign_private.youtube_performance_snapshots
  add constraint youtube_snapshot_exact_28_day_period
  check (period_end = period_start + 27);

create or replace function public.record_youtube_performance_snapshot(
  p_creator_user_id uuid, p_connection_id uuid, p_channel_id text,
  p_period_start date, p_period_end date, p_rows jsonb
)
returns integer
language plpgsql security definer set search_path = ''
as $$
declare v_count integer;
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'service_role' then
    raise exception 'youtube_service_role_required' using errcode = '42501';
  end if;
  if p_period_start is null or p_period_end is null
      or p_period_start <> p_period_end - 27
      or p_period_end > current_date - 1
      or p_rows is null or pg_catalog.jsonb_typeof(p_rows) <> 'array'
      or pg_catalog.jsonb_array_length(p_rows) > 200 then
    raise exception 'invalid_youtube_snapshot' using errcode = '22023';
  end if;
  if not exists (
    select 1 from cosign_private.youtube_connection_credentials credentials
    where credentials.connection_id = p_connection_id
      and credentials.creator_user_id = p_creator_user_id
      and credentials.channel_id = p_channel_id
  ) then
    raise exception 'youtube_connection_unavailable' using errcode = '42501';
  end if;
  delete from cosign_private.youtube_performance_snapshots snapshot
    where snapshot.connection_id = p_connection_id
      and snapshot.creator_user_id = p_creator_user_id;
  insert into cosign_private.youtube_performance_snapshots (
    creator_user_id, connection_id, channel_id, video_id,
    period_start, period_end, view_count, like_count, comment_count,
    share_count, estimated_minutes_watched, retrieved_at
  )
  select p_creator_user_id, p_connection_id, p_channel_id, rows.video_id,
    p_period_start, p_period_end, rows.view_count, rows.like_count,
    rows.comment_count, rows.share_count, rows.estimated_minutes_watched,
    pg_catalog.clock_timestamp()
  from pg_catalog.jsonb_to_recordset(p_rows) as rows(
    video_id text, view_count bigint, like_count bigint,
    comment_count bigint, share_count bigint,
    estimated_minutes_watched bigint
  )
  where rows.video_id ~ '^[A-Za-z0-9_-]{11}$'
    and rows.view_count >= 0 and rows.like_count >= 0
    and rows.comment_count >= 0 and rows.share_count >= 0
    and rows.estimated_minutes_watched >= 0;
  get diagnostics v_count = row_count;
  if v_count <> pg_catalog.jsonb_array_length(p_rows) then
    raise exception 'invalid_youtube_snapshot_rows' using errcode = '22023';
  end if;
  update cosign_private.youtube_performance_sync_state sync_state
    set state = 'ready', failure_code = null,
        last_success_at = pg_catalog.clock_timestamp()
    where sync_state.connection_id = p_connection_id
      and sync_state.creator_user_id = p_creator_user_id;
  update public.creator_social_connections connection
    set last_synced_at = pg_catalog.clock_timestamp()
    where connection.id = p_connection_id
      and connection.creator_user_id = p_creator_user_id
      and connection.platform = 'youtube';
  return v_count;
end;
$$;
revoke all on function public.record_youtube_performance_snapshot(uuid, uuid, text, date, date, jsonb)
  from public, anon, authenticated;
grant execute on function public.record_youtube_performance_snapshot(uuid, uuid, text, date, date, jsonb)
  to service_role;

commit;
