-- Tell a signed-in device when an owner's analytics preference changes.
-- The private Broadcast contains no preference value or account data; clients
-- invalidate their bounded cache and refetch through the owner-only RPC.
-- Access is limited to the owner's `user:<uuid>:product-analytics` topic.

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
      and policyname = 'cosign_product_analytics_broadcast_no_anon_read'
  ) then
    execute $policy$
      create policy cosign_product_analytics_broadcast_no_anon_read
        on realtime.messages as restrictive for select to anon
        using (false)
    $policy$;
  end if;
  if not exists (
    select 1 from pg_catalog.pg_policies
    where schemaname = 'realtime' and tablename = 'messages'
      and policyname = 'cosign_product_analytics_broadcast_owner'
  ) then
    execute $policy$
      create policy cosign_product_analytics_broadcast_owner
        on realtime.messages as permissive for select to authenticated
        using (
          extension = 'broadcast'
          and topic = (select realtime.topic())
          and topic = 'user:' || (select auth.uid())::text || ':product-analytics'
        )
    $policy$;
  end if;
  if not exists (
    select 1 from pg_catalog.pg_policies
    where schemaname = 'realtime' and tablename = 'messages'
      and policyname = 'cosign_product_analytics_broadcast_owner_guard'
  ) then
    execute $policy$
      create policy cosign_product_analytics_broadcast_owner_guard
        on realtime.messages as restrictive for select to authenticated
        using (
          topic not like 'user:%:product-analytics'
          or (
            topic = (select realtime.topic())
            and topic = 'user:' || (select auth.uid())::text || ':product-analytics'
          )
        )
    $policy$;
  end if;
  if not exists (
    select 1 from pg_catalog.pg_policies
    where schemaname = 'realtime' and tablename = 'messages'
      and policyname = 'cosign_product_analytics_broadcast_no_client_insert'
  ) then
    execute $policy$
      create policy cosign_product_analytics_broadcast_no_client_insert
        on realtime.messages as restrictive for insert to anon, authenticated
        with check (false)
    $policy$;
  end if;
  if not exists (
    select 1 from pg_catalog.pg_policies
    where schemaname = 'realtime' and tablename = 'messages'
      and policyname = 'cosign_product_analytics_broadcast_no_client_update'
  ) then
    execute $policy$
      create policy cosign_product_analytics_broadcast_no_client_update
        on realtime.messages as restrictive for update to anon, authenticated
        using (false) with check (false)
    $policy$;
  end if;
end;
$$;

comment on policy cosign_product_analytics_broadcast_owner on realtime.messages is
  'Authenticated users may read analytics-preference invalidations only on their own private topic.';
comment on policy cosign_product_analytics_broadcast_owner_guard on realtime.messages is
  'Prevents other permissive policies from widening analytics-preference topic access.';

create or replace function cosign_private.broadcast_product_analytics_preference_change()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_topic text := 'user:' || new.user_id::text || ':product-analytics';
begin
  if TG_OP = 'UPDATE' then
    if old.enabled is not distinct from new.enabled
        and old.version is not distinct from new.version then
      return new;
    end if;
  end if;

  perform realtime.send(
    '{}'::jsonb,
    'product_analytics_preference_changed',
    v_topic,
    true
  );
  return new;
end;
$$;
revoke all on function cosign_private.broadcast_product_analytics_preference_change()
  from public, anon, authenticated;

drop trigger if exists product_analytics_preference_broadcast
  on public.product_analytics_preferences;
create trigger product_analytics_preference_broadcast
  after insert or update
  on public.product_analytics_preferences
  for each row execute function
    cosign_private.broadcast_product_analytics_preference_change();

comment on function cosign_private.broadcast_product_analytics_preference_change() is
  'Emits an empty private Broadcast after an analytics-consent change; clients refetch the owner-authorized preference RPC.';
