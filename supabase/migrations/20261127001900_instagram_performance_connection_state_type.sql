begin;

-- The connection state is an enum, while this public reader promises text.
-- PL/pgSQL checks the result types even when the Creator has no Instagram row.
create or replace function public.get_my_instagram_performance()
returns table (
  connection_id uuid,
  display_handle text,
  connection_state text,
  sync_state text,
  failure_code text,
  last_success_at timestamptz,
  follower_count bigint,
  media_count bigint,
  retrieved_at timestamptz,
  verified boolean
)
language plpgsql stable security definer set search_path = ''
as $$
begin
  if auth.uid() is null then
    raise exception 'authentication_required' using errcode = '42501';
  end if;
  return query
    select connection.id, connection.display_handle, connection.state::text,
           coalesce(sync.state, 'never_synced'), sync.failure_code, sync.last_success_at,
           snapshot.follower_count, snapshot.media_count, snapshot.retrieved_at, snapshot.verified
    from public.creator_social_connections connection
    left join cosign_private.instagram_performance_sync_state sync
      on sync.connection_id = connection.id and sync.creator_user_id = connection.creator_user_id
    left join cosign_private.instagram_performance_snapshots snapshot
      on snapshot.connection_id = connection.id and snapshot.creator_user_id = connection.creator_user_id
    where connection.creator_user_id = auth.uid() and connection.platform = 'instagram'
      and connection.state in ('connected', 'healthy', 'permission_limited')
    order by connection.display_handle collate "C", connection.id;
end;
$$;

commit;
