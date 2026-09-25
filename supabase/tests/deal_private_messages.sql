-- Run after Creator Deals tests in a disposable database.
select set_config('cosign.test.deal_one_id', (
  select id::text from public.deals
  where creator_user_id = '00000000-0000-0000-0000-000000000001'
), false);
select set_config('cosign.test.deal_seven_id', (
  select id::text from public.deals
  where creator_user_id = '00000000-0000-0000-0000-000000000007'
), false);

do $$
begin
  if (select count(*) from public.deal_private_threads) <> 2
      or (select count(distinct deal_id) from public.deal_private_threads) <> 2
      or (select count(*) from pg_catalog.pg_tables
        where schemaname = 'public'
          and tablename in ('deal_private_threads', 'deal_private_messages')
          and rowsecurity) <> 2
      or has_table_privilege('authenticated',
        'public.deal_private_messages', 'select')
      or has_table_privilege('authenticated',
        'public.deal_private_messages', 'insert')
      or has_table_privilege('authenticated',
        'cosign_private.deal_message_notification_outbox', 'select')
      or has_function_privilege('authenticated',
        'cosign_private.create_deal_private_thread()', 'execute')
      or has_function_privilege('anon',
        'public.send_deal_private_message(uuid,uuid,text)', 'execute')
      or not has_function_privilege('authenticated',
        'public.send_deal_private_message(uuid,uuid,text)', 'execute')
      or has_function_privilege('anon',
        'public.list_deal_private_messages(uuid,timestamptz,uuid,integer)',
        'execute') then
    raise exception 'private thread grants, RLS, or backfill are wrong';
  end if;
end;
$$;

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000001', false);
set role authenticated;
do $$
declare
  v_deal uuid := current_setting('cosign.test.deal_one_id')::uuid;
  v_message uuid := '9a000000-0000-0000-0000-000000000001';
begin
  if public.send_deal_private_message(v_deal, v_message, '  Hello Brand  ')
      <> v_message
      or public.send_deal_private_message(v_deal, v_message, '  Hello Brand  ')
      <> v_message then
    raise exception 'Creator send or exact retry failed';
  end if;
  if (select count(*) from public.list_deal_private_messages(v_deal)) <> 1
      or (select body from public.list_deal_private_messages(v_deal))
        <> 'Hello Brand'
      or (select sender_role from public.list_deal_private_messages(v_deal))
        <> 'creator'
      or not (select sent_by_me from public.list_deal_private_messages(v_deal))
      then
    raise exception 'Creator private read is wrong';
  end if;
  begin
    perform * from public.list_deal_private_messages(
      current_setting('cosign.test.deal_seven_id')::uuid);
    raise exception 'Creator read another deal thread';
  exception when insufficient_privilege then
    if sqlerrm <> 'deal_thread_unavailable' then raise; end if;
  end;
  begin
    perform public.send_deal_private_message(v_deal, v_message, 'Changed');
    raise exception 'changed payload reused message ID';
  exception when unique_violation then
    if sqlerrm <> 'deal_message_request_conflict' then raise; end if;
  end;
  begin
    perform public.send_deal_private_message(
      v_deal, '9a000000-0000-0000-0000-000000000004', '  '
    );
    raise exception 'blank message accepted';
  exception when invalid_parameter_value then
    if sqlerrm <> 'invalid_deal_message' then raise; end if;
  end;
  begin
    perform public.send_deal_private_message(
      v_deal, '9a000000-0000-0000-0000-000000000004', E'\n\t'
    );
    raise exception 'line-break-only message accepted';
  exception when invalid_parameter_value then
    if sqlerrm <> 'invalid_deal_message' then raise; end if;
  end;
  begin
    perform * from public.list_deal_private_messages(v_deal, p_limit => 51);
    raise exception 'unbounded message page accepted';
  exception when invalid_parameter_value then
    if sqlerrm <> 'invalid_deal_message_query' then raise; end if;
  end;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000006', false);
set role authenticated;
do $$
declare
  v_deal uuid := current_setting('cosign.test.deal_one_id')::uuid;
  v_first record;
  v_message uuid := '9a000000-0000-0000-0000-000000000002';
begin
  if public.send_deal_private_message(v_deal, v_message, 'Brand reply')
      <> v_message then
    raise exception 'Brand reply failed';
  end if;
  if (select count(*) from public.list_deal_private_messages(v_deal)) <> 2
      or (select count(*) from public.list_deal_private_messages(v_deal)
        where sender_role = 'creator') <> 1 then
    raise exception 'Brand did not share the canonical thread';
  end if;
  select * into v_first from public.list_deal_private_messages(v_deal);
  if v_first.message_id <> v_message or not v_first.sent_by_me
      or (select count(*) from public.list_deal_private_messages(
        v_deal, p_before_at => v_first.sent_at,
        p_before_id => v_first.message_id, p_limit => 1
      )) <> 1 then
    raise exception 'private message cursor is wrong';
  end if;
  begin
    perform public.send_deal_private_message(
      current_setting('cosign.test.deal_seven_id')::uuid,
      '9a000000-0000-0000-0000-000000000001', 'Cross-deal retry'
    );
    raise exception 'message ID reused for another deal';
  exception when unique_violation then
    if sqlerrm <> 'deal_message_request_conflict' then raise; end if;
  end;
end;
$$;
reset role;

do $$
begin
  if (select count(*) from public.deal_private_messages) <> 2
      or (select count(*) from public.audit_events
        where action = 'deal_private_message_sent') <> 2
      or (select count(*) from cosign_private.deal_message_notification_outbox)
        <> 2
      or not exists (
        select 1 from cosign_private.deal_message_notification_outbox
        where message_id = '9a000000-0000-0000-0000-000000000001'
          and recipient_user_id = '00000000-0000-0000-0000-000000000006'
      )
      or not exists (
        select 1 from cosign_private.deal_message_notification_outbox
        where message_id = '9a000000-0000-0000-0000-000000000002'
          and recipient_user_id = '00000000-0000-0000-0000-000000000001'
      )
      or exists (
        select 1 from public.audit_events
        where action = 'deal_private_message_sent'
          and (details::text like '%Hello Brand%'
            or details::text like '%Brand reply%')
      ) then
    raise exception 'private send duplicated rows, queued wrong party, or audited body';
  end if;
end;
$$;

-- Current authorization is checked again even for a retry.
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000003', false);
set role authenticated;
do $$
begin
  begin
    perform * from public.list_deal_private_messages(
      current_setting('cosign.test.deal_one_id')::uuid);
    raise exception 'revoked Brand member read the thread';
  exception when insufficient_privilege then
    if sqlerrm <> 'deal_thread_unavailable' then raise; end if;
  end;
  begin
    perform public.send_deal_private_message(
      current_setting('cosign.test.deal_one_id')::uuid,
      '9a000000-0000-0000-0000-000000000001', 'Hello Brand');
    raise exception 'revoked Brand member reused Creator message';
  exception when insufficient_privilege then
    if sqlerrm <> 'deal_thread_unavailable' then raise; end if;
  end;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000004', false);
set role authenticated;
do $$
begin
  begin
    perform * from public.list_deal_private_messages(
      current_setting('cosign.test.deal_one_id')::uuid);
    raise exception 'outsider read the thread';
  exception when insufficient_privilege then
    if sqlerrm <> 'deal_thread_unavailable' then raise; end if;
  end;
  begin
    perform public.send_deal_private_message(
      current_setting('cosign.test.deal_one_id')::uuid,
      '9a000000-0000-0000-0000-000000000003', 'Intrusion');
    raise exception 'outsider sent a message';
  exception when insufficient_privilege then
    if sqlerrm <> 'deal_thread_unavailable' then raise; end if;
  end;
end;
$$;
reset role;

-- Archive leaves the history readable, but blocks new sends.
begin;
update public.deals set stage = 'read_only_archive'
  where id = current_setting('cosign.test.deal_one_id')::uuid;
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000001', true);
set local role authenticated;
do $$
declare v_deal uuid := current_setting('cosign.test.deal_one_id')::uuid;
begin
  if (select count(*) from public.list_deal_private_messages(v_deal)) <> 2
      or public.send_deal_private_message(
        v_deal, '9a000000-0000-0000-0000-000000000001',
        'Hello Brand') is null then
    raise exception 'archived history or exact retry failed';
  end if;
  begin
    perform public.send_deal_private_message(
      v_deal, '9a000000-0000-0000-0000-000000000003',
      'New after archive');
    raise exception 'archived thread accepted new message';
  exception when object_not_in_prerequisite_state then
    if sqlerrm <> 'deal_thread_read_only' then raise; end if;
  end;
end;
$$;
rollback;

set role anon;
do $$
begin
  begin
    perform * from public.list_deal_private_messages(
      current_setting('cosign.test.deal_one_id')::uuid);
    raise exception 'anonymous read private messages';
  exception when insufficient_privilege then null;
  end;
end;
$$;
reset role;

select 'deal_private_messages PASS' as result;
