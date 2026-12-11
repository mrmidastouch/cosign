create table cosign_private.staff_support_assignment_revisions (
  ticket_id uuid primary key references cosign_private.support_tickets(id) on delete cascade,
  revision uuid not null
);
alter table cosign_private.staff_support_assignment_revisions enable row level security;
revoke all on cosign_private.staff_support_assignment_revisions
  from public, anon, authenticated, service_role;

alter table cosign_private.staff_support_assignment_requests
  add column checked_revision boolean not null default false,
  add column expected_revision uuid;

create function cosign_private.advance_staff_support_assignment_revision()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_ticket_id uuid;
begin
  if tg_op = 'UPDATE' then
    if old.revoked_at is not distinct from new.revoked_at then return null; end if;
  end if;
  if tg_op = 'DELETE' then
    if old.revoked_at is not null then return null; end if;
    v_ticket_id := old.ticket_id;
  else
    v_ticket_id := new.ticket_id;
  end if;
  insert into cosign_private.staff_support_assignment_revisions (ticket_id, revision)
    select ticket.id, pg_catalog.gen_random_uuid()
    from cosign_private.support_tickets ticket
    where ticket.id = v_ticket_id
    on conflict (ticket_id) do update set revision = excluded.revision;
  return null;
end;
$$;
revoke all on function cosign_private.advance_staff_support_assignment_revision()
  from public, anon, authenticated, service_role;

create trigger advance_staff_support_assignment_revision
after insert or update of revoked_at or delete
on cosign_private.staff_support_ticket_assignments
for each row execute function cosign_private.advance_staff_support_assignment_revision();

insert into cosign_private.staff_support_assignment_revisions (ticket_id, revision)
  select distinct on (assignment.ticket_id) assignment.ticket_id, pg_catalog.gen_random_uuid()
  from cosign_private.staff_support_ticket_assignments assignment
  order by assignment.ticket_id;

create function public.get_support_ticket_assignment_state(p_ticket_id uuid)
returns table (ticket_id uuid, revision uuid, assignee_user_id uuid)
language plpgsql stable security definer set search_path = ''
as $$
begin
  perform cosign_private.require_staff_capability('staff_access:manage');
  return query
    select ticket.id, revision_row.revision, assignment.staff_user_id
    from cosign_private.support_tickets ticket
    left join cosign_private.staff_support_assignment_revisions revision_row
      on revision_row.ticket_id = ticket.id
    left join cosign_private.staff_support_ticket_assignments assignment
      on assignment.ticket_id = ticket.id and assignment.revoked_at is null
    where ticket.id = p_ticket_id;
end;
$$;
revoke all on function public.get_support_ticket_assignment_state(uuid)
  from public, anon, authenticated, service_role;
grant execute on function public.get_support_ticket_assignment_state(uuid) to authenticated;

create function cosign_private.lock_staff_support_assignment(
  p_ticket_id uuid, p_assignee_user_id uuid
)
returns void
language plpgsql set search_path = ''
as $$
begin
  -- Serialize assignment editors on an existing ticket even when it has no assignee.
  perform 1 from cosign_private.support_tickets ticket where ticket.id = p_ticket_id for no key update;
  if not found then
    raise exception 'support_ticket_unavailable' using errcode = '42501';
  end if;
  -- Staff revocation locks the staff account before revoking its active assignments.
  perform 1 from cosign_private.staff_accounts staff
    where staff.user_id = p_assignee_user_id for share;
  perform 1 from cosign_private.staff_support_ticket_assignments assignment
    where assignment.ticket_id = p_ticket_id and assignment.revoked_at is null for update;
end;
$$;
revoke all on function cosign_private.lock_staff_support_assignment(uuid, uuid)
  from public, anon, authenticated, service_role;

alter function public.assign_support_ticket(uuid, uuid, uuid) set schema cosign_private;
revoke all on function cosign_private.assign_support_ticket(uuid, uuid, uuid)
  from public, anon, authenticated, service_role;

create function public.assign_support_ticket(
  p_ticket_id uuid, p_assignee_user_id uuid, p_request_id uuid
)
returns table (ticket_id uuid, assignee_user_id uuid)
language plpgsql security definer set search_path = ''
as $$
begin
  perform cosign_private.require_staff_capability('staff_access:manage');
  if p_ticket_id is null or p_request_id is null then
    raise exception 'invalid_support_ticket_assignment' using errcode = '22023';
  end if;
  -- Use the same lock order as the checked mutation, including for request-ID reuse.
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(auth.uid()::text || p_request_id::text, 0));
  perform cosign_private.lock_staff_support_assignment(p_ticket_id, p_assignee_user_id);
  return query select result.ticket_id, result.assignee_user_id
    from cosign_private.assign_support_ticket(p_ticket_id, p_assignee_user_id, p_request_id) result;
end;
$$;
revoke all on function public.assign_support_ticket(uuid, uuid, uuid)
  from public, anon, authenticated, service_role;
grant execute on function public.assign_support_ticket(uuid, uuid, uuid) to authenticated;

create function public.assign_support_ticket_if_current(
  p_ticket_id uuid, p_assignee_user_id uuid, p_expected_revision uuid, p_request_id uuid
)
returns table (ticket_id uuid, revision uuid, assignee_user_id uuid, outcome text)
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := cosign_private.require_staff_capability('staff_access:manage');
  v_prior cosign_private.staff_support_assignment_requests%rowtype;
  v_revision uuid;
  v_outcome text;
begin
  if p_ticket_id is null or p_request_id is null then
    raise exception 'invalid_support_ticket_assignment' using errcode = '22023';
  end if;
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(v_actor::text || p_request_id::text, 0));
  perform cosign_private.lock_staff_support_assignment(p_ticket_id, p_assignee_user_id);

  select * into v_prior from cosign_private.staff_support_assignment_requests request
    where request.actor_user_id = v_actor and request.request_id = p_request_id;
  if found then
    if not v_prior.checked_revision or v_prior.ticket_id <> p_ticket_id
        or v_prior.assignee_user_id is distinct from p_assignee_user_id
        or v_prior.expected_revision is distinct from p_expected_revision then
      raise exception 'support_ticket_assignment_request_reused' using errcode = '22023';
    end if;
    v_outcome := 'replayed';
  else
    select state.revision into v_revision
      from public.get_support_ticket_assignment_state(p_ticket_id) state;
    if v_revision is distinct from p_expected_revision then
      v_outcome := 'changed';
    else
      perform 1 from cosign_private.assign_support_ticket(
        p_ticket_id, p_assignee_user_id, p_request_id);
      update cosign_private.staff_support_assignment_requests request
        set checked_revision = true, expected_revision = p_expected_revision
        where request.actor_user_id = v_actor and request.request_id = p_request_id;
      v_outcome := 'applied';
    end if;
  end if;

  return query
    select state.ticket_id, state.revision, state.assignee_user_id, v_outcome
    from public.get_support_ticket_assignment_state(p_ticket_id) state;
end;
$$;
revoke all on function public.assign_support_ticket_if_current(uuid, uuid, uuid, uuid)
  from public, anon, authenticated, service_role;
grant execute on function public.assign_support_ticket_if_current(uuid, uuid, uuid, uuid)
  to authenticated;
