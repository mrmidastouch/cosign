begin;
-- Non-awarding evidence of a successful authenticated manual metrics refresh.
-- Scheduled TikTok and campaign-post refreshes use the existing writers.
create table cosign_private.daily_quest_social_metric_refresh_evidence (
  id uuid primary key default gen_random_uuid(),
  creator_user_id uuid not null references auth.users(id) on delete cascade,
  connection_id uuid not null,
  platform text not null check (platform in ('instagram', 'tiktok')),
  observed_at timestamptz not null default pg_catalog.clock_timestamp(),
  constraint daily_quest_social_metric_refresh_owner_fk
    foreign key (connection_id, creator_user_id)
    references public.creator_social_connections(id, creator_user_id) on delete cascade
);
create index daily_quest_social_metric_refresh_owner_time_idx
  on cosign_private.daily_quest_social_metric_refresh_evidence (creator_user_id, observed_at desc);
alter table cosign_private.daily_quest_social_metric_refresh_evidence enable row level security;
revoke all on cosign_private.daily_quest_social_metric_refresh_evidence from public, anon, authenticated, service_role;

create function public.finish_instagram_performance_sync_with_daily_evidence(
  p_creator_user_id uuid, p_connection_id uuid, p_follower_count bigint,
  p_media_count bigint, p_retrieved_at timestamptz
) returns boolean language plpgsql security definer set search_path = '' as $$
declare v_saved boolean;
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'service_role' then
    raise exception 'instagram_performance_service_role_required' using errcode = '42501';
  end if;
  perform 1 from public.creator_social_connections connection
    where connection.id = p_connection_id and connection.creator_user_id = p_creator_user_id
      and connection.platform = 'instagram' and connection.state in ('connected', 'healthy', 'permission_limited')
    for share;
  if not found then return false; end if;
  v_saved := public.finish_instagram_performance_sync(
    p_creator_user_id, p_connection_id, p_follower_count, p_media_count, p_retrieved_at
  );
  if v_saved then
    insert into cosign_private.daily_quest_social_metric_refresh_evidence (creator_user_id, connection_id, platform)
      values (p_creator_user_id, p_connection_id, 'instagram');
  end if;
  return v_saved;
end;
$$;
revoke all on function public.finish_instagram_performance_sync_with_daily_evidence(uuid, uuid, bigint, bigint, timestamptz)
  from public, anon, authenticated;
grant execute on function public.finish_instagram_performance_sync_with_daily_evidence(uuid, uuid, bigint, bigint, timestamptz) to service_role;

create function public.record_tiktok_performance_snapshot_with_daily_evidence(
  p_creator_user_id uuid, p_connection_id uuid, p_provider_account_id text,
  p_granted_scopes text[], p_videos jsonb, p_feed_coverage_complete boolean
) returns integer language plpgsql security definer set search_path = '' as $$
declare v_count integer;
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'service_role' then
    raise exception 'performance_service_role_required' using errcode = '42501';
  end if;
  perform 1 from public.creator_social_connections connection
    where connection.id = p_connection_id and connection.creator_user_id = p_creator_user_id
      and connection.platform = 'tiktok' and connection.state in ('connected', 'healthy', 'permission_limited')
    for share;
  if not found then raise exception 'performance_connection_unavailable' using errcode = '42501'; end if;
  v_count := public.record_tiktok_performance_snapshot_with_coverage(
    p_creator_user_id, p_connection_id, p_provider_account_id, p_granted_scopes, p_videos, p_feed_coverage_complete
  );
  if v_count > 0 then
    insert into cosign_private.daily_quest_social_metric_refresh_evidence (creator_user_id, connection_id, platform)
      values (p_creator_user_id, p_connection_id, 'tiktok');
  end if;
  return v_count;
end;
$$;
revoke all on function public.record_tiktok_performance_snapshot_with_daily_evidence(uuid, uuid, text, text[], jsonb, boolean)
  from public, anon, authenticated;
grant execute on function public.record_tiktok_performance_snapshot_with_daily_evidence(uuid, uuid, text, text[], jsonb, boolean) to service_role;
commit;
