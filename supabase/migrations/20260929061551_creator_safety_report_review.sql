-- Staff-only, audited review of the private Creator safety report queue.
-- This changes report triage state only; it does not suspend accounts or
-- remove content. Staff capabilities are provisioned by a trusted operator.
-- Test: creator_safety_report_review.sql.

create table cosign_private.staff_capabilities (
  user_id uuid not null references auth.users (id) on delete cascade,
  capability text not null check (
    capability in ('creator_safety_reports:review')
  ),
  granted_at timestamptz not null default now(),
  primary key (user_id, capability)
);
alter table cosign_private.staff_capabilities enable row level security;
revoke all on cosign_private.staff_capabilities from public, anon, authenticated;
comment on table cosign_private.staff_capabilities is
  'Private staff authorization. Provision only through the trusted Supabase project owner; never through client metadata or app UI.';

create function cosign_private.audit_staff_capability_change()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_user_id uuid;
  v_capability text;
  v_action text;
begin
  if tg_op = 'DELETE' then
    v_user_id := old.user_id;
    v_capability := old.capability;
    v_action := 'staff_capability_revoked';
  elsif tg_op = 'UPDATE' then
    v_user_id := new.user_id;
    v_capability := new.capability;
    v_action := 'staff_capability_updated';
  else
    v_user_id := new.user_id;
    v_capability := new.capability;
    v_action := 'staff_capability_granted';
  end if;
  insert into public.audit_events (
    actor_user_id, action, subject_type, subject_id, details
  ) values (
    auth.uid(), v_action, 'staff_capability', v_user_id,
    pg_catalog.jsonb_build_object(
      'capability', v_capability, 'database_actor', session_user,
      'previous_user_id', case when tg_op = 'UPDATE' then old.user_id end,
      'previous_capability', case when tg_op = 'UPDATE' then old.capability end
    )
  );
  if tg_op = 'DELETE' then return old; end if;
  return new;
end;
$$;
revoke all on function cosign_private.audit_staff_capability_change()
  from public, anon, authenticated;
create trigger staff_capabilities_audit
  after insert or update or delete on cosign_private.staff_capabilities
  for each row execute function cosign_private.audit_staff_capability_change();

create function cosign_private.require_staff_capability(p_capability text)
returns uuid
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
begin
  if v_actor is null or coalesce(auth.jwt() ->> 'aal', 'aal1') <> 'aal2'
      or not exists (
    select 1 from cosign_private.staff_capabilities capability
    where capability.user_id = v_actor
      and capability.capability = p_capability
  ) then
    raise exception 'staff_operation_unavailable' using errcode = '42501';
  end if;
  return v_actor;
end;
$$;
revoke all on function cosign_private.require_staff_capability(text)
  from public, anon, authenticated;

alter table cosign_private.creator_safety_reports
  add column version integer not null default 1 check (version > 0),
  add column updated_at timestamptz not null default now();
create trigger creator_safety_reports_updated_at
  before update on cosign_private.creator_safety_reports
  for each row execute function cosign_private.set_updated_at();

create table cosign_private.creator_safety_report_review_requests (
  actor_user_id uuid not null references auth.users (id) on delete restrict,
  report_id uuid not null references cosign_private.creator_safety_reports (id) on delete restrict,
  request_id uuid not null,
  expected_version integer not null check (expected_version > 0),
  next_state text not null check (next_state in ('reviewing', 'resolved')),
  result_state text not null check (result_state in ('reviewing', 'resolved')),
  result_version integer not null check (result_version > 0),
  created_at timestamptz not null default now(),
  primary key (actor_user_id, request_id)
);
create index creator_safety_report_review_requests_created_at_idx
  on cosign_private.creator_safety_report_review_requests (created_at);
alter table cosign_private.creator_safety_report_review_requests enable row level security;
revoke all on cosign_private.creator_safety_report_review_requests
  from public, anon, authenticated;

create function public.list_creator_safety_reports(
  p_state text default 'open',
  p_before_at timestamptz default null,
  p_before_id uuid default null,
  p_limit integer default 26
)
returns table (
  report_id uuid,
  reporter_handle text,
  target_handle text,
  category text,
  details text,
  state text,
  version integer,
  created_at timestamptz
)
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := cosign_private.require_staff_capability(
    'creator_safety_reports:review');
  v_row record;
  v_count integer := 0;
  v_page_id uuid := pg_catalog.gen_random_uuid();
begin
  if p_state is null or p_state not in ('open', 'reviewing', 'resolved', 'all')
      or p_limit is null or p_limit < 1 or p_limit > 26
      or (p_before_at is null) <> (p_before_id is null) then
    raise exception 'invalid_creator_safety_report_page' using errcode = '22023';
  end if;

  for v_row in
    select report.id, reporter.handle as reporter_handle,
      target.handle as target_handle, report.category, report.details,
      report.state, report.version, report.created_at
    from cosign_private.creator_safety_reports report
    left join public.profiles reporter on reporter.owner_user_id = report.reporter_user_id
      and reporter.kind = 'creator'
    left join public.profiles target on target.owner_user_id = report.target_user_id
      and target.kind = 'creator'
    where (p_state = 'all' or report.state = p_state)
      and (p_before_at is null
        or (report.created_at, report.id) < (p_before_at, p_before_id))
    order by report.created_at desc, report.id desc
    limit p_limit
  loop
    insert into public.audit_events (
      actor_user_id, action, subject_type, subject_id, details
    ) values (
      v_actor, 'creator_safety_report_viewed', 'creator_safety_report',
      v_row.id, pg_catalog.jsonb_build_object('purpose', 'staff_review')
    );
    report_id := v_row.id;
    reporter_handle := v_row.reporter_handle;
    target_handle := v_row.target_handle;
    category := v_row.category;
    details := v_row.details;
    state := v_row.state;
    version := v_row.version;
    created_at := v_row.created_at;
    v_count := v_count + 1;
    return next;
  end loop;

  insert into public.audit_events (
    actor_user_id, action, subject_type, subject_id, request_id, details
  ) values (
    v_actor, 'creator_safety_report_queue_read', 'creator_safety_report_queue',
    v_page_id, v_page_id,
    pg_catalog.jsonb_build_object('state_filter', p_state, 'result_count', v_count)
  );
end;
$$;
revoke all on function public.list_creator_safety_reports(text, timestamptz, uuid, integer)
  from public, anon, authenticated;
grant execute on function public.list_creator_safety_reports(text, timestamptz, uuid, integer)
  to authenticated;
comment on function public.list_creator_safety_reports(text, timestamptz, uuid, integer) is
  'Returns a capped private moderation queue to explicitly provisioned staff and audits every queue read.';

create function public.transition_creator_safety_report(
  p_report_id uuid,
  p_expected_version integer,
  p_next_state text,
  p_request_id uuid
)
returns table (state text, version integer)
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := cosign_private.require_staff_capability(
    'creator_safety_reports:review');
  v_report cosign_private.creator_safety_reports%rowtype;
  v_prior cosign_private.creator_safety_report_review_requests%rowtype;
  v_prior_state text;
begin
  if p_report_id is null or p_expected_version is null or p_expected_version < 1
      or p_request_id is null
      or p_next_state is null or p_next_state not in ('reviewing', 'resolved') then
    raise exception 'invalid_creator_safety_report_transition' using errcode = '22023';
  end if;

  select * into v_report
    from cosign_private.creator_safety_reports report
    where report.id = p_report_id
    for update;
  if not found then
    raise exception 'creator_safety_report_unavailable' using errcode = '42501';
  end if;

  select * into v_prior
    from cosign_private.creator_safety_report_review_requests request
    where request.actor_user_id = v_actor and request.request_id = p_request_id;
  if found then
    if v_prior.report_id <> p_report_id
        or v_prior.expected_version <> p_expected_version
        or v_prior.next_state <> p_next_state then
      raise exception 'creator_safety_report_request_reused' using errcode = '22023';
    end if;
    return query select v_prior.result_state, v_prior.result_version;
    return;
  end if;

  if v_report.version <> p_expected_version then
    raise exception 'creator_safety_report_changed' using errcode = '40001';
  end if;
  v_prior_state := v_report.state;
  if not (
      (v_report.state = 'open' and p_next_state in ('reviewing', 'resolved'))
      or (v_report.state = 'reviewing' and p_next_state = 'resolved')
    ) then
    raise exception 'creator_safety_report_transition_unavailable' using errcode = '22023';
  end if;

  update cosign_private.creator_safety_reports report
    set state = p_next_state, version = v_report.version + 1
    where report.id = p_report_id
    returning * into v_report;
  insert into cosign_private.creator_safety_report_review_requests (
    actor_user_id, report_id, request_id, expected_version, next_state,
    result_state, result_version
  ) values (
    v_actor, p_report_id, p_request_id, p_expected_version, p_next_state,
    v_report.state, v_report.version
  );
  insert into public.audit_events (
    actor_user_id, action, subject_type, subject_id, request_id, details
  ) values (
    v_actor, 'creator_safety_report_triaged', 'creator_safety_report',
    p_report_id, p_request_id,
    pg_catalog.jsonb_build_object(
      'prior_state', v_prior_state, 'state', v_report.state,
      'version', v_report.version
    )
  );
  return query select v_report.state, v_report.version;
end;
$$;
revoke all on function public.transition_creator_safety_report(uuid, integer, text, uuid)
  from public, anon, authenticated;
grant execute on function public.transition_creator_safety_report(uuid, integer, text, uuid)
  to authenticated;
comment on function public.transition_creator_safety_report(uuid, integer, text, uuid) is
  'Changes only the triage state of a private Creator report, with a staff capability, optimistic version, exact retry, and audit event.';
