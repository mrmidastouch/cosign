-- Provide a narrow, audited view of operational events to explicitly
-- authorized staff. Audit details remain private and are never returned.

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
    'staff_access:manage',
    'audit_trail:read'
  ));

create or replace function public.set_cosign_staff_access(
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
begin
  if p_subject_user_id is null or p_request_id is null or p_active is null
      or p_capabilities is null or pg_catalog.cardinality(p_capabilities) > 7
      or exists (select 1 from pg_catalog.unnest(p_capabilities) item
        where item is null or item not in (
          'creator_safety_reports:review', 'support_tickets:review',
          'product_analytics:read', 'account_deletion:review',
          'referral_program:review', 'staff_access:manage', 'audit_trail:read'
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

create index audit_events_recent_id_idx on public.audit_events (id desc)
  include (occurred_at, actor_user_id, action, subject_type, subject_id, request_id);

create function public.list_staff_audit_events(
  p_before_id bigint default null,
  p_action text default null,
  p_subject_type text default null,
  p_limit integer default 26
)
returns table (
  event_id text,
  occurred_at timestamptz,
  actor_user_id uuid,
  action text,
  subject_type text,
  subject_id uuid,
  request_id uuid
)
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := cosign_private.require_staff_capability('audit_trail:read');
  v_count integer := 0;
  v_page_id uuid := pg_catalog.gen_random_uuid();
begin
  if p_limit is null or p_limit < 1 or p_limit > 26
      or (p_before_id is not null and p_before_id < 1)
      or (p_action is not null and p_action !~ '^[a-z0-9_:-]{1,80}$')
      or (p_subject_type is not null and p_subject_type !~ '^[a-z0-9_:-]{1,80}$') then
    raise exception 'invalid_staff_audit_page' using errcode = '22023';
  end if;

  select count(*)::integer into v_count
  from (
    select event.id
    from public.audit_events event
    where event.occurred_at >= pg_catalog.now() - interval '90 days'
      and (p_action = 'staff_audit_trail_read' or event.action <> 'staff_audit_trail_read')
      and (p_before_id is null or event.id < p_before_id)
      and (p_action is null or event.action = p_action)
      and (p_subject_type is null or event.subject_type = p_subject_type)
    order by event.id desc
    limit p_limit
  ) page;

  return query
    select event.id::text, event.occurred_at, event.actor_user_id, event.action,
      event.subject_type, event.subject_id, event.request_id
    from public.audit_events event
    where event.occurred_at >= pg_catalog.now() - interval '90 days'
      and (p_action = 'staff_audit_trail_read' or event.action <> 'staff_audit_trail_read')
      and (p_before_id is null or event.id < p_before_id)
      and (p_action is null or event.action = p_action)
      and (p_subject_type is null or event.subject_type = p_subject_type)
    order by event.id desc
    limit p_limit;

  insert into public.audit_events (
    actor_user_id, action, subject_type, subject_id, request_id, details
  ) values (
    v_actor, 'staff_audit_trail_read', 'staff_audit_trail', v_page_id, v_page_id,
    pg_catalog.jsonb_build_object(
      'result_count', v_count, 'before_id', p_before_id,
      'action_filter', p_action, 'subject_type_filter', p_subject_type,
      'window_days', 90
    )
  );
end;
$$;
revoke all on function public.list_staff_audit_events(bigint, text, text, integer)
  from public, anon, authenticated;
grant execute on function public.list_staff_audit_events(bigint, text, text, integer)
  to authenticated;
comment on function public.list_staff_audit_events(bigint, text, text, integer) is
  'AAL2 audit_trail:read only. Returns up to 26 action/subject/timestamp/opaque-ID rows from the last 90 days, excludes details, hides its own read events unless explicitly filtered, and audits every page read.';
