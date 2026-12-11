-- Invalidate the notification feed over a private, user-scoped Broadcast
-- channel. The payload contains no notification content or identifiers; the
-- client refetches through the existing owner-authorized list/count RPCs.
-- Access: authenticated users can read only their own `user:<uuid>:notifications`
-- Broadcast topic. A restrictive guard keeps another permissive Realtime policy
-- from widening access to notification topics.
-- Test: in_app_notification_realtime_broadcast.sql covers insert/read events,
-- payload minimization, and cross-user channel authorization.

-- Supabase owns `realtime.messages` with `supabase_realtime_admin`, so customer
-- migrations cannot enable RLS on this managed relation. Realtime creates it
-- with RLS enabled; fail closed if that prerequisite ever changes.
do $$
begin
  if not coalesce((
    select relrowsecurity from pg_catalog.pg_class
    where oid = 'realtime.messages'::regclass
  ), false) then
    raise exception 'RLS must already be enabled on realtime.messages';
  end if;
end;
$$;

-- Attempt to remove direct grants. Supabase may own the managed table's ACL, so
-- the restrictive role policies below also enforce these denials under RLS.
revoke select on table realtime.messages from public, anon;
revoke insert, update, delete, truncate, references, trigger
  on table realtime.messages from public, anon, authenticated;
grant usage on schema realtime to authenticated;
grant select on table realtime.messages to authenticated;

do $$
begin
  if not exists (
    select 1 from pg_catalog.pg_policies
    where schemaname = 'realtime' and tablename = 'messages'
      and policyname = 'cosign_notification_broadcast_no_anon_read'
  ) then
    execute $policy$
      create policy cosign_notification_broadcast_no_anon_read
        on realtime.messages as restrictive for select to anon
        using (false)
    $policy$;
  end if;
  if not exists (
    select 1 from pg_catalog.pg_policies
    where schemaname = 'realtime' and tablename = 'messages'
      and policyname = 'cosign_notification_broadcast_owner'
  ) then
    execute $policy$
      create policy cosign_notification_broadcast_owner
        on realtime.messages as permissive for select to authenticated
        using (
          extension = 'broadcast'
          and topic = (select realtime.topic())
          and topic = 'user:' || (select auth.uid())::text || ':notifications'
        )
    $policy$;
  end if;
end;
$$;

-- RLS permissive policies are ORed together. Keep notification topics scoped
-- even if a separate feature adds a broader permissive policy on this shared
-- Realtime table. Other topic namespaces are unaffected by this guard.
do $$
begin
  if not exists (
    select 1 from pg_catalog.pg_policies
    where schemaname = 'realtime' and tablename = 'messages'
      and policyname = 'cosign_notification_broadcast_owner_guard'
  ) then
    execute $policy$
      create policy cosign_notification_broadcast_owner_guard
        on realtime.messages as restrictive for select to authenticated
        using (
          topic not like 'user:%:notifications'
          or (
            topic = (select realtime.topic())
            and topic = 'user:' || (select auth.uid())::text || ':notifications'
          )
        )
    $policy$;
  end if;
end;
$$;

-- The managed table currently grants INSERT/UPDATE to client roles. RLS must
-- deny these even if a later feature adds a permissive policy; Cosign sends
-- notification Broadcasts from its server-side trigger, never from clients.
do $$
begin
  if not exists (
    select 1 from pg_catalog.pg_policies
    where schemaname = 'realtime' and tablename = 'messages'
      and policyname = 'cosign_notification_broadcast_no_client_insert'
  ) then
    execute $policy$
      create policy cosign_notification_broadcast_no_client_insert
        on realtime.messages as restrictive for insert to anon, authenticated
        with check (false)
    $policy$;
  end if;
  if not exists (
    select 1 from pg_catalog.pg_policies
    where schemaname = 'realtime' and tablename = 'messages'
      and policyname = 'cosign_notification_broadcast_no_client_update'
  ) then
    execute $policy$
      create policy cosign_notification_broadcast_no_client_update
        on realtime.messages as restrictive for update to anon, authenticated
        using (false) with check (false)
    $policy$;
  end if;
end;
$$;

comment on policy cosign_notification_broadcast_owner on realtime.messages is
  'Authenticated users may read Broadcast events only on their own notification topic.';
comment on policy cosign_notification_broadcast_owner_guard on realtime.messages is
  'Prevents other permissive policies from widening notification-topic access.';

create or replace function cosign_private.broadcast_in_app_notification_change()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_topic text := 'user:' || new.recipient_user_id::text || ':notifications';
begin
  if TG_OP = 'UPDATE'
      and old.read_at is not distinct from new.read_at then
    return new;
  end if;

  perform realtime.send(
    '{}'::jsonb,
    'notifications_changed',
    v_topic,
    true
  );
  return new;
end;
$$;
revoke all on function cosign_private.broadcast_in_app_notification_change()
  from public, anon, authenticated;

drop trigger if exists in_app_notification_broadcast_insert
  on public.in_app_notifications;
create trigger in_app_notification_broadcast_insert
  after insert on public.in_app_notifications
  for each row execute function
    cosign_private.broadcast_in_app_notification_change();

drop trigger if exists in_app_notification_broadcast_read_at
  on public.in_app_notifications;
create trigger in_app_notification_broadcast_read_at
  after update of read_at on public.in_app_notifications
  for each row execute function
    cosign_private.broadcast_in_app_notification_change();

comment on function cosign_private.broadcast_in_app_notification_change() is
  'Emits an empty private Broadcast invalidation after notification creation or read-state changes; clients refetch with owner-scoped RPCs.';
