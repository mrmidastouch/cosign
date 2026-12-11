-- Distinguish a fully paged TikTok video feed from the bounded latest-100
-- snapshot. A missing campaign post is only described as absent after a
-- successful complete feed read; capped reads remain explicitly partial.

begin;

alter table cosign_private.creator_performance_sync_state
  add column feed_coverage_complete boolean not null default false;

alter table cosign_private.creator_performance_sync_state
  drop constraint creator_performance_sync_state_state_check;
alter table cosign_private.creator_performance_sync_state
  add constraint creator_performance_sync_state_state_check
  check (state in ('never_synced', 'syncing', 'ready', 'partial', 'unavailable'));

-- Coverage from earlier snapshots is unknown, so never treat an old `ready`
-- row as a fully paged feed. New rows written by the legacy snapshot reducer
-- are likewise conservatively partial until the wrapper records coverage.
update cosign_private.creator_performance_sync_state
  set state = 'partial', feed_coverage_complete = false
  where state = 'ready';

create function cosign_private.guard_tiktok_feed_coverage_state()
returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.state = 'ready' then
    if tg_op = 'INSERT' then
      new.state := 'partial';
      new.feed_coverage_complete := false;
    elsif new.last_success_at is distinct from old.last_success_at then
      new.state := 'partial';
      new.feed_coverage_complete := false;
    elsif not new.feed_coverage_complete then
      new.state := 'partial';
    end if;
  end if;
  return new;
end;
$$;
revoke all on function cosign_private.guard_tiktok_feed_coverage_state()
  from public, anon, authenticated, service_role;
create trigger creator_performance_sync_coverage_guard
  before insert or update on cosign_private.creator_performance_sync_state
  for each row execute function cosign_private.guard_tiktok_feed_coverage_state();

create function public.record_tiktok_performance_snapshot_with_coverage(
  p_creator_user_id uuid,
  p_connection_id uuid,
  p_provider_account_id text,
  p_granted_scopes text[],
  p_videos jsonb,
  p_feed_coverage_complete boolean
)
returns integer
language plpgsql security definer set search_path = '' as $$
declare
  v_count integer;
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'service_role' then
    raise exception 'performance_service_role_required' using errcode = '42501';
  end if;
  if p_feed_coverage_complete is null then
    raise exception 'invalid_performance_coverage' using errcode = '22023';
  end if;

  -- The existing reducer validates and atomically replaces provider-verified
  -- snapshots. Calling it and writing coverage here keeps both changes in one
  -- database transaction, so a new list can never inherit stale coverage.
  v_count := public.record_tiktok_performance_snapshot(
    p_creator_user_id,
    p_connection_id,
    p_provider_account_id,
    p_granted_scopes,
    p_videos
  );

  update cosign_private.creator_performance_sync_state sync
    set feed_coverage_complete = p_feed_coverage_complete,
        state = case when p_feed_coverage_complete then 'ready' else 'partial' end,
        failure_code = null
    where sync.connection_id = p_connection_id
      and sync.creator_user_id = p_creator_user_id
      and sync.state in ('ready', 'partial');
  if not found then
    raise exception 'performance_coverage_state_conflict' using errcode = '40001';
  end if;
  return v_count;
end;
$$;
revoke all on function public.record_tiktok_performance_snapshot_with_coverage(
  uuid, uuid, text, text[], jsonb, boolean
) from public, anon, authenticated;
grant execute on function public.record_tiktok_performance_snapshot_with_coverage(
  uuid, uuid, text, text[], jsonb, boolean
) to service_role;

comment on column cosign_private.creator_performance_sync_state.feed_coverage_complete is
  'True only when TikTok reported no further pages during the latest successful video.list feed sync; false means absence cannot be inferred.';

commit;
