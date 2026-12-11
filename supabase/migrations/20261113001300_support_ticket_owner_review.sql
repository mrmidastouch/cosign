-- Requesters may flag a support case for owner review. Authorized staff can
-- close that review flag after looking at the case. This is in-app only; it
-- does not create email or push delivery.

alter table cosign_private.support_tickets
  add column owner_review_state text not null default 'none'
    check (owner_review_state in ('none', 'requested', 'reviewed'));

create index support_tickets_owner_review_updated_idx
  on cosign_private.support_tickets (updated_at desc, id desc)
  where owner_review_state = 'requested';

create table cosign_private.support_ticket_owner_review_requests (
  actor_user_id uuid not null references auth.users(id) on delete cascade,
  ticket_id uuid not null references cosign_private.support_tickets(id) on delete cascade,
  request_id uuid not null,
  expected_version integer not null check (expected_version > 0),
  next_state text not null check (next_state in ('requested', 'reviewed')),
  result_state text not null check (result_state in ('requested', 'reviewed')),
  result_ticket_status text not null check (
    result_ticket_status in ('open', 'awaiting_support', 'awaiting_user', 'resolved')
  ),
  result_version integer not null check (result_version > 0),
  result_updated_at timestamptz not null,
  created_at timestamptz not null default pg_catalog.now(),
  primary key (actor_user_id, request_id)
);
alter table cosign_private.support_ticket_owner_review_requests enable row level security;
revoke all on cosign_private.support_ticket_owner_review_requests
  from public, anon, authenticated, service_role;

create function public.transition_support_ticket_owner_review(
  p_ticket_id uuid,
  p_expected_version integer,
  p_next_state text,
  p_request_id uuid
)
returns table (
  status text,
  owner_review_state text,
  version integer,
  updated_at timestamptz
)
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_ticket cosign_private.support_tickets%rowtype;
  v_prior cosign_private.support_ticket_owner_review_requests%rowtype;
  v_can_manage boolean;
begin
  if v_actor is null then
    raise exception 'support_ticket_auth_required' using errcode = '42501';
  end if;
  if p_ticket_id is null or p_expected_version is null or p_expected_version < 1
      or p_request_id is null or p_next_state is null
      or p_next_state not in ('requested', 'reviewed') then
    raise exception 'invalid_support_ticket_owner_review' using errcode = '22023';
  end if;
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(v_actor::text || p_request_id::text, 0));

  select * into v_ticket from cosign_private.support_tickets ticket
    where ticket.id = p_ticket_id for update;
  if not found then
    raise exception 'support_ticket_unavailable' using errcode = '42501';
  end if;
  v_can_manage := cosign_private.current_staff_can_manage_access();

  if p_next_state = 'requested' then
    if v_ticket.requester_user_id <> v_actor then
      raise exception 'support_ticket_unavailable' using errcode = '42501';
    end if;
  else
    if not v_can_manage then
      perform cosign_private.require_staff_capability('support_tickets:review');
      if not cosign_private.staff_can_access_support_ticket(v_actor, p_ticket_id) then
        raise exception 'support_ticket_unavailable' using errcode = '42501';
      end if;
    end if;
  end if;

  select * into v_prior from cosign_private.support_ticket_owner_review_requests request_row
    where request_row.actor_user_id = v_actor and request_row.request_id = p_request_id;
  if found then
    if v_prior.ticket_id <> p_ticket_id
        or v_prior.expected_version <> p_expected_version
        or v_prior.next_state <> p_next_state then
      raise exception 'support_ticket_owner_review_request_reused' using errcode = '22023';
    end if;
    return query select v_prior.result_ticket_status, v_prior.result_state,
      v_prior.result_version, v_prior.result_updated_at;
    return;
  end if;

  if v_ticket.version <> p_expected_version then
    raise exception 'support_ticket_changed' using errcode = '40001';
  end if;
  if p_next_state = 'reviewed' and v_ticket.owner_review_state <> 'requested' then
    raise exception 'support_ticket_owner_review_not_requested' using errcode = '22023';
  end if;

  if v_ticket.owner_review_state <> p_next_state then
    update cosign_private.support_tickets ticket
      set owner_review_state = p_next_state,
          version = ticket.version + 1
      where ticket.id = p_ticket_id
      returning * into v_ticket;
    insert into public.audit_events (
      actor_user_id, action, subject_type, subject_id, request_id, details
    ) values (
      v_actor,
      case when p_next_state = 'requested'
        then 'support_ticket_owner_review_requested'
        else 'support_ticket_owner_review_completed' end,
      'support_ticket', p_ticket_id, p_request_id,
      pg_catalog.jsonb_build_object(
        'owner_review_state', v_ticket.owner_review_state,
        'version', v_ticket.version
      )
    );
  end if;

  insert into cosign_private.support_ticket_owner_review_requests (
    actor_user_id, ticket_id, request_id, expected_version, next_state,
    result_state, result_ticket_status, result_version, result_updated_at
  ) values (
    v_actor, p_ticket_id, p_request_id, p_expected_version, p_next_state,
    v_ticket.owner_review_state, v_ticket.status, v_ticket.version, v_ticket.updated_at
  );
  return query select v_ticket.status, v_ticket.owner_review_state,
    v_ticket.version, v_ticket.updated_at;
end;
$$;
revoke all on function public.transition_support_ticket_owner_review(uuid, integer, text, uuid)
  from public, anon, authenticated;
grant execute on function public.transition_support_ticket_owner_review(uuid, integer, text, uuid)
  to authenticated;

create function public.list_support_ticket_owner_review_states(p_ticket_ids uuid[])
returns table (
  ticket_id uuid,
  owner_review_state text,
  version integer,
  updated_at timestamptz
)
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_ticket cosign_private.support_tickets%rowtype;
  v_count integer := 0;
  v_can_manage boolean;
begin
  if v_actor is null then
    raise exception 'support_ticket_auth_required' using errcode = '42501';
  end if;
  if p_ticket_ids is null or pg_catalog.cardinality(p_ticket_ids) > 25
      or exists (select 1 from pg_catalog.unnest(p_ticket_ids) as ids(id) where ids.id is null)
      or (select pg_catalog.count(distinct ids.id) from pg_catalog.unnest(p_ticket_ids) as ids(id))
        <> pg_catalog.cardinality(p_ticket_ids) then
    raise exception 'invalid_support_ticket_page' using errcode = '22023';
  end if;
  v_can_manage := cosign_private.current_staff_can_manage_access();
  for v_ticket in
    select ticket.* from cosign_private.support_tickets ticket
      where ticket.id = any(p_ticket_ids)
      order by ticket.id
  loop
    if v_ticket.requester_user_id <> v_actor and not v_can_manage then
      perform cosign_private.require_staff_capability('support_tickets:review');
      if not cosign_private.staff_can_access_support_ticket(v_actor, v_ticket.id) then
        raise exception 'support_ticket_unavailable' using errcode = '42501';
      end if;
    end if;
    ticket_id := v_ticket.id;
    owner_review_state := v_ticket.owner_review_state;
    version := v_ticket.version;
    updated_at := v_ticket.updated_at;
    v_count := v_count + 1;
    return next;
  end loop;
  if v_count <> pg_catalog.cardinality(p_ticket_ids) then
    raise exception 'support_ticket_unavailable' using errcode = '42501';
  end if;
  if v_count > 0 then
    insert into public.audit_events (
      actor_user_id, action, subject_type, subject_id, request_id, details
    ) values (
      v_actor, 'support_ticket_owner_review_state_read', 'support_ticket_queue',
      p_ticket_ids[1],
      pg_catalog.gen_random_uuid(),
      pg_catalog.jsonb_build_object('result_count', v_count, 'staff_scope', v_can_manage)
    );
  end if;
end;
$$;
revoke all on function public.list_support_ticket_owner_review_states(uuid[])
  from public, anon, authenticated;
grant execute on function public.list_support_ticket_owner_review_states(uuid[])
  to authenticated;
