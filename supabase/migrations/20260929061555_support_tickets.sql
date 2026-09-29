-- Private, auditable support tickets shared by Creator/Brand web and iOS.
-- Staff access requires a separately provisioned capability and MFA (aal2).
-- Email/push delivery is not implied; users can read replies in the product.
-- Test: support_tickets.sql.

alter table cosign_private.staff_capabilities
  drop constraint if exists staff_capabilities_capability_check;
alter table cosign_private.staff_capabilities
  add constraint staff_capabilities_capability_check
  check (capability in (
    'creator_safety_reports:review', 'support_tickets:review'
  ));

create table cosign_private.support_tickets (
  id uuid primary key default pg_catalog.gen_random_uuid(),
  requester_user_id uuid not null references auth.users (id) on delete cascade,
  create_request_id uuid not null,
  category text not null check (
    category in ('account', 'technical', 'campaign', 'deal_payment', 'other')
  ),
  client_version text not null check (
    pg_catalog.char_length(client_version) between 1 and 64
  ),
  subject text not null check (
    pg_catalog.char_length(subject) between 5 and 140
  ),
  status text not null default 'open' check (
    status in ('open', 'awaiting_support', 'awaiting_user', 'resolved')
  ),
  version integer not null default 1 check (version > 0),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (requester_user_id, create_request_id)
);
create index support_tickets_requester_updated_idx
  on cosign_private.support_tickets (requester_user_id, updated_at desc, id desc);
create index support_tickets_status_updated_idx
  on cosign_private.support_tickets (status, updated_at desc, id desc);
alter table cosign_private.support_tickets enable row level security;
revoke all on cosign_private.support_tickets from public, anon, authenticated;
create trigger support_tickets_updated_at
  before update on cosign_private.support_tickets
  for each row execute function cosign_private.set_updated_at();

create table cosign_private.support_ticket_messages (
  id uuid primary key default pg_catalog.gen_random_uuid(),
  ticket_id uuid not null references cosign_private.support_tickets (id) on delete cascade,
  actor_user_id uuid not null references auth.users (id) on delete cascade,
  author_role text not null check (author_role in ('requester', 'staff')),
  request_kind text not null check (request_kind in ('create', 'reply')),
  request_id uuid not null,
  expected_version integer not null check (expected_version > 0),
  body text not null check (pg_catalog.char_length(body) between 1 and 4000),
  result_status text not null check (
    result_status in ('open', 'awaiting_support', 'awaiting_user', 'resolved')
  ),
  result_version integer not null check (result_version > 0),
  result_updated_at timestamptz not null,
  created_at timestamptz not null default now(),
  unique (actor_user_id, request_id)
);
create index support_ticket_messages_ticket_created_idx
  on cosign_private.support_ticket_messages (ticket_id, created_at, id);
alter table cosign_private.support_ticket_messages enable row level security;
revoke all on cosign_private.support_ticket_messages from public, anon, authenticated;

create table cosign_private.support_ticket_transition_requests (
  actor_user_id uuid not null references auth.users (id) on delete cascade,
  ticket_id uuid not null references cosign_private.support_tickets (id) on delete cascade,
  request_id uuid not null,
  expected_version integer not null check (expected_version > 0),
  next_status text not null check (next_status in ('awaiting_user', 'resolved')),
  result_status text not null check (result_status in ('awaiting_user', 'resolved')),
  result_version integer not null check (result_version > 0),
  result_updated_at timestamptz not null,
  created_at timestamptz not null default now(),
  primary key (actor_user_id, request_id)
);
alter table cosign_private.support_ticket_transition_requests enable row level security;
revoke all on cosign_private.support_ticket_transition_requests
  from public, anon, authenticated;

create function public.create_support_ticket(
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
      ('account', 'technical', 'campaign', 'deal_payment', 'other')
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

create function public.list_my_support_tickets(
  p_before_at timestamptz default null,
  p_before_id uuid default null,
  p_limit integer default 26
)
returns table (
  ticket_id uuid, category text, subject text, status text, version integer,
  created_at timestamptz, updated_at timestamptz
)
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
begin
  if v_actor is null then
    raise exception 'support_ticket_auth_required' using errcode = '42501';
  end if;
  if p_limit is null or p_limit < 1 or p_limit > 26
      or (p_before_at is null) <> (p_before_id is null) then
    raise exception 'invalid_support_ticket_page' using errcode = '22023';
  end if;
  return query select ticket.id, ticket.category, ticket.subject, ticket.status,
      ticket.version, ticket.created_at, ticket.updated_at
    from cosign_private.support_tickets ticket
    where ticket.requester_user_id = v_actor
      and (p_before_at is null or (ticket.updated_at, ticket.id) < (p_before_at, p_before_id))
    order by ticket.updated_at desc, ticket.id desc limit p_limit;
end;
$$;
revoke all on function public.list_my_support_tickets(timestamptz, uuid, integer)
  from public, anon, authenticated;
grant execute on function public.list_my_support_tickets(timestamptz, uuid, integer)
  to authenticated;

create function public.list_support_tickets(
  p_status text default 'open',
  p_before_at timestamptz default null,
  p_before_id uuid default null,
  p_limit integer default 26
)
returns table (
  ticket_id uuid, requester_handle text, category text, client_version text, subject text,
  status text, version integer, created_at timestamptz, updated_at timestamptz
)
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := cosign_private.require_staff_capability('support_tickets:review');
  v_row record;
  v_count integer := 0;
  v_page_id uuid := pg_catalog.gen_random_uuid();
begin
  if p_status is null or p_status not in ('open', 'awaiting_support', 'awaiting_user', 'resolved', 'all')
      or p_limit is null or p_limit < 1 or p_limit > 26
      or (p_before_at is null) <> (p_before_id is null) then
    raise exception 'invalid_support_ticket_page' using errcode = '22023';
  end if;
  for v_row in
    select ticket.id, profile.handle as requester_handle, ticket.category,
      ticket.client_version, ticket.subject, ticket.status, ticket.version,
      ticket.created_at, ticket.updated_at
    from cosign_private.support_tickets ticket
    left join lateral (
      select profile.handle from public.profiles profile
      where profile.owner_user_id = ticket.requester_user_id
      order by (profile.kind = 'creator') desc, profile.id limit 1
    ) profile on true
    where (p_status = 'all' or ticket.status = p_status)
      and (p_before_at is null or (ticket.updated_at, ticket.id) < (p_before_at, p_before_id))
    order by ticket.updated_at desc, ticket.id desc limit p_limit
  loop
    insert into public.audit_events (
      actor_user_id, action, subject_type, subject_id, details
    ) values (
      v_actor, 'support_ticket_viewed', 'support_ticket', v_row.id,
      pg_catalog.jsonb_build_object('purpose', 'staff_queue')
    );
    ticket_id := v_row.id;
    requester_handle := v_row.requester_handle;
    category := v_row.category;
    client_version := v_row.client_version;
    subject := v_row.subject;
    status := v_row.status;
    version := v_row.version;
    created_at := v_row.created_at;
    updated_at := v_row.updated_at;
    v_count := v_count + 1;
    return next;
  end loop;
  insert into public.audit_events (
    actor_user_id, action, subject_type, subject_id, request_id, details
  ) values (
    v_actor, 'support_ticket_queue_read', 'support_ticket_queue', v_page_id, v_page_id,
    pg_catalog.jsonb_build_object('status_filter', p_status, 'result_count', v_count)
  );
end;
$$;
revoke all on function public.list_support_tickets(text, timestamptz, uuid, integer)
  from public, anon, authenticated;
grant execute on function public.list_support_tickets(text, timestamptz, uuid, integer)
  to authenticated;

create function public.list_support_ticket_messages(
  p_ticket_id uuid,
  p_before_at timestamptz default null,
  p_before_id uuid default null,
  p_limit integer default 26
)
returns table (message_id uuid, author_role text, body text, created_at timestamptz)
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_ticket cosign_private.support_tickets%rowtype;
  v_is_staff boolean := false;
  v_row record;
  v_count integer := 0;
  v_page_id uuid := pg_catalog.gen_random_uuid();
begin
  if v_actor is null then
    raise exception 'support_ticket_auth_required' using errcode = '42501';
  end if;
  if p_ticket_id is null or p_limit is null or p_limit < 1 or p_limit > 26
      or (p_before_at is null) <> (p_before_id is null) then
    raise exception 'invalid_support_ticket_page' using errcode = '22023';
  end if;
  select * into v_ticket from cosign_private.support_tickets ticket
    where ticket.id = p_ticket_id;
  if not found then
    raise exception 'support_ticket_unavailable' using errcode = '42501';
  end if;
  if v_ticket.requester_user_id <> v_actor then
    perform cosign_private.require_staff_capability('support_tickets:review');
    v_is_staff := true;
  end if;
  for v_row in
    select message.id, message.author_role, message.body, message.created_at
    from cosign_private.support_ticket_messages message
    where message.ticket_id = p_ticket_id
      and (p_before_at is null or (message.created_at, message.id) < (p_before_at, p_before_id))
    order by message.created_at desc, message.id desc limit p_limit
  loop
    insert into public.audit_events (
      actor_user_id, action, subject_type, subject_id, details
    ) values (
      v_actor, 'support_ticket_message_viewed', 'support_ticket_message', v_row.id,
      pg_catalog.jsonb_build_object('purpose', case when v_is_staff then 'staff_reply' else 'requester_history' end)
    );
    message_id := v_row.id;
    author_role := v_row.author_role;
    body := v_row.body;
    created_at := v_row.created_at;
    v_count := v_count + 1;
    return next;
  end loop;
  insert into public.audit_events (
    actor_user_id, action, subject_type, subject_id, request_id, details
  ) values (
    v_actor, 'support_ticket_messages_read', 'support_ticket', p_ticket_id, v_page_id,
    pg_catalog.jsonb_build_object('result_count', v_count, 'staff_access', v_is_staff)
  );
end;
$$;
revoke all on function public.list_support_ticket_messages(uuid, timestamptz, uuid, integer)
  from public, anon, authenticated;
grant execute on function public.list_support_ticket_messages(uuid, timestamptz, uuid, integer)
  to authenticated;

create function public.reply_to_support_ticket(
  p_ticket_id uuid,
  p_expected_version integer,
  p_message text,
  p_request_id uuid
)
returns table (status text, version integer, updated_at timestamptz)
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_ticket cosign_private.support_tickets%rowtype;
  v_prior cosign_private.support_ticket_messages%rowtype;
  v_staff boolean := false;
  v_body text := pg_catalog.btrim(p_message);
  v_status text;
begin
  if v_actor is null then
    raise exception 'support_ticket_auth_required' using errcode = '42501';
  end if;
  if p_ticket_id is null or p_expected_version is null or p_expected_version < 1
      or p_request_id is null or v_body is null
      or pg_catalog.char_length(v_body) not between 1 and 4000 then
    raise exception 'invalid_support_ticket_reply' using errcode = '22023';
  end if;
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(v_actor::text || p_request_id::text, 0));
  select * into v_ticket from cosign_private.support_tickets ticket
    where ticket.id = p_ticket_id for update;
  if not found then
    raise exception 'support_ticket_unavailable' using errcode = '42501';
  end if;
  if v_ticket.requester_user_id <> v_actor then
    perform cosign_private.require_staff_capability('support_tickets:review');
    v_staff := true;
  end if;
  select * into v_prior from cosign_private.support_ticket_messages message
    where message.actor_user_id = v_actor and message.request_id = p_request_id;
  if found then
    if v_prior.request_kind <> 'reply' or v_prior.ticket_id <> p_ticket_id
        or v_prior.expected_version <> p_expected_version
        or v_prior.body <> v_body
        or v_prior.author_role <> (case when v_staff then 'staff' else 'requester' end) then
      raise exception 'support_ticket_request_reused' using errcode = '22023';
    end if;
    return query select v_prior.result_status, v_prior.result_version, v_prior.result_updated_at;
    return;
  end if;
  if v_ticket.version <> p_expected_version then
    raise exception 'support_ticket_changed' using errcode = '40001';
  end if;
  if v_staff and v_ticket.status = 'resolved' then
    raise exception 'support_ticket_resolved' using errcode = '22023';
  end if;

  v_status := case when v_staff then 'awaiting_user' else 'awaiting_support' end;
  if not v_staff and v_ticket.status = 'resolved' then v_status := 'open'; end if;
  update cosign_private.support_tickets ticket
    set status = v_status, version = v_ticket.version + 1
    where ticket.id = p_ticket_id returning * into v_ticket;
  insert into cosign_private.support_ticket_messages (
    ticket_id, actor_user_id, author_role, request_kind, request_id,
    expected_version, body, result_status, result_version, result_updated_at
  ) values (
    p_ticket_id, v_actor, case when v_staff then 'staff' else 'requester' end,
    'reply', p_request_id, p_expected_version, v_body,
    v_ticket.status, v_ticket.version, v_ticket.updated_at
  );
  insert into public.audit_events (
    actor_user_id, action, subject_type, subject_id, request_id, details
  ) values (
    v_actor, case when v_staff then 'support_ticket_staff_replied' else 'support_ticket_requester_replied' end,
    'support_ticket', p_ticket_id, p_request_id,
    pg_catalog.jsonb_build_object('status', v_ticket.status, 'version', v_ticket.version)
  );
  return query select v_ticket.status, v_ticket.version, v_ticket.updated_at;
end;
$$;
revoke all on function public.reply_to_support_ticket(uuid, integer, text, uuid)
  from public, anon, authenticated;
grant execute on function public.reply_to_support_ticket(uuid, integer, text, uuid)
  to authenticated;

create function public.transition_support_ticket(
  p_ticket_id uuid,
  p_expected_version integer,
  p_next_status text,
  p_request_id uuid
)
returns table (status text, version integer, updated_at timestamptz)
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := cosign_private.require_staff_capability('support_tickets:review');
  v_ticket cosign_private.support_tickets%rowtype;
  v_prior cosign_private.support_ticket_transition_requests%rowtype;
begin
  if p_ticket_id is null or p_expected_version is null or p_expected_version < 1
      or p_request_id is null or p_next_status is null
      or p_next_status not in ('awaiting_user', 'resolved') then
    raise exception 'invalid_support_ticket_transition' using errcode = '22023';
  end if;
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(v_actor::text || p_request_id::text, 0));
  select * into v_ticket from cosign_private.support_tickets ticket
    where ticket.id = p_ticket_id for update;
  if not found then
    raise exception 'support_ticket_unavailable' using errcode = '42501';
  end if;
  select * into v_prior from cosign_private.support_ticket_transition_requests request
    where request.actor_user_id = v_actor and request.request_id = p_request_id;
  if found then
    if v_prior.ticket_id <> p_ticket_id or v_prior.expected_version <> p_expected_version
        or v_prior.next_status <> p_next_status then
      raise exception 'support_ticket_request_reused' using errcode = '22023';
    end if;
    return query select v_prior.result_status, v_prior.result_version, v_prior.result_updated_at;
    return;
  end if;
  if v_ticket.version <> p_expected_version then
    raise exception 'support_ticket_changed' using errcode = '40001';
  end if;
  if v_ticket.status = 'resolved'
      or (p_next_status = 'awaiting_user' and v_ticket.status not in ('open', 'awaiting_support'))
      or (p_next_status = 'resolved' and v_ticket.status not in ('open', 'awaiting_support', 'awaiting_user')) then
    raise exception 'support_ticket_transition_unavailable' using errcode = '22023';
  end if;
  update cosign_private.support_tickets ticket
    set status = p_next_status, version = v_ticket.version + 1
    where ticket.id = p_ticket_id returning * into v_ticket;
  insert into cosign_private.support_ticket_transition_requests (
    actor_user_id, ticket_id, request_id, expected_version, next_status,
    result_status, result_version, result_updated_at
  ) values (
    v_actor, p_ticket_id, p_request_id, p_expected_version, p_next_status,
    v_ticket.status, v_ticket.version, v_ticket.updated_at
  );
  insert into public.audit_events (
    actor_user_id, action, subject_type, subject_id, request_id, details
  ) values (
    v_actor, 'support_ticket_status_changed', 'support_ticket', p_ticket_id, p_request_id,
    pg_catalog.jsonb_build_object('status', v_ticket.status, 'version', v_ticket.version)
  );
  return query select v_ticket.status, v_ticket.version, v_ticket.updated_at;
end;
$$;
revoke all on function public.transition_support_ticket(uuid, integer, text, uuid)
  from public, anon, authenticated;
grant execute on function public.transition_support_ticket(uuid, integer, text, uuid)
  to authenticated;

comment on table cosign_private.support_tickets is
  'Private support case metadata. All access is through owner- or MFA-gated audited RPCs.';
comment on table cosign_private.support_ticket_messages is
  'Private support conversation. Message bodies are not copied into audit events.';
