-- Run after the payment migration and its synthetic payment fixtures in the
-- empty disposable database assembled by test-campaign-migrations.sh.
do $$
declare
  v_deal_id uuid;
  v_creator_id uuid;
  v_workspace_id uuid;
  v_owner_id uuid;
  v_event_count integer;
  v_event_id bigint;
  v_member_id constant uuid := 'f9500000-0000-4000-8000-000000000001';
  v_revoked_owner_id constant uuid := 'f9500000-0000-4000-8000-000000000002';
begin
  select deal.id, deal.creator_user_id, deal.brand_workspace_id
    into v_deal_id, v_creator_id, v_workspace_id
  from public.deals deal
  join public.deal_payment_obligations obligation on obligation.deal_id = deal.id
  join cosign_private.deal_payment_events event
    on event.obligation_id = obligation.id
  where event.provider_code = 'local_test'
    and event.provider_event_id = 'funding-cleared-1';
  if v_deal_id is null then
    raise exception 'payment history fixture was not found';
  end if;
  select membership.user_id into v_owner_id
  from public.brand_memberships membership
  where membership.workspace_id = v_workspace_id
    and membership.role = 'owner'
    and membership.revoked_at is null
  order by membership.created_at, membership.user_id
  limit 1;
  select count(*)::integer into v_event_count
  from cosign_private.deal_payment_events event
  join public.deal_payment_obligations obligation
    on obligation.id = event.obligation_id
  where obligation.deal_id = v_deal_id;
  select event.event_id into v_event_id
  from cosign_private.deal_payment_events event
  join public.deal_payment_obligations obligation
    on obligation.id = event.obligation_id
  where obligation.deal_id = v_deal_id
  order by event.event_id desc limit 1;
  if v_owner_id is null or v_event_count < 3 or v_event_id is null then
    raise exception 'payment history party or pagination fixture is incomplete';
  end if;

  perform pg_catalog.set_config('cosign.test.payment_history_deal', v_deal_id::text, false);
  perform pg_catalog.set_config('cosign.test.payment_history_creator', v_creator_id::text, false);
  perform pg_catalog.set_config('cosign.test.payment_history_owner', v_owner_id::text, false);
  perform pg_catalog.set_config('cosign.test.payment_history_event_count', v_event_count::text, false);
  perform pg_catalog.set_config('cosign.test.payment_history_event_id', v_event_id::text, false);

  if not has_function_privilege(
        'authenticated',
        'public.list_deal_payment_event_history(uuid,bigint,integer)', 'execute'
      )
      or has_function_privilege(
        'anon',
        'public.list_deal_payment_event_history(uuid,bigint,integer)', 'execute'
      )
      or has_table_privilege('authenticated', 'cosign_private.deal_payment_events', 'select')
      or pg_catalog.pg_get_function_result(
        'public.list_deal_payment_event_history(uuid,bigint,integer)'::regprocedure
      ) ~* '(actor_user_id|request_id|provider_code|provider_event_id|amount_minor|currency_code|payload_sha256)' then
    raise exception 'payment event history exposes unsafe access or fields';
  end if;

  if not exists (
    select 1 from pg_catalog.pg_proc proc
    where proc.oid = 'public.list_deal_payment_event_history(uuid,bigint,integer)'::regprocedure
      and proc.prosecdef
      and 'search_path=""' = any(coalesce(proc.proconfig, array[]::text[]))
  ) then
    raise exception 'payment event reader must be SECURITY DEFINER with an empty search_path';
  end if;

  insert into auth.users (id) values (v_member_id), (v_revoked_owner_id)
  on conflict (id) do nothing;
  insert into public.brand_memberships (workspace_id, user_id, role)
  values (v_workspace_id, v_member_id, 'member')
  on conflict (workspace_id, user_id) do update
    set role = 'member', revoked_at = null;
  insert into public.brand_memberships (workspace_id, user_id, role)
  values (v_workspace_id, v_revoked_owner_id, 'owner')
  on conflict (workspace_id, user_id) do update
    set role = 'owner', revoked_at = null;
  update public.brand_memberships
  set revoked_at = pg_catalog.clock_timestamp()
  where workspace_id = v_workspace_id and user_id = v_revoked_owner_id;
end;
$$;

-- The exact Creator on the deal receives newest-first pages with a stable
-- event-ID cursor and an explicit has_more flag. No event fields outside the
-- safe projection are returned.
select pg_catalog.set_config('request.jwt.claim.sub',
  current_setting('cosign.test.payment_history_creator'), false);
select pg_catalog.set_config('request.jwt.claim.role', 'authenticated', false);
set role authenticated;
do $$
declare
  v_deal uuid := current_setting('cosign.test.payment_history_deal')::uuid;
  v_expected_count integer := current_setting('cosign.test.payment_history_event_count')::integer;
  v_cursor bigint;
  v_page_ids bigint[];
  v_page_has_more boolean;
  v_seen_ids bigint[] := array[]::bigint[];
  v_seen_count integer := 0;
  v_page_count integer := 0;
begin
  loop
    select pg_catalog.array_agg(page.event_id order by page.ordinality),
      pg_catalog.bool_and(page.has_more)
    into v_page_ids, v_page_has_more
    from public.list_deal_payment_event_history(v_deal, v_cursor, 2)
      with ordinality as page;
    if v_page_ids is null then
      raise exception 'payment history ended before its cursor chain was complete';
    end if;
    if pg_catalog.cardinality(v_page_ids) > 2
        or (pg_catalog.cardinality(v_page_ids) > 1
          and v_page_ids[1] <= v_page_ids[2])
        or v_page_ids && v_seen_ids
        or exists (
          select 1 from unnest(v_page_ids) item(event_id)
          where item.event_id <= 0
        ) then
      raise exception 'payment event page is not bounded or repeated event IDs';
    end if;
    v_seen_count := v_seen_count + pg_catalog.cardinality(v_page_ids);
    v_seen_ids := v_seen_ids || v_page_ids;
    v_page_count := v_page_count + 1;
    v_cursor := v_page_ids[pg_catalog.cardinality(v_page_ids)];
    if not v_page_has_more then exit; end if;
    if v_page_count > v_expected_count then
      raise exception 'payment history cursor did not advance';
    end if;
  end loop;
  if v_seen_count <> v_expected_count or v_page_count < 2 then
    raise exception 'payment history pagination omitted or duplicated events';
  end if;

  begin
    perform 1 from public.list_deal_payment_event_history(v_deal, null, 51);
    raise exception 'oversized payment history page was accepted';
  exception when invalid_parameter_value then
    if sqlerrm <> 'invalid_deal_payment_history_request' then raise; end if;
  end;
  begin
    perform 1 from public.list_deal_payment_event_history(v_deal, 0, 25);
    raise exception 'invalid payment event cursor was accepted';
  exception when invalid_parameter_value then
    if sqlerrm <> 'invalid_deal_payment_history_request' then raise; end if;
  end;
  begin
    perform 1 from public.list_deal_payment_event_history(
      'ffffffff-ffff-4fff-8fff-ffffffffffff', null, 25
    );
    raise exception 'unknown deal was accepted';
  exception when insufficient_privilege then
    if sqlerrm <> 'deal_payment_history_unavailable' then raise; end if;
  end;
end;
$$;
reset role;

-- The active Brand owner and only the owner can see the same deal's history.
select pg_catalog.set_config('request.jwt.claim.sub',
  current_setting('cosign.test.payment_history_owner'), false);
set role authenticated;
do $$
declare
  v_deal uuid := current_setting('cosign.test.payment_history_deal')::uuid;
  v_expected_count integer := current_setting('cosign.test.payment_history_event_count')::integer;
  v_actual_count integer;
begin
  select count(*)::integer into v_actual_count
  from public.list_deal_payment_event_history(v_deal, null, 50);
  if v_actual_count <> v_expected_count then
    raise exception 'active Brand owner could not read the deal payment history';
  end if;
end;
$$;
reset role;

select pg_catalog.set_config('request.jwt.claim.sub',
  'f9500000-0000-4000-8000-000000000001', false);
set role authenticated;
do $$
declare v_deal uuid := current_setting('cosign.test.payment_history_deal')::uuid;
begin
  begin
    perform 1 from public.list_deal_payment_event_history(v_deal, null, 25);
    raise exception 'non-owner Brand member read payment history';
  exception when insufficient_privilege then
    if sqlerrm <> 'deal_payment_history_unavailable' then raise; end if;
  end;
end;
$$;
reset role;

select pg_catalog.set_config('request.jwt.claim.sub',
  'f9500000-0000-4000-8000-000000000002', false);
set role authenticated;
do $$
declare v_deal uuid := current_setting('cosign.test.payment_history_deal')::uuid;
begin
  begin
    perform 1 from public.list_deal_payment_event_history(v_deal, null, 25);
    raise exception 'revoked Brand owner read payment history';
  exception when insufficient_privilege then
    if sqlerrm <> 'deal_payment_history_unavailable' then raise; end if;
  end;
end;
$$;
reset role;

select pg_catalog.set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000097', false);
set role authenticated;
do $$
declare v_deal uuid := current_setting('cosign.test.payment_history_deal')::uuid;
begin
  begin
    perform 1 from public.list_deal_payment_event_history(v_deal, null, 25);
    raise exception 'unrelated Creator read payment history';
  exception when insufficient_privilege then
    if sqlerrm <> 'deal_payment_history_unavailable' then raise; end if;
  end;
end;
$$;
reset role;

select pg_catalog.set_config('request.jwt.claim.sub', '', false);
set role authenticated;
do $$
begin
  begin
    perform 1 from public.list_deal_payment_event_history(
      current_setting('cosign.test.payment_history_deal')::uuid, null, 25
    );
    raise exception 'unauthenticated user read payment history';
  exception when insufficient_privilege then
    if sqlerrm <> 'deal_payment_history_unavailable' then raise; end if;
  end;
end;
$$;
reset role;

-- RLS and the trigger continue to protect the raw append-only evidence table.
do $$
declare
  v_event_id bigint := current_setting('cosign.test.payment_history_event_id')::bigint;
begin
  begin
    update cosign_private.deal_payment_events
    set event_type = 'brand_submission_reported'
    where event_id = v_event_id;
    raise exception 'payment event update was accepted';
  exception when object_not_in_prerequisite_state then
    if sqlerrm <> 'deal_payment_history_is_immutable' then raise; end if;
  end;
  begin
    delete from cosign_private.deal_payment_events where event_id = v_event_id;
    raise exception 'payment event delete was accepted';
  exception when object_not_in_prerequisite_state then
    if sqlerrm <> 'deal_payment_history_is_immutable' then raise; end if;
  end;
end;
$$;

select 'deal_payment_event_history PASS' as result;
