-- Run after 20261023001200_deal_contract_realtime_invalidation.sql against the
-- disposable campaign migration database. No hosted event or deal is changed.

do $$
begin
  if not exists (
    select 1 from pg_catalog.pg_trigger trigger_row
    where trigger_row.tgrelid =
      'cosign_private.deal_contract_lifecycle_events'::regclass
      and trigger_row.tgname = 'deal_contract_lifecycle_realtime_invalidation'
      and not trigger_row.tgisinternal
  ) or has_function_privilege('authenticated',
    'cosign_private.broadcast_deal_contract_lifecycle_change()', 'execute') then
    raise exception 'contract lifecycle invalidation trigger or grants are unsafe';
  end if;
end;
$$;

begin;
create temporary table deal_contract_realtime_test_event (deal_id uuid);
create trigger deal_contract_realtime_test_event_broadcast
  after insert on deal_contract_realtime_test_event
  for each row execute function
    cosign_private.broadcast_deal_contract_lifecycle_change();

select set_config('cosign.test.contract_realtime_deal', (
  select deal.id::text from public.deals deal
  where deal.application_id = 'a9300000-0000-0000-0000-000000000091'
), true);
select set_config('cosign.test.contract_realtime_before', (
  select count(*)::text from realtime.messages
  where payload ->> 'event' = 'deal_contract_changed'
), true);
insert into deal_contract_realtime_test_event (deal_id)
  values (current_setting('cosign.test.contract_realtime_deal')::uuid);

do $$
declare
  v_deal_id uuid := current_setting('cosign.test.contract_realtime_deal')::uuid;
  v_before integer := current_setting('cosign.test.contract_realtime_before')::integer;
  v_expected integer;
  v_actual integer;
begin
  select count(distinct party.user_id)::integer into v_expected
  from (
    select deal.creator_user_id as user_id
    from public.deals deal where deal.id = v_deal_id
    union
    select workspace.created_by_user_id
    from public.deals deal
    join public.brand_workspaces workspace
      on workspace.id = deal.brand_workspace_id
    where deal.id = v_deal_id
    union
    select membership.user_id
    from public.deals deal
    join public.brand_memberships membership
      on membership.workspace_id = deal.brand_workspace_id
     and membership.revoked_at is null
    where deal.id = v_deal_id
  ) party;

  select count(*)::integer into v_actual from realtime.messages
  where payload ->> 'event' = 'deal_contract_changed'
    and topic in (
      select 'user:' || party.user_id::text || ':notifications'
      from (
        select deal.creator_user_id as user_id
        from public.deals deal where deal.id = v_deal_id
        union
        select workspace.created_by_user_id
        from public.deals deal
        join public.brand_workspaces workspace
          on workspace.id = deal.brand_workspace_id
        where deal.id = v_deal_id
        union
        select membership.user_id
        from public.deals deal
        join public.brand_memberships membership
          on membership.workspace_id = deal.brand_workspace_id
         and membership.revoked_at is null
        where deal.id = v_deal_id
      ) party
    );

  if v_expected < 2 or v_actual <> v_expected
      or v_actual - v_before <> v_expected
      or exists (
        select 1 from realtime.messages
        where payload ->> 'event' = 'deal_contract_changed'
          and topic not in (
            select 'user:' || party.user_id::text || ':notifications'
            from (
              select deal.creator_user_id as user_id
              from public.deals deal where deal.id = v_deal_id
              union
              select workspace.created_by_user_id
              from public.deals deal
              join public.brand_workspaces workspace
                on workspace.id = deal.brand_workspace_id
              where deal.id = v_deal_id
              union
              select membership.user_id
              from public.deals deal
              join public.brand_memberships membership
                on membership.workspace_id = deal.brand_workspace_id
               and membership.revoked_at is null
              where deal.id = v_deal_id
            ) party
          )
      )
      or exists (
        select 1 from realtime.messages
        where payload ->> 'event' = 'deal_contract_changed'
          and (payload -> 'payload') <> '{}'::jsonb
      ) then
    raise exception 'agreement invalidation was missing, broad, or carried data';
  end if;
end;
$$;
rollback;

select 'deal_contract_realtime_invalidation PASS' as result;
