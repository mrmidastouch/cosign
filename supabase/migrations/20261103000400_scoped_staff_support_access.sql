-- Scope regular support staff to explicitly assigned cases. An AAL2 staff
-- access manager (bootstrapped by the trusted project owner) can provision
-- staff identities/capabilities and assign cases. No client metadata grants
-- staff access, and ordinary support staff cannot browse or mutate unassigned
-- tickets.

alter table cosign_private.staff_capabilities
  drop constraint if exists staff_capabilities_capability_check;
alter table cosign_private.staff_capabilities
  add constraint staff_capabilities_capability_check
  check (capability in (
    'creator_safety_reports:review',
    'support_tickets:review',
    'product_analytics:read',
    'account_deletion:review',
    'referral_program:review',
    'staff_access:manage'
  ));

create table cosign_private.staff_support_ticket_assignments (
  id uuid primary key default pg_catalog.gen_random_uuid(),
  ticket_id uuid not null references cosign_private.support_tickets(id) on delete cascade,
  staff_user_id uuid not null references cosign_private.staff_accounts(user_id) on delete cascade,
  assigned_by_user_id uuid references auth.users(id) on delete set null,
  assigned_at timestamptz not null default pg_catalog.now(),
  revoked_at timestamptz,
  revoked_by_user_id uuid references auth.users(id) on delete set null,
  check ((revoked_at is null) = (revoked_by_user_id is null))
);
create unique index staff_support_ticket_assignments_current_idx
  on cosign_private.staff_support_ticket_assignments(ticket_id)
  where revoked_at is null;
create index staff_support_ticket_assignments_staff_current_idx
  on cosign_private.staff_support_ticket_assignments(staff_user_id, ticket_id)
  where revoked_at is null;
alter table cosign_private.staff_support_ticket_assignments enable row level security;
revoke all on cosign_private.staff_support_ticket_assignments
  from public, anon, authenticated, service_role;
comment on table cosign_private.staff_support_ticket_assignments is
  'Private case assignments for Cosign support staff. Every assignment change is audited; staff can read or act only on currently assigned cases unless separately granted staff_access:manage.';

create function cosign_private.staff_can_access_support_ticket(
  p_staff_user_id uuid,
  p_ticket_id uuid
)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select p_staff_user_id is not null and p_ticket_id is not null and exists (
    select 1
    from cosign_private.staff_support_ticket_assignments assignment
    join cosign_private.staff_accounts staff
      on staff.user_id = assignment.staff_user_id and staff.revoked_at is null
    join cosign_private.staff_capabilities capability
      on capability.user_id = staff.user_id
      and capability.capability = 'support_tickets:review'
    where assignment.staff_user_id = p_staff_user_id
      and assignment.ticket_id = p_ticket_id
      and assignment.revoked_at is null
  );
$$;
revoke all on function cosign_private.staff_can_access_support_ticket(uuid, uuid)
  from public, anon, authenticated, service_role;

create function cosign_private.current_staff_can_manage_access()
returns boolean
language sql stable security definer set search_path = ''
as $$
  select auth.uid() is not null
    and coalesce(auth.jwt() ->> 'aal', 'aal1') = 'aal2'
    and exists (
      select 1 from cosign_private.staff_accounts staff
      join cosign_private.staff_capabilities capability
        on capability.user_id = staff.user_id
        and capability.capability = 'staff_access:manage'
      where staff.user_id = auth.uid() and staff.revoked_at is null
    );
$$;
revoke all on function cosign_private.current_staff_can_manage_access()
  from public, anon, authenticated, service_role;

create function cosign_private.audit_staff_support_ticket_assignment()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid;
  v_action text;
  v_ticket_id uuid;
  v_staff_user_id uuid;
begin
  if tg_op = 'DELETE' then
    v_actor := auth.uid();
    v_action := 'support_ticket_assignment_removed';
    v_ticket_id := old.ticket_id;
    v_staff_user_id := old.staff_user_id;
  elsif tg_op = 'INSERT' then
    v_actor := coalesce(new.assigned_by_user_id, auth.uid());
    v_action := 'support_ticket_assigned';
    v_ticket_id := new.ticket_id;
    v_staff_user_id := new.staff_user_id;
  else
    v_actor := coalesce(new.revoked_by_user_id, new.assigned_by_user_id, auth.uid());
    v_action := case when old.revoked_at is null and new.revoked_at is not null
      then 'support_ticket_assignment_revoked' else 'support_ticket_assignment_updated' end;
    v_ticket_id := new.ticket_id;
    v_staff_user_id := new.staff_user_id;
  end if;
  insert into public.audit_events (
    actor_user_id, action, subject_type, subject_id, details
  ) values (
    v_actor, v_action, 'support_ticket', v_ticket_id,
    pg_catalog.jsonb_build_object('staff_user_id', v_staff_user_id)
  );
  if tg_op = 'DELETE' then return old; end if;
  return new;
end;
$$;
revoke all on function cosign_private.audit_staff_support_ticket_assignment()
  from public, anon, authenticated, service_role;
create trigger staff_support_ticket_assignments_audit
  after insert or update or delete on cosign_private.staff_support_ticket_assignments
  for each row execute function cosign_private.audit_staff_support_ticket_assignment();

create table cosign_private.staff_access_management_requests (
  actor_user_id uuid not null references auth.users(id) on delete cascade,
  request_id uuid not null,
  subject_user_id uuid not null references auth.users(id) on delete restrict,
  active boolean not null,
  capabilities text[] not null,
  created_at timestamptz not null default pg_catalog.now(),
  primary key (actor_user_id, request_id)
);
alter table cosign_private.staff_access_management_requests enable row level security;
revoke all on cosign_private.staff_access_management_requests
  from public, anon, authenticated, service_role;

create function public.set_cosign_staff_access(
  p_subject_user_id uuid,
  p_active boolean,
  p_capabilities text[],
  p_request_id uuid
)
returns table (user_id uuid, active boolean, capabilities text[])
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := cosign_private.require_staff_capability('staff_access:manage');
  v_prior cosign_private.staff_access_management_requests%rowtype;
  v_capabilities text[];
begin
  if p_subject_user_id is null or p_request_id is null or p_active is null
      or p_capabilities is null or pg_catalog.cardinality(p_capabilities) > 6
      or exists (select 1 from pg_catalog.unnest(p_capabilities) item
        where item is null or item not in (
          'creator_safety_reports:review', 'support_tickets:review',
          'product_analytics:read', 'account_deletion:review',
          'referral_program:review', 'staff_access:manage'
        ))
      or (select count(distinct item) from pg_catalog.unnest(p_capabilities) item)
        <> pg_catalog.cardinality(p_capabilities)
      or (not p_active and pg_catalog.cardinality(p_capabilities) <> 0) then
    raise exception 'invalid_cosign_staff_access' using errcode = '22023';
  end if;

  if p_active and not exists (
    select 1 from auth.users account
    where account.id = p_subject_user_id
      and account.email_confirmed_at is not null
  ) then
    raise exception 'staff_account_unavailable' using errcode = '42501';
  end if;

  if p_subject_user_id = v_actor
      and (not p_active or not ('staff_access:manage' = any(p_capabilities)))
      and not exists (
        select 1 from cosign_private.staff_accounts staff
        join cosign_private.staff_capabilities capability
          on capability.user_id = staff.user_id
          and capability.capability = 'staff_access:manage'
        where staff.user_id <> v_actor and staff.revoked_at is null
      ) then
    raise exception 'cannot_remove_last_staff_access_manager' using errcode = '42501';
  end if;

  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(v_actor::text || p_request_id::text, 0));
  select * into v_prior from cosign_private.staff_access_management_requests request
    where request.actor_user_id = v_actor and request.request_id = p_request_id;
  if found then
    if v_prior.subject_user_id <> p_subject_user_id
        or v_prior.active <> p_active
        or v_prior.capabilities <> p_capabilities then
      raise exception 'cosign_staff_access_request_reused' using errcode = '22023';
    end if;
    return query select p_subject_user_id, p_active, p_capabilities;
    return;
  end if;

  if p_active then
    insert into cosign_private.staff_accounts as existing_staff
      (user_id, granted_by, revoked_at, revoked_by)
      values (p_subject_user_id, v_actor, null, null)
      on conflict on constraint staff_accounts_pkey do update set
        granted_by = case when existing_staff.revoked_at is not null
          then excluded.granted_by else existing_staff.granted_by end,
        granted_at = case when existing_staff.revoked_at is not null
          then pg_catalog.now() else existing_staff.granted_at end,
        revoked_at = null, revoked_by = null;
    delete from cosign_private.staff_capabilities capability
      where capability.user_id = p_subject_user_id
        and not (capability.capability = any(p_capabilities));
    insert into cosign_private.staff_capabilities(user_id, capability)
      select p_subject_user_id, item
      from pg_catalog.unnest(p_capabilities) item
      on conflict on constraint staff_capabilities_pkey do nothing;
  else
    update cosign_private.staff_accounts staff set
      revoked_at = pg_catalog.now(), revoked_by = v_actor
      where staff.user_id = p_subject_user_id and staff.revoked_at is null;
    delete from cosign_private.staff_capabilities capability
      where capability.user_id = p_subject_user_id;
    update cosign_private.staff_support_ticket_assignments assignment set
      revoked_at = pg_catalog.now(), revoked_by_user_id = v_actor
      where assignment.staff_user_id = p_subject_user_id
        and assignment.revoked_at is null;
  end if;

  insert into cosign_private.staff_access_management_requests(
    actor_user_id, request_id, subject_user_id, active, capabilities
  ) values (
    v_actor, p_request_id, p_subject_user_id, p_active, p_capabilities
  );
  insert into public.audit_events (
    actor_user_id, action, subject_type, subject_id, request_id, details
  ) values (
    v_actor, case when p_active then 'cosign_staff_access_granted' else 'cosign_staff_access_revoked' end,
    'cosign_staff_account', p_subject_user_id, p_request_id,
    pg_catalog.jsonb_build_object('capabilities', p_capabilities)
  );
  return query select p_subject_user_id, p_active, p_capabilities;
end;
$$;
revoke all on function public.set_cosign_staff_access(uuid, boolean, text[], uuid)
  from public, anon, authenticated;
grant execute on function public.set_cosign_staff_access(uuid, boolean, text[], uuid)
  to authenticated;
comment on function public.set_cosign_staff_access(uuid, boolean, text[], uuid) is
  'AAL2 staff_access:manage only. Creates/reactivates or immediately revokes a separately provisioned Staff identity, replaces its capability set, revokes case assignments, and audits each change. The first manager must be provisioned by the trusted project owner.';

create function public.list_cosign_staff_access()
returns table (
  user_id uuid,
  email text,
  active boolean,
  capabilities text[],
  granted_at timestamptz,
  revoked_at timestamptz
)
language plpgsql security definer set search_path = ''
as $$
begin
  perform cosign_private.require_staff_capability('staff_access:manage');
  return query
    select staff.user_id, user_row.email::text, staff.revoked_at is null,
      coalesce(pg_catalog.array_agg(capability.capability order by capability.capability)
        filter (where capability.capability is not null), '{}'::text[]),
      staff.granted_at, staff.revoked_at
    from cosign_private.staff_accounts staff
    join auth.users user_row on user_row.id = staff.user_id
    left join cosign_private.staff_capabilities capability
      on capability.user_id = staff.user_id
    group by staff.user_id, user_row.email, staff.revoked_at, staff.granted_at
    order by staff.granted_at desc, staff.user_id;
end;
$$;
revoke all on function public.list_cosign_staff_access()
  from public, anon, authenticated;
grant execute on function public.list_cosign_staff_access() to authenticated;
comment on function public.list_cosign_staff_access() is
  'Returns only staff identity email, active status, capabilities and grant/revoke timestamps to an AAL2 staff access manager.';

create function public.find_cosign_account_for_staff_access(p_email text)
returns table (user_id uuid, email text)
language plpgsql security definer set search_path = ''
as $$
declare
  v_email text := pg_catalog.lower(pg_catalog.btrim(p_email));
begin
  perform cosign_private.require_staff_capability('staff_access:manage');
  if v_email is null or pg_catalog.char_length(v_email) > 320
      or v_email !~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$' then
    raise exception 'invalid_staff_account_email' using errcode = '22023';
  end if;
  return query
    select account.id, account.email::text
    from auth.users account
    where pg_catalog.lower(account.email) = v_email
      and account.email_confirmed_at is not null
    limit 1;
end;
$$;
revoke all on function public.find_cosign_account_for_staff_access(text)
  from public, anon, authenticated;
grant execute on function public.find_cosign_account_for_staff_access(text)
  to authenticated;
comment on function public.find_cosign_account_for_staff_access(text) is
  'Resolves only a confirmed account email to an identity for an AAL2 staff access manager. It does not send an invitation or email.';

create table cosign_private.staff_support_assignment_requests (
  actor_user_id uuid not null references auth.users(id) on delete cascade,
  request_id uuid not null,
  ticket_id uuid not null references cosign_private.support_tickets(id) on delete cascade,
  assignee_user_id uuid references cosign_private.staff_accounts(user_id) on delete restrict,
  created_at timestamptz not null default pg_catalog.now(),
  primary key (actor_user_id, request_id)
);
alter table cosign_private.staff_support_assignment_requests enable row level security;
revoke all on cosign_private.staff_support_assignment_requests
  from public, anon, authenticated, service_role;

create function public.assign_support_ticket(
  p_ticket_id uuid,
  p_assignee_user_id uuid,
  p_request_id uuid
)
returns table (ticket_id uuid, assignee_user_id uuid)
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := cosign_private.require_staff_capability('staff_access:manage');
  v_prior cosign_private.staff_support_assignment_requests%rowtype;
begin
  if p_ticket_id is null or p_request_id is null then
    raise exception 'invalid_support_ticket_assignment' using errcode = '22023';
  end if;
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(v_actor::text || p_request_id::text, 0));
  select * into v_prior from cosign_private.staff_support_assignment_requests request
    where request.actor_user_id = v_actor and request.request_id = p_request_id;
  if found then
    if v_prior.ticket_id <> p_ticket_id
        or v_prior.assignee_user_id is distinct from p_assignee_user_id then
      raise exception 'support_ticket_assignment_request_reused' using errcode = '22023';
    end if;
    return query select p_ticket_id, p_assignee_user_id;
    return;
  end if;
  if not exists (
    select 1 from cosign_private.support_tickets ticket where ticket.id = p_ticket_id
  ) then
    raise exception 'support_ticket_unavailable' using errcode = '42501';
  end if;
  if p_assignee_user_id is not null and not exists (
    select 1 from cosign_private.staff_accounts staff
    join cosign_private.staff_capabilities capability
      on capability.user_id = staff.user_id
      and capability.capability = 'support_tickets:review'
    where staff.user_id = p_assignee_user_id and staff.revoked_at is null
  ) then
    raise exception 'support_ticket_assignee_unavailable' using errcode = '22023';
  end if;

  update cosign_private.staff_support_ticket_assignments assignment set
    revoked_at = pg_catalog.now(), revoked_by_user_id = v_actor
    where assignment.ticket_id = p_ticket_id and assignment.revoked_at is null;
  if p_assignee_user_id is not null then
    insert into cosign_private.staff_support_ticket_assignments(
      ticket_id, staff_user_id, assigned_by_user_id
    ) values (p_ticket_id, p_assignee_user_id, v_actor);
  end if;
  insert into cosign_private.staff_support_assignment_requests(
    actor_user_id, request_id, ticket_id, assignee_user_id
  ) values (v_actor, p_request_id, p_ticket_id, p_assignee_user_id);
  insert into public.audit_events (
    actor_user_id, action, subject_type, subject_id, request_id, details
  ) values (
    v_actor, case when p_assignee_user_id is null
      then 'support_ticket_unassigned' else 'support_ticket_assignment_set' end,
    'support_ticket', p_ticket_id, p_request_id,
    pg_catalog.jsonb_build_object('assignee_user_id', p_assignee_user_id)
  );
  return query select p_ticket_id, p_assignee_user_id;
end;
$$;
revoke all on function public.assign_support_ticket(uuid, uuid, uuid)
  from public, anon, authenticated;
grant execute on function public.assign_support_ticket(uuid, uuid, uuid)
  to authenticated;

create function public.list_support_ticket_assignments(p_ticket_ids uuid[])
returns table (ticket_id uuid, assignee_user_id uuid, assignee_email text)
language plpgsql security definer set search_path = ''
as $$
begin
  perform cosign_private.require_staff_capability('staff_access:manage');
  if p_ticket_ids is null or pg_catalog.cardinality(p_ticket_ids) > 100
      or exists (select 1 from pg_catalog.unnest(p_ticket_ids) item where item is null)
      or (select count(distinct item) from pg_catalog.unnest(p_ticket_ids) item)
        <> pg_catalog.cardinality(p_ticket_ids) then
    raise exception 'invalid_support_ticket_assignment_page' using errcode = '22023';
  end if;
  return query
    select assignment.ticket_id, assignment.staff_user_id, user_row.email::text
    from cosign_private.staff_support_ticket_assignments assignment
    join auth.users user_row on user_row.id = assignment.staff_user_id
    where assignment.ticket_id = any(p_ticket_ids)
      and assignment.revoked_at is null
    order by assignment.ticket_id;
end;
$$;
revoke all on function public.list_support_ticket_assignments(uuid[])
  from public, anon, authenticated;
grant execute on function public.list_support_ticket_assignments(uuid[])
  to authenticated;

create or replace function public.list_support_tickets(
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
  v_actor uuid := auth.uid();
  v_can_manage boolean := cosign_private.current_staff_can_manage_access();
  v_row record;
  v_count integer := 0;
  v_page_id uuid := pg_catalog.gen_random_uuid();
begin
  if not v_can_manage then
    v_actor := cosign_private.require_staff_capability('support_tickets:review');
  end if;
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
      and (v_can_manage or cosign_private.staff_can_access_support_ticket(v_actor, ticket.id))
      and (p_before_at is null or (ticket.updated_at, ticket.id) < (p_before_at, p_before_id))
    order by ticket.updated_at desc, ticket.id desc limit p_limit
  loop
    insert into public.audit_events(actor_user_id, action, subject_type, subject_id, details)
    values (v_actor, 'support_ticket_viewed', 'support_ticket', v_row.id,
      pg_catalog.jsonb_build_object('purpose', 'staff_queue', 'assigned_scope', not v_can_manage));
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
  insert into public.audit_events(actor_user_id, action, subject_type, subject_id, request_id, details)
  values (v_actor, 'support_ticket_queue_read', 'support_ticket_queue', v_page_id, v_page_id,
    pg_catalog.jsonb_build_object('status_filter', p_status, 'result_count', v_count,
      'assigned_scope', not v_can_manage));
end;
$$;
revoke all on function public.list_support_tickets(text, timestamptz, uuid, integer)
  from public, anon, authenticated;
grant execute on function public.list_support_tickets(text, timestamptz, uuid, integer)
  to authenticated;

create or replace function public.list_support_ticket_messages(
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
  select * into v_ticket from cosign_private.support_tickets ticket where ticket.id = p_ticket_id;
  if not found then raise exception 'support_ticket_unavailable' using errcode = '42501'; end if;
  if v_ticket.requester_user_id <> v_actor then
    if not cosign_private.current_staff_can_manage_access() then
      perform cosign_private.require_staff_capability('support_tickets:review');
    end if;
    if not cosign_private.current_staff_can_manage_access()
        and not cosign_private.staff_can_access_support_ticket(v_actor, p_ticket_id) then
      raise exception 'support_ticket_unavailable' using errcode = '42501';
    end if;
    v_is_staff := true;
  end if;
  for v_row in
    select message.id, message.author_role, message.body, message.created_at
    from cosign_private.support_ticket_messages message
    where message.ticket_id = p_ticket_id
      and (p_before_at is null or (message.created_at, message.id) < (p_before_at, p_before_id))
    order by message.created_at desc, message.id desc limit p_limit
  loop
    insert into public.audit_events(actor_user_id, action, subject_type, subject_id, details)
    values (v_actor, 'support_ticket_message_viewed', 'support_ticket_message', v_row.id,
      pg_catalog.jsonb_build_object('purpose', case when v_is_staff then 'staff_reply' else 'requester_history' end));
    message_id := v_row.id;
    author_role := v_row.author_role;
    body := v_row.body;
    created_at := v_row.created_at;
    v_count := v_count + 1;
    return next;
  end loop;
  insert into public.audit_events(actor_user_id, action, subject_type, subject_id, request_id, details)
  values (v_actor, 'support_ticket_messages_read', 'support_ticket', p_ticket_id, v_page_id,
    pg_catalog.jsonb_build_object('result_count', v_count, 'staff_access', v_is_staff));
end;
$$;
revoke all on function public.list_support_ticket_messages(uuid, timestamptz, uuid, integer)
  from public, anon, authenticated;
grant execute on function public.list_support_ticket_messages(uuid, timestamptz, uuid, integer)
  to authenticated;

create or replace function public.reply_to_support_ticket(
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
  v_can_manage boolean := cosign_private.current_staff_can_manage_access();
begin
  if v_actor is null then raise exception 'support_ticket_auth_required' using errcode = '42501'; end if;
  if p_ticket_id is null or p_expected_version is null or p_expected_version < 1
      or p_request_id is null or v_body is null
      or pg_catalog.char_length(v_body) not between 1 and 4000 then
    raise exception 'invalid_support_ticket_reply' using errcode = '22023';
  end if;
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(v_actor::text || p_request_id::text, 0));
  select * into v_ticket from cosign_private.support_tickets ticket
    where ticket.id = p_ticket_id for update;
  if not found then raise exception 'support_ticket_unavailable' using errcode = '42501'; end if;
  if v_ticket.requester_user_id <> v_actor then
    if not v_can_manage then
      perform cosign_private.require_staff_capability('support_tickets:review');
    end if;
    if not v_can_manage and not cosign_private.staff_can_access_support_ticket(v_actor, p_ticket_id) then
      raise exception 'support_ticket_unavailable' using errcode = '42501';
    end if;
    v_staff := true;
  end if;
  select * into v_prior from cosign_private.support_ticket_messages message
    where message.actor_user_id = v_actor and message.request_id = p_request_id;
  if found then
    if v_prior.request_kind <> 'reply' or v_prior.ticket_id <> p_ticket_id
        or v_prior.expected_version <> p_expected_version or v_prior.body <> v_body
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
  ) values (p_ticket_id, v_actor, case when v_staff then 'staff' else 'requester' end,
    'reply', p_request_id, p_expected_version, v_body,
    v_ticket.status, v_ticket.version, v_ticket.updated_at);
  insert into public.audit_events(actor_user_id, action, subject_type, subject_id, request_id, details)
  values (v_actor, case when v_staff then 'support_ticket_staff_replied' else 'support_ticket_requester_replied' end,
    'support_ticket', p_ticket_id, p_request_id,
    pg_catalog.jsonb_build_object('status', v_ticket.status, 'version', v_ticket.version));
  return query select v_ticket.status, v_ticket.version, v_ticket.updated_at;
end;
$$;
revoke all on function public.reply_to_support_ticket(uuid, integer, text, uuid)
  from public, anon, authenticated;
grant execute on function public.reply_to_support_ticket(uuid, integer, text, uuid)
  to authenticated;

create or replace function public.transition_support_ticket(
  p_ticket_id uuid,
  p_expected_version integer,
  p_next_status text,
  p_request_id uuid
)
returns table (status text, version integer, updated_at timestamptz)
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_ticket cosign_private.support_tickets%rowtype;
  v_prior cosign_private.support_ticket_transition_requests%rowtype;
  v_can_manage boolean := cosign_private.current_staff_can_manage_access();
begin
  if v_actor is null then
    raise exception 'staff_operation_unavailable' using errcode = '42501';
  end if;
  if not v_can_manage then
    v_actor := cosign_private.require_staff_capability('support_tickets:review');
  end if;
  if p_ticket_id is null or p_expected_version is null or p_expected_version < 1
      or p_request_id is null or p_next_status is null
      or p_next_status not in ('awaiting_user', 'resolved') then
    raise exception 'invalid_support_ticket_transition' using errcode = '22023';
  end if;
  if not v_can_manage and not cosign_private.staff_can_access_support_ticket(v_actor, p_ticket_id) then
    raise exception 'support_ticket_unavailable' using errcode = '42501';
  end if;
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(v_actor::text || p_request_id::text, 0));
  select * into v_ticket from cosign_private.support_tickets ticket
    where ticket.id = p_ticket_id for update;
  if not found then raise exception 'support_ticket_unavailable' using errcode = '42501'; end if;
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
  update cosign_private.support_tickets ticket set
    status = p_next_status, version = v_ticket.version + 1
    where ticket.id = p_ticket_id returning * into v_ticket;
  insert into cosign_private.support_ticket_transition_requests (
    actor_user_id, ticket_id, request_id, expected_version, next_status,
    result_status, result_version, result_updated_at
  ) values (v_actor, p_ticket_id, p_request_id, p_expected_version, p_next_status,
    v_ticket.status, v_ticket.version, v_ticket.updated_at);
  insert into public.audit_events(actor_user_id, action, subject_type, subject_id, request_id, details)
  values (v_actor, 'support_ticket_staff_transitioned', 'support_ticket', p_ticket_id, p_request_id,
    pg_catalog.jsonb_build_object('status', v_ticket.status, 'version', v_ticket.version));
  return query select v_ticket.status, v_ticket.version, v_ticket.updated_at;
end;
$$;
revoke all on function public.transition_support_ticket(uuid, integer, text, uuid)
  from public, anon, authenticated;
grant execute on function public.transition_support_ticket(uuid, integer, text, uuid)
  to authenticated;

comment on function public.list_support_tickets(text, timestamptz, uuid, integer) is
  'AAL2 support reviewers see only currently assigned cases. AAL2 staff_access:manage operators may see the full queue to assign work. Every case and queue read is audited.';
