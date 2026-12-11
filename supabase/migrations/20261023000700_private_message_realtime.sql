-- Publish empty private Realtime Broadcast invalidations for deal messages and
-- campaign room messages. Message content remains available only through the
-- existing party-authorized list RPCs.
-- Topics/events:
--   deal:<deal_uuid>:messages -> deal_messages_changed
--   campaign:<campaign_uuid>:channel:<main|announcement>:messages
--     -> campaign_room_messages_changed
-- RLS: current deal parties and campaign room readers only. A restrictive
-- guard prevents unrelated permissive policies on realtime.messages from
-- widening either private namespace.
-- Test: private_message_realtime.sql covers participant access, role and
-- membership checks, empty payloads, content isolation, and anti-widening.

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

-- Realtime owns this managed table in Supabase. Restrict client access to a
-- read-only authenticated surface; server-side triggers publish the events.
revoke select on table realtime.messages from public, anon;
revoke insert, update, delete, truncate, references, trigger
  on table realtime.messages from public, anon, authenticated;
grant usage on schema realtime to authenticated;
grant select on table realtime.messages to authenticated;

create or replace function cosign_private.can_read_private_message_topic(
  p_topic text
)
returns boolean
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_parts text[];
  v_actor uuid := auth.uid();
begin
  if v_actor is null or p_topic is null then
    return false;
  end if;

  v_parts := pg_catalog.regexp_match(
    p_topic,
    '^deal:([0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}):messages$'
  );
  if v_parts is not null then
    return exists (
      select 1
      from public.deals deal
      where deal.id = v_parts[1]::uuid
        and (
          deal.creator_user_id = v_actor
          or exists (
            select 1
            from public.brand_memberships membership
            where membership.workspace_id = deal.brand_workspace_id
              and membership.user_id = v_actor
              and membership.revoked_at is null
              and membership.role <> ''
          )
        )
    );
  end if;

  v_parts := pg_catalog.regexp_match(
    p_topic,
    '^campaign:([0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}):channel:(main|announcement):messages$'
  );
  if v_parts is not null then
    return exists (
      select 1
      from public.campaigns campaign
      where campaign.id = v_parts[1]::uuid
        and (
          exists (
            select 1
            from public.brand_memberships membership
            where membership.workspace_id = campaign.brand_workspace_id
              and membership.user_id = v_actor
              and membership.revoked_at is null
              and membership.role <> ''
          )
          or exists (
            select 1
            from public.deals deal
            where deal.campaign_id = campaign.id
              and deal.creator_user_id = v_actor
          )
        )
    );
  end if;

  return false;
end;
$$;
revoke all on function cosign_private.can_read_private_message_topic(text)
  from public, anon, authenticated;
grant execute on function cosign_private.can_read_private_message_topic(text)
  to authenticated;
comment on function cosign_private.can_read_private_message_topic(text) is
  'Boolean-only Realtime authorization for current deal parties or campaign room readers; never returns message data.';

do $$
begin
  if not exists (
    select 1 from pg_catalog.pg_policies
    where schemaname = 'realtime' and tablename = 'messages'
      and policyname = 'cosign_private_message_broadcast_no_anon_read'
  ) then
    execute $policy$
      create policy cosign_private_message_broadcast_no_anon_read
        on realtime.messages as restrictive for select to anon
        using (false)
    $policy$;
  end if;

  if not exists (
    select 1 from pg_catalog.pg_policies
    where schemaname = 'realtime' and tablename = 'messages'
      and policyname = 'cosign_private_message_broadcast_reader'
  ) then
    execute $policy$
      create policy cosign_private_message_broadcast_reader
        on realtime.messages as permissive for select to authenticated
        using (
          extension = 'broadcast'
          and topic = (select realtime.topic())
          and (select cosign_private.can_read_private_message_topic(topic))
        )
    $policy$;
  end if;

  if not exists (
    select 1 from pg_catalog.pg_policies
    where schemaname = 'realtime' and tablename = 'messages'
      and policyname = 'cosign_private_message_broadcast_reader_guard'
  ) then
    execute $policy$
      create policy cosign_private_message_broadcast_reader_guard
        on realtime.messages as restrictive for select to authenticated
        using (
          (topic not like 'deal:%' and topic not like 'campaign:%')
          or (
            extension = 'broadcast'
            and topic = (select realtime.topic())
            and (select cosign_private.can_read_private_message_topic(topic))
          )
        )
    $policy$;
  end if;
end;
$$;

comment on policy cosign_private_message_broadcast_reader
  on realtime.messages is
  'Allows authenticated parties to read only their matching private message invalidation topic.';
comment on policy cosign_private_message_broadcast_reader_guard
  on realtime.messages is
  'Prevents unrelated permissive policies from widening deal or campaign private-message topics.';

create or replace function cosign_private.broadcast_deal_private_message_change()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  perform realtime.send(
    '{}'::jsonb,
    'deal_messages_changed',
    'deal:' || new.deal_id::text || ':messages',
    true
  );
  return new;
end;
$$;
revoke all on function cosign_private.broadcast_deal_private_message_change()
  from public, anon, authenticated;
drop trigger if exists deal_private_message_broadcast_insert
  on public.deal_private_messages;
create trigger deal_private_message_broadcast_insert
  after insert on public.deal_private_messages
  for each row execute function
    cosign_private.broadcast_deal_private_message_change();
comment on function cosign_private.broadcast_deal_private_message_change() is
  'Emits an empty private invalidation after a deal message insert; message content stays behind list_deal_private_messages.';

create or replace function cosign_private.broadcast_campaign_room_message_change()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  perform realtime.send(
    '{}'::jsonb,
    'campaign_room_messages_changed',
    'campaign:' || new.campaign_id::text
      || ':channel:' || new.channel || ':messages',
    true
  );
  return new;
end;
$$;
revoke all on function cosign_private.broadcast_campaign_room_message_change()
  from public, anon, authenticated;
drop trigger if exists campaign_room_message_broadcast_insert
  on public.campaign_room_messages;
create trigger campaign_room_message_broadcast_insert
  after insert on public.campaign_room_messages
  for each row execute function
    cosign_private.broadcast_campaign_room_message_change();
comment on function cosign_private.broadcast_campaign_room_message_change() is
  'Emits an empty private invalidation after a campaign room message insert; message content stays behind list_campaign_room_messages.';
