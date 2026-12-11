-- Deliver payload-free message invalidations only to active Circle members.
-- Clients refetch message content through list_creator_circle_messages.
-- Test: creator_circle_message_realtime.sql covers member scoping, redaction,
-- no-content payloads, and resistance to unrelated permissive policies.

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

grant usage on schema realtime to authenticated;
grant select on table realtime.messages to authenticated;
revoke select on table realtime.messages from public, anon;
revoke insert, update, delete, truncate, references, trigger
  on table realtime.messages from public, anon, authenticated;

create or replace function cosign_private.can_read_creator_circle_message_topic(
  p_topic text
)
returns boolean
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_parts text[];
begin
  v_parts := pg_catalog.regexp_match(
    p_topic,
    '^circle:([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}):channel:([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}):messages$'
  );
  if v_parts is null or auth.uid() is null then
    return false;
  end if;

  return exists (
    select 1
    from public.creator_circle_memberships membership
    join public.creator_circle_channels channel
      on channel.circle_id = membership.circle_id
    where membership.circle_id = v_parts[1]::uuid
      and channel.id = v_parts[2]::uuid
      and membership.user_id = auth.uid()
      and membership.state = 'member'
  );
end;
$$;
revoke all on function cosign_private.can_read_creator_circle_message_topic(text)
  from public, anon, authenticated;
grant execute on function cosign_private.can_read_creator_circle_message_topic(text)
  to authenticated;
comment on function cosign_private.can_read_creator_circle_message_topic(text) is
  'Boolean-only Realtime authorization for members of the Circle owning a message channel; does not expose Circle records.';

do $$
begin
  if not exists (
    select 1 from pg_catalog.pg_policies
    where schemaname = 'realtime' and tablename = 'messages'
      and policyname = 'cosign_circle_message_broadcast_no_anon_read'
  ) then
    execute $policy$
      create policy cosign_circle_message_broadcast_no_anon_read
        on realtime.messages as restrictive for select to anon
        using (false)
    $policy$;
  end if;
  if not exists (
    select 1 from pg_catalog.pg_policies
    where schemaname = 'realtime' and tablename = 'messages'
      and policyname = 'cosign_circle_message_broadcast_member'
  ) then
    execute $policy$
      create policy cosign_circle_message_broadcast_member
        on realtime.messages as permissive for select to authenticated
        using (
          extension = 'broadcast'
          and topic = (select realtime.topic())
          and (select cosign_private.can_read_creator_circle_message_topic(topic))
        )
    $policy$;
  end if;
  if not exists (
    select 1 from pg_catalog.pg_policies
    where schemaname = 'realtime' and tablename = 'messages'
      and policyname = 'cosign_circle_message_broadcast_member_guard'
  ) then
    execute $policy$
      create policy cosign_circle_message_broadcast_member_guard
        on realtime.messages as restrictive for select to authenticated
        using (
          topic not like 'circle:%'
          or (
            extension = 'broadcast'
            and topic = (select realtime.topic())
            and (select cosign_private.can_read_creator_circle_message_topic(topic))
          )
        )
    $policy$;
  end if;
end;
$$;

comment on policy cosign_circle_message_broadcast_member on realtime.messages is
  'Circle message Broadcasts are readable only by authenticated members of the matching Circle.';
comment on policy cosign_circle_message_broadcast_member_guard on realtime.messages is
  'Prevents unrelated permissive policies from widening Circle message topic access.';

create or replace function cosign_private.broadcast_creator_circle_message_change()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if TG_OP = 'UPDATE'
      and old.redacted_at is not distinct from new.redacted_at then
    return new;
  end if;

  perform realtime.send(
    '{}'::jsonb,
    'circle_messages_changed',
    'circle:' || new.circle_id::text
      || ':channel:' || new.channel_id::text || ':messages',
    true
  );
  return new;
end;
$$;
revoke all on function cosign_private.broadcast_creator_circle_message_change()
  from public, anon, authenticated;

drop trigger if exists creator_circle_message_broadcast_insert
  on public.creator_circle_messages;
create trigger creator_circle_message_broadcast_insert
  after insert on public.creator_circle_messages
  for each row execute function cosign_private.broadcast_creator_circle_message_change();

drop trigger if exists creator_circle_message_broadcast_redaction
  on public.creator_circle_messages;
create trigger creator_circle_message_broadcast_redaction
  after update of redacted_at on public.creator_circle_messages
  for each row execute function cosign_private.broadcast_creator_circle_message_change();

comment on function cosign_private.broadcast_creator_circle_message_change() is
  'Emits an empty private Broadcast invalidation after a Circle message or redaction changes; content stays behind the member-authorized RPC.';
