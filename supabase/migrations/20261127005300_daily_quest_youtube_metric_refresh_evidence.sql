begin;

-- Evidence only: this neither assigns a task nor awards Credits. The dedicated
-- service entry point is used only by the authenticated manual report refresh.
create table cosign_private.daily_quest_youtube_metric_refresh_evidence (
  id uuid primary key default gen_random_uuid(),
  creator_user_id uuid not null references auth.users(id) on delete cascade,
  connection_id uuid not null,
  period_start date not null,
  period_end date not null,
  verified_video_count integer not null check (verified_video_count between 1 and 200),
  observed_at timestamptz not null default pg_catalog.clock_timestamp(),
  constraint daily_quest_youtube_metric_refresh_owner_fk
    foreign key (connection_id, creator_user_id)
    references public.creator_social_connections(id, creator_user_id) on delete cascade,
  constraint daily_quest_youtube_metric_refresh_period_check
    check (period_start = period_end - 27)
);
create index daily_quest_youtube_metric_refresh_owner_time_idx
  on cosign_private.daily_quest_youtube_metric_refresh_evidence (creator_user_id, observed_at desc);
alter table cosign_private.daily_quest_youtube_metric_refresh_evidence enable row level security;
revoke all on cosign_private.daily_quest_youtube_metric_refresh_evidence from public, anon, authenticated, service_role;

create function public.record_youtube_performance_snapshot_with_daily_evidence(
  p_creator_user_id uuid, p_connection_id uuid, p_channel_id text,
  p_period_start date, p_period_end date, p_rows jsonb
) returns integer language plpgsql security definer set search_path = '' as $$
declare v_count integer;
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'service_role' then
    raise exception 'youtube_service_role_required' using errcode = '42501';
  end if;
  perform 1 from public.creator_social_connections connection
    where connection.id = p_connection_id and connection.creator_user_id = p_creator_user_id
      and connection.platform = 'youtube' and connection.state in ('connected', 'healthy', 'permission_limited')
    for share;
  if not found then raise exception 'youtube_connection_unavailable' using errcode = '42501'; end if;
  -- The existing service function validates ownership, the selected channel,
  -- provider period and every metric row. Both writes commit or roll back.
  v_count := public.record_youtube_performance_snapshot(
    p_creator_user_id, p_connection_id, p_channel_id, p_period_start, p_period_end, p_rows
  );
  if v_count > 0 then
    insert into cosign_private.daily_quest_youtube_metric_refresh_evidence
      (creator_user_id, connection_id, period_start, period_end, verified_video_count)
    values (p_creator_user_id, p_connection_id, p_period_start, p_period_end, v_count);
  end if;
  return v_count;
end;
$$;
revoke all on function public.record_youtube_performance_snapshot_with_daily_evidence(uuid, uuid, text, date, date, jsonb)
  from public, anon, authenticated;
grant execute on function public.record_youtube_performance_snapshot_with_daily_evidence(uuid, uuid, text, date, date, jsonb)
  to service_role;
comment on function public.record_youtube_performance_snapshot_with_daily_evidence(uuid, uuid, text, date, date, jsonb) is
  'Service-only manual YouTube report persistence with non-awarding verified refresh evidence.';

commit;
