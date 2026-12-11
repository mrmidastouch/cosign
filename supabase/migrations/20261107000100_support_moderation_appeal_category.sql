-- Appeals use the existing private, owner-scoped support workflow.
-- This adds a support classification only; it does not enable enforcement,
-- provision staff, or change the support preview gate.

alter table cosign_private.support_tickets
  drop constraint if exists support_tickets_category_check;
alter table cosign_private.support_tickets
  add constraint support_tickets_category_check
  check (category in (
    'account', 'technical', 'campaign', 'deal_payment', 'moderation_appeal', 'other'
  ));

create or replace function public.create_support_ticket(
  p_request_id uuid,
  p_category text,
  p_subject text,
  p_message text,
  p_client_version text
)
returns table (ticket_id uuid, status text, version integer, created_at timestamptz)
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_ticket cosign_private.support_tickets%rowtype;
  v_initial cosign_private.support_ticket_messages%rowtype;
  v_subject text := pg_catalog.btrim(p_subject);
  v_message text := pg_catalog.btrim(p_message);
  v_client_version text := pg_catalog.btrim(p_client_version);
begin
  if v_actor is null then
    raise exception 'support_ticket_auth_required' using errcode = '42501';
  end if;
  if p_request_id is null or p_category is null or p_category not in
      ('account', 'technical', 'campaign', 'deal_payment', 'moderation_appeal', 'other')
      or v_subject is null or pg_catalog.char_length(v_subject) not between 5 and 140
      or v_message is null or pg_catalog.char_length(v_message) not between 10 and 4000
      or v_client_version is null
      or pg_catalog.char_length(v_client_version) not between 1 and 64 then
    raise exception 'invalid_support_ticket' using errcode = '22023';
  end if;

  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(v_actor::text || p_request_id::text, 0));
  select * into v_ticket from cosign_private.support_tickets ticket
    where ticket.requester_user_id = v_actor
      and ticket.create_request_id = p_request_id;
  if found then
    select * into v_initial from cosign_private.support_ticket_messages message
      where message.ticket_id = v_ticket.id and message.author_role = 'requester'
      order by message.created_at, message.id limit 1;
    if v_ticket.category <> p_category or v_ticket.subject <> v_subject
        or v_ticket.client_version <> v_client_version
        or v_initial.body <> v_message then
      raise exception 'support_ticket_request_reused' using errcode = '22023';
    end if;
    return query select v_ticket.id, v_ticket.status, v_ticket.version, v_ticket.created_at;
    return;
  end if;

  insert into cosign_private.support_tickets (
    requester_user_id, create_request_id, category, subject, client_version
  ) values (v_actor, p_request_id, p_category, v_subject, v_client_version)
  returning * into v_ticket;
  insert into cosign_private.support_ticket_messages (
    ticket_id, actor_user_id, author_role, request_kind, request_id,
    expected_version, body,
    result_status, result_version, result_updated_at
  ) values (
    v_ticket.id, v_actor, 'requester', 'create', p_request_id, 1, v_message,
    'open', 1, v_ticket.updated_at
  );
  insert into public.audit_events (
    actor_user_id, action, subject_type, subject_id, request_id, details
  ) values (
    v_actor, 'support_ticket_created', 'support_ticket', v_ticket.id, p_request_id,
    pg_catalog.jsonb_build_object('category', p_category)
  );
  return query select v_ticket.id, v_ticket.status, v_ticket.version, v_ticket.created_at;
end;
$$;
revoke all on function public.create_support_ticket(uuid, text, text, text, text)
  from public, anon, authenticated;
grant execute on function public.create_support_ticket(uuid, text, text, text, text)
  to authenticated;
