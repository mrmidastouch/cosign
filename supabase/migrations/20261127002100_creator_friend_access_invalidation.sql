-- Invalidate both participants' Friend workspace when an accepted connection
-- is removed by unfriend or block. Realtime payloads contain no relationship,
-- actor, profile, or conversation details; clients refetch through authorized
-- Friend RPCs. Publication is best-effort so a Realtime outage cannot block a
-- safety action.

create or replace function cosign_private.broadcast_creator_friend_access_change()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_recipient uuid;
  v_topic text;
begin
  if old.state is distinct from 'accepted'
      or new.state is distinct from 'removed' then
    return new;
  end if;

  -- Realtime is optional in some local/test deployments. Dynamic invocation
  -- keeps the schema migration independent from that managed extension, and
  -- each recipient attempt is isolated so one failure does not block removal.
  if pg_catalog.to_regprocedure('realtime.send(jsonb,text,text,boolean)') is null then
    return new;
  end if;

  foreach v_recipient in array array[new.user_low_id, new.user_high_id] loop
    v_topic := 'user:' || v_recipient::text || ':notifications';
    begin
      execute 'select realtime.send($1, $2, $3, $4)'
        using '{}'::jsonb, 'creator_friend_access_changed', v_topic, true;
    exception when others then
      null;
    end;
  end loop;

  return new;
end;
$$;
revoke all on function cosign_private.broadcast_creator_friend_access_change()
  from public, anon, authenticated, service_role;

drop trigger if exists creator_friend_access_realtime_invalidation
  on public.creator_friend_connections;
create trigger creator_friend_access_realtime_invalidation
  after update of state on public.creator_friend_connections
  for each row
  when (old.state = 'accepted' and new.state = 'removed')
  execute function cosign_private.broadcast_creator_friend_access_change();

comment on function cosign_private.broadcast_creator_friend_access_change() is
  'Best-effort empty private invalidation for both participants after an accepted Creator friendship is removed; no notice, push, email, or relationship details are emitted.';
