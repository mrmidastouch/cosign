-- Run after migrations through 20260926100000 in an empty local database.
do $$
begin
  if has_table_privilege('authenticated', 'cosign_private.support_tickets', 'select,insert,update,delete')
      or has_table_privilege('authenticated', 'cosign_private.support_ticket_messages', 'select,insert,update,delete')
      or has_table_privilege('anon', 'cosign_private.support_tickets', 'select')
      or has_function_privilege('anon', 'public.create_support_ticket(uuid,text,text,text,text)', 'execute')
      or not has_function_privilege('authenticated', 'public.create_support_ticket(uuid,text,text,text,text)', 'execute')
      or not has_function_privilege('authenticated', 'public.list_my_support_tickets(timestamptz,uuid,integer)', 'execute') then
    raise exception 'support grants expose private ticket data or block owner RPCs';
  end if;
  if not (select relrowsecurity from pg_catalog.pg_class
      where oid = 'cosign_private.support_tickets'::regclass)
      or not (select relrowsecurity from pg_catalog.pg_class
        where oid = 'cosign_private.support_ticket_messages'::regclass)
      or not (select relrowsecurity from pg_catalog.pg_class
        where oid = 'cosign_private.support_ticket_transition_requests'::regclass) then
    raise exception 'support ticket RLS is not enabled';
  end if;
end;
$$;

insert into auth.users (id)
values ('c0000000-0000-0000-0000-000000000098');
select set_config('request.jwt.claim.sub', 'c0000000-0000-0000-0000-000000000098', false);
select set_config('request.jwt.claim.aal', 'aal1', false);
set role authenticated;
do $$
declare
  v_first record;
  v_retry record;
begin
  select * into v_first from public.create_support_ticket(
    'c3000000-0000-0000-0000-000000000101', 'technical',
    'App settings do not save', 'The settings page returns an error after I save.', 'web preview'
  );
  select * into v_retry from public.create_support_ticket(
    'c3000000-0000-0000-0000-000000000101', 'technical',
    'App settings do not save', 'The settings page returns an error after I save.', 'web preview'
  );
  if v_first.ticket_id is null or v_first.status <> 'open' or v_first.version <> 1
      or v_retry.ticket_id <> v_first.ticket_id then
    raise exception 'ticket create or exact retry failed';
  end if;
  if (select count(*) from public.list_my_support_tickets()) <> 1
      or (select count(*) from public.list_support_ticket_messages(v_first.ticket_id)) <> 1 then
    raise exception 'requester cannot read their own ticket and opening message';
  end if;
  begin
    perform * from public.create_support_ticket(
      'c3000000-0000-0000-0000-000000000101', 'other',
      'Different title', 'The settings page returns an error after I save.', 'web preview'
    );
    raise exception 'ticket create idempotency key accepted a changed payload';
  exception when invalid_parameter_value then
    if sqlerrm <> 'support_ticket_request_reused' then raise; end if;
  end;
  begin
    perform * from public.create_support_ticket(
      'c3000000-0000-0000-0000-000000000102', 'technical',
      'Tiny', 'short', 'web preview'
    );
    raise exception 'invalid ticket fields were accepted';
  exception when invalid_parameter_value then
    if sqlerrm <> 'invalid_support_ticket' then raise; end if;
  end;
end;
$$;
reset role;

select set_config('cosign.test.support_ticket', (
  select ticket.id::text from cosign_private.support_tickets ticket
  where ticket.requester_user_id = 'c0000000-0000-0000-0000-000000000098'
    and ticket.create_request_id = 'c3000000-0000-0000-0000-000000000101'
), false);

select set_config('request.jwt.claim.sub', 'c0000000-0000-0000-0000-000000000097', false);
set role authenticated;
do $$
begin
  if (select count(*) from public.list_my_support_tickets()) <> 0 then
    raise exception 'another user saw a private support ticket';
  end if;
  begin
    perform * from public.list_support_ticket_messages(
      current_setting('cosign.test.support_ticket')::uuid);
    raise exception 'another user read an existing private support conversation';
  exception when insufficient_privilege then
    if sqlerrm <> 'staff_operation_unavailable' then raise; end if;
  end;
  begin
    perform * from public.list_support_ticket_messages(
      '00000000-0000-0000-0000-000000000001');
    raise exception 'another user opened a private support thread';
  exception when insufficient_privilege then
    if sqlerrm <> 'support_ticket_unavailable' then raise; end if;
  end;
end;
$$;
reset role;

-- Staff without the support capability or MFA cannot inspect any case.
select set_config('request.jwt.claim.sub', 'c0000000-0000-0000-0000-000000000099', false);
select set_config('request.jwt.claim.aal', 'aal1', false);
set role authenticated;
do $$
begin
  begin
    perform * from public.list_support_tickets('all');
    raise exception 'single-factor staff session read the support queue';
  exception when insufficient_privilege then
    if sqlerrm <> 'staff_operation_unavailable' then raise; end if;
  end;
end;
$$;
reset role;

select set_config('request.jwt.claim.aal', 'aal2', false);
set role authenticated;
do $$
begin
  begin
    perform * from public.list_support_tickets('all');
    raise exception 'account without the support capability read the private queue';
  exception when insufficient_privilege then
    if sqlerrm <> 'staff_operation_unavailable' then raise; end if;
  end;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub', '', false);
insert into cosign_private.staff_capabilities (user_id, capability)
values ('c0000000-0000-0000-0000-000000000099', 'support_tickets:review');
select set_config('request.jwt.claim.sub', 'c0000000-0000-0000-0000-000000000099', false);
select set_config('request.jwt.claim.aal', 'aal2', false);
set role authenticated;
do $$
declare
  v_ticket record;
  v_message record;
  v_reply record;
  v_retry record;
  v_transition record;
  v_transition_retry record;
begin
  select * into v_ticket from public.list_support_tickets('open');
  if v_ticket.ticket_id is null or v_ticket.category <> 'technical'
      or v_ticket.client_version <> 'web preview'
      or v_ticket.subject <> 'App settings do not save' or v_ticket.version <> 1 then
    raise exception 'staff support queue returned wrong ticket';
  end if;
  select * into v_message from public.list_support_ticket_messages(v_ticket.ticket_id);
  if v_message.author_role <> 'requester'
      or v_message.body <> 'The settings page returns an error after I save.' then
    raise exception 'staff could not read the private ticket conversation';
  end if;
  select * into v_reply from public.reply_to_support_ticket(
    v_ticket.ticket_id, 1, 'We are looking into this report.',
    'c3000000-0000-0000-0000-000000000103'
  );
  select * into v_retry from public.reply_to_support_ticket(
    v_ticket.ticket_id, 1, 'We are looking into this report.',
    'c3000000-0000-0000-0000-000000000103'
  );
  if v_reply.status <> 'awaiting_user' or v_reply.version <> 2
      or v_retry.status <> v_reply.status or v_retry.version <> v_reply.version then
    raise exception 'staff reply or exact retry failed';
  end if;
  select * into v_transition from public.transition_support_ticket(
    v_ticket.ticket_id, 2, 'resolved', 'c3000000-0000-0000-0000-000000000104'
  );
  select * into v_transition_retry from public.transition_support_ticket(
    v_ticket.ticket_id, 2, 'resolved', 'c3000000-0000-0000-0000-000000000104'
  );
  if v_transition.status <> 'resolved' or v_transition.version <> 3
      or v_transition_retry.status <> v_transition.status
      or v_transition_retry.version <> v_transition.version then
    raise exception 'staff ticket resolution or exact retry failed';
  end if;
  begin
    perform * from public.transition_support_ticket(
      v_ticket.ticket_id, 3, 'awaiting_user', 'c3000000-0000-0000-0000-000000000105'
    );
    raise exception 'staff reopened a resolved ticket without a requester reply';
  exception when invalid_parameter_value then
    if sqlerrm <> 'support_ticket_transition_unavailable' then raise; end if;
  end;
end;
$$;
reset role;

-- Requesters can reply to a resolved case to reopen it, but cannot resolve it.
select set_config('request.jwt.claim.sub', 'c0000000-0000-0000-0000-000000000098', false);
select set_config('request.jwt.claim.aal', 'aal1', false);
set role authenticated;
do $$
declare
  v_ticket record;
  v_reply record;
  v_retry record;
begin
  select * into v_ticket from public.list_my_support_tickets();
  select * into v_reply from public.reply_to_support_ticket(
    v_ticket.ticket_id, 3, 'That fixed it, thank you.',
    'c3000000-0000-0000-0000-000000000106'
  );
  select * into v_retry from public.reply_to_support_ticket(
    v_ticket.ticket_id, 3, 'That fixed it, thank you.',
    'c3000000-0000-0000-0000-000000000106'
  );
  if v_reply.status <> 'open' or v_reply.version <> 4
      or v_retry.status <> v_reply.status or v_retry.version <> v_reply.version
      or (select count(*) from public.list_my_support_tickets()
        where status = 'open' and version = 4) <> 1 then
    raise exception 'requester reply did not reopen ticket or exact retry failed';
  end if;
end;
$$;
reset role;

do $$
begin
  if (select count(*) from public.audit_events
      where subject_type = 'support_ticket'
        and action in ('support_ticket_created', 'support_ticket_staff_replied',
          'support_ticket_status_changed', 'support_ticket_requester_replied')) <> 4
      or exists (select from public.audit_events
        where details::text like '%settings page returns an error%'
          or details::text like '%looking into this report%') then
    raise exception 'support audit is missing events or copied private message bodies';
  end if;
end;
$$;

select 'support_tickets PASS' as result;
