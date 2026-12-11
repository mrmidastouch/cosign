-- Partner identities can see only the Brand and campaign summaries explicitly
-- assigned to them. This migration contains no access to private briefs,
-- applicant data, messages, contracts, payment records, or wallet balances.

begin;

create table cosign_private.partner_accounts (
  user_id uuid primary key references auth.users(id) on delete cascade,
  granted_by_user_id uuid references auth.users(id) on delete set null,
  granted_at timestamptz not null default pg_catalog.clock_timestamp(),
  revoked_at timestamptz,
  revoked_by_user_id uuid references auth.users(id) on delete set null,
  check ((revoked_at is null) = (revoked_by_user_id is null))
);
alter table cosign_private.partner_accounts enable row level security;
revoke all on cosign_private.partner_accounts from public, anon, authenticated, service_role;

create table cosign_private.partner_brand_assignments (
  id uuid primary key default pg_catalog.gen_random_uuid(),
  partner_user_id uuid not null references cosign_private.partner_accounts(user_id) on delete cascade,
  brand_workspace_id uuid not null references public.brand_workspaces(id) on delete cascade,
  relationship_kind text not null check (relationship_kind in ('assigned', 'referred')),
  assigned_by_user_id uuid references auth.users(id) on delete set null,
  assigned_at timestamptz not null default pg_catalog.clock_timestamp(),
  revoked_at timestamptz,
  revoked_by_user_id uuid references auth.users(id) on delete set null,
  check ((revoked_at is null) = (revoked_by_user_id is null))
);
create unique index partner_brand_assignments_active_key
  on cosign_private.partner_brand_assignments(partner_user_id, brand_workspace_id)
  where revoked_at is null;
create index partner_brand_assignments_brand_idx
  on cosign_private.partner_brand_assignments(brand_workspace_id, partner_user_id)
  where revoked_at is null;
alter table cosign_private.partner_brand_assignments enable row level security;
revoke all on cosign_private.partner_brand_assignments from public, anon, authenticated, service_role;

create table cosign_private.partner_access_requests (
  actor_user_id uuid not null references auth.users(id) on delete cascade,
  request_id uuid not null,
  subject_user_id uuid not null references auth.users(id) on delete cascade,
  active boolean not null,
  created_at timestamptz not null default pg_catalog.clock_timestamp(),
  primary key (actor_user_id, request_id)
);
alter table cosign_private.partner_access_requests enable row level security;
revoke all on cosign_private.partner_access_requests from public, anon, authenticated, service_role;

create table cosign_private.partner_assignment_requests (
  actor_user_id uuid not null references auth.users(id) on delete cascade,
  request_id uuid not null,
  partner_user_id uuid not null references auth.users(id) on delete cascade,
  brand_workspace_id uuid not null references public.brand_workspaces(id) on delete cascade,
  relationship_kind text not null check (relationship_kind in ('assigned', 'referred')),
  active boolean not null,
  assignment_id uuid references cosign_private.partner_brand_assignments(id) on delete set null,
  created_at timestamptz not null default pg_catalog.clock_timestamp(),
  primary key (actor_user_id, request_id)
);
alter table cosign_private.partner_assignment_requests enable row level security;
revoke all on cosign_private.partner_assignment_requests from public, anon, authenticated, service_role;

-- Partner identity is mutually exclusive with the established Creator, Brand,
-- and Staff identities. Use the same advisory key as the signup RPCs and Staff
-- provisioning so the check remains safe under concurrent role changes.
create function cosign_private.guard_partner_role_collision()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  v_user_id uuid;
  v_grant_partner boolean;
begin
  if tg_table_name = 'profiles' then
    v_user_id := new.owner_user_id;
  elsif tg_table_name = 'brand_workspaces' then
    v_user_id := new.created_by_user_id;
  else
    v_user_id := new.user_id;
  end if;

  if tg_table_name = 'partner_accounts' then
    if tg_op = 'UPDATE' and old.user_id <> new.user_id then
      raise exception 'partner_account_identity_immutable' using errcode = '22023';
    end if;
    v_grant_partner := new.revoked_at is null;
  else
    v_grant_partner := false;
  end if;

  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended('cosign:signup-role:' || v_user_id::text, 0)
  );

  if v_grant_partner then
    if exists (select 1 from public.profiles profile
        where profile.owner_user_id = v_user_id)
        or exists (select 1 from public.brand_memberships membership
        where membership.user_id = v_user_id)
        or exists (select 1 from public.brand_workspaces workspace
        where workspace.created_by_user_id = v_user_id)
        or exists (select 1 from cosign_private.staff_accounts staff
        where staff.user_id = v_user_id and staff.revoked_at is null) then
      raise exception 'account_role_conflict' using errcode = 'P0001';
    end if;
  elsif tg_table_name <> 'partner_accounts'
      and exists (select 1 from cosign_private.partner_accounts partner
        where partner.user_id = v_user_id and partner.revoked_at is null) then
    raise exception 'account_role_conflict' using errcode = 'P0001';
  end if;
  return new;
end;
$$;
revoke all on function cosign_private.guard_partner_role_collision()
  from public, anon, authenticated, service_role;

create trigger partner_accounts_role_guard
  before insert or update on cosign_private.partner_accounts
  for each row execute function cosign_private.guard_partner_role_collision();
create trigger profiles_partner_role_guard
  before insert or update on public.profiles
  for each row execute function cosign_private.guard_partner_role_collision();
create trigger creator_accounts_partner_role_guard
  before insert or update on public.creator_accounts
  for each row execute function cosign_private.guard_partner_role_collision();
create trigger brand_workspaces_partner_role_guard
  before insert or update on public.brand_workspaces
  for each row execute function cosign_private.guard_partner_role_collision();
create trigger brand_memberships_partner_role_guard
  before insert or update on public.brand_memberships
  for each row execute function cosign_private.guard_partner_role_collision();
create trigger staff_accounts_partner_role_guard
  before insert or update on cosign_private.staff_accounts
  for each row execute function cosign_private.guard_partner_role_collision();

create function cosign_private.require_partner_manager()
returns uuid language plpgsql stable security definer set search_path = '' as $$
declare
  v_actor uuid := auth.uid();
begin
  if v_actor is null
      or coalesce(auth.jwt() ->> 'aal', 'aal1') <> 'aal2'
      or not exists (
        select 1 from cosign_private.staff_accounts staff
        join cosign_private.staff_capabilities capability
          on capability.user_id = staff.user_id
          and capability.capability = 'staff_access:manage'
        where staff.user_id = v_actor and staff.revoked_at is null
      ) then
    raise exception 'partner_access_manager_required' using errcode = '42501';
  end if;
  return v_actor;
end;
$$;
revoke all on function cosign_private.require_partner_manager()
  from public, anon, authenticated, service_role;

create function public.has_current_partner_account()
returns boolean language sql stable security definer set search_path = '' as $$
  select auth.uid() is not null and exists (
    select 1 from cosign_private.partner_accounts partner
    where partner.user_id = auth.uid() and partner.revoked_at is null
  ) and not exists (
    select 1 from public.profiles profile where profile.owner_user_id = auth.uid()
  ) and not exists (
    select 1 from public.brand_memberships membership
    where membership.user_id = auth.uid()
  ) and not exists (
    select 1 from public.brand_workspaces workspace
    where workspace.created_by_user_id = auth.uid()
  ) and not exists (
    select 1 from cosign_private.staff_accounts staff
    where staff.user_id = auth.uid() and staff.revoked_at is null
  );
$$;
revoke all on function public.has_current_partner_account()
  from public, anon, service_role;
grant execute on function public.has_current_partner_account() to authenticated;

create function public.find_confirmed_account_for_partner_access(p_email text)
returns table (user_id uuid, email text)
language plpgsql stable security definer set search_path = '' as $$
begin
  perform cosign_private.require_partner_manager();
  if p_email is null or pg_catalog.char_length(pg_catalog.btrim(p_email)) not between 3 and 320 then
    raise exception 'invalid_partner_account_lookup' using errcode = '22023';
  end if;
  return query
  select account.id, account.email::text
  from auth.users account
  where account.email_confirmed_at is not null
    and pg_catalog.lower(account.email) = pg_catalog.lower(pg_catalog.btrim(p_email))
    and not exists (
      select 1 from public.profiles profile where profile.owner_user_id = account.id
    )
    and not exists (
      select 1 from public.brand_memberships membership
      where membership.user_id = account.id
    )
    and not exists (
      select 1 from public.brand_workspaces workspace
      where workspace.created_by_user_id = account.id
    )
    and not exists (
      select 1 from cosign_private.staff_accounts staff
      where staff.user_id = account.id and staff.revoked_at is null
    )
    and not exists (
      select 1 from cosign_private.partner_accounts partner
      where partner.user_id = account.id and partner.revoked_at is null
    )
  limit 1;
end;
$$;
revoke all on function public.find_confirmed_account_for_partner_access(text)
  from public, anon, authenticated;
grant execute on function public.find_confirmed_account_for_partner_access(text)
  to authenticated;

create function public.list_cosign_partner_access()
returns table (
  user_id uuid,
  email text,
  active boolean,
  granted_at timestamptz,
  revoked_at timestamptz,
  assigned_brand_count integer
)
language plpgsql stable security definer set search_path = '' as $$
begin
  perform cosign_private.require_partner_manager();
  return query
  select partner.user_id, account.email::text, partner.revoked_at is null,
    partner.granted_at, partner.revoked_at,
    (select pg_catalog.count(*)::integer
      from cosign_private.partner_brand_assignments assignment
      where assignment.partner_user_id = partner.user_id and assignment.revoked_at is null)
  from cosign_private.partner_accounts partner
  join auth.users account on account.id = partner.user_id
  order by partner.granted_at desc, partner.user_id;
end;
$$;
revoke all on function public.list_cosign_partner_access()
  from public, anon, authenticated;
grant execute on function public.list_cosign_partner_access() to authenticated;

create function public.set_cosign_partner_access(
  p_subject_user_id uuid,
  p_active boolean,
  p_request_id uuid
)
returns table (user_id uuid, active boolean)
language plpgsql security definer set search_path = '' as $$
declare
  v_actor uuid := cosign_private.require_partner_manager();
  v_prior cosign_private.partner_access_requests%rowtype;
begin
  if p_subject_user_id is null or p_active is null or p_request_id is null then
    raise exception 'invalid_partner_access' using errcode = '22023';
  end if;
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(v_actor::text || p_request_id::text, 0));
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended('cosign:signup-role:' || p_subject_user_id::text, 0));
  select * into v_prior from cosign_private.partner_access_requests request
    where request.actor_user_id = v_actor and request.request_id = p_request_id;
  if found then
    if v_prior.subject_user_id <> p_subject_user_id or v_prior.active <> p_active then
      raise exception 'partner_access_request_reused' using errcode = '22023';
    end if;
    return query select p_subject_user_id, p_active;
    return;
  end if;

  if p_active and not exists (
    select 1 from auth.users account where account.id = p_subject_user_id
      and account.email_confirmed_at is not null
  ) then
    raise exception 'partner_account_unavailable' using errcode = '42501';
  end if;
  if p_active and (
    exists (select 1 from public.profiles profile where profile.owner_user_id = p_subject_user_id)
    or exists (select 1 from public.brand_memberships membership
      where membership.user_id = p_subject_user_id)
    or exists (select 1 from public.brand_workspaces workspace
      where workspace.created_by_user_id = p_subject_user_id)
    or exists (select 1 from cosign_private.staff_accounts staff
      where staff.user_id = p_subject_user_id and staff.revoked_at is null)
  ) then
    raise exception 'partner_account_role_conflict' using errcode = '42501';
  end if;

  if p_active then
    insert into cosign_private.partner_accounts as existing_partner
      (user_id, granted_by_user_id, granted_at, revoked_at, revoked_by_user_id)
    values (p_subject_user_id, v_actor, pg_catalog.clock_timestamp(), null, null)
    on conflict on constraint partner_accounts_pkey do update set
      granted_by_user_id = case when existing_partner.revoked_at is not null
        then excluded.granted_by_user_id else existing_partner.granted_by_user_id end,
      granted_at = case when existing_partner.revoked_at is not null
        then excluded.granted_at else existing_partner.granted_at end,
      revoked_at = null, revoked_by_user_id = null;
  else
    update cosign_private.partner_accounts partner set
      revoked_at = pg_catalog.clock_timestamp(), revoked_by_user_id = v_actor
    where partner.user_id = p_subject_user_id and partner.revoked_at is null;
    update cosign_private.partner_brand_assignments assignment set
      revoked_at = pg_catalog.clock_timestamp(), revoked_by_user_id = v_actor
    where assignment.partner_user_id = p_subject_user_id and assignment.revoked_at is null;
  end if;

  insert into cosign_private.partner_access_requests(actor_user_id, request_id, subject_user_id, active)
  values (v_actor, p_request_id, p_subject_user_id, p_active);
  insert into public.audit_events(actor_user_id, action, subject_type, subject_id, request_id, details)
  values (v_actor,
    case when p_active then 'cosign_partner_access_granted' else 'cosign_partner_access_revoked' end,
    'cosign_partner_account', p_subject_user_id, p_request_id, '{}'::jsonb);
  return query select p_subject_user_id, p_active;
end;
$$;
revoke all on function public.set_cosign_partner_access(uuid, boolean, uuid)
  from public, anon, authenticated;
grant execute on function public.set_cosign_partner_access(uuid, boolean, uuid)
  to authenticated;

create function public.list_partner_assignable_brand_workspaces()
returns table (workspace_id uuid, display_name text)
language plpgsql stable security definer set search_path = '' as $$
begin
  perform cosign_private.require_partner_manager();
  return query
  select workspace.id, profile.display_name
  from public.brand_workspaces workspace
  join public.profiles profile on profile.id = workspace.profile_id
    and profile.kind = 'brand'::public.cosign_profile_kind
  order by profile.display_name, workspace.id;
end;
$$;
revoke all on function public.list_partner_assignable_brand_workspaces()
  from public, anon, authenticated;
grant execute on function public.list_partner_assignable_brand_workspaces()
  to authenticated;

create function public.list_cosign_partner_brand_assignments(p_partner_user_id uuid)
returns table (
  assignment_id uuid,
  workspace_id uuid,
  brand_name text,
  relationship_kind text,
  active boolean
)
language plpgsql stable security definer set search_path = '' as $$
begin
  perform cosign_private.require_partner_manager();
  if p_partner_user_id is null then
    raise exception 'partner_account_unavailable' using errcode = '22023';
  end if;
  return query
  select assignment.id, workspace.id, profile.display_name,
    assignment.relationship_kind, assignment.revoked_at is null
  from cosign_private.partner_brand_assignments assignment
  join public.brand_workspaces workspace on workspace.id = assignment.brand_workspace_id
  join public.profiles profile on profile.id = workspace.profile_id
    and profile.kind = 'brand'::public.cosign_profile_kind
  where assignment.partner_user_id = p_partner_user_id
  order by assignment.revoked_at is null desc, profile.display_name, assignment.assigned_at desc;
end;
$$;
revoke all on function public.list_cosign_partner_brand_assignments(uuid)
  from public, anon, authenticated;
grant execute on function public.list_cosign_partner_brand_assignments(uuid)
  to authenticated;

create function public.set_cosign_partner_brand_assignment(
  p_partner_user_id uuid,
  p_workspace_id uuid,
  p_relationship_kind text,
  p_active boolean,
  p_request_id uuid
)
returns table (assignment_id uuid, active boolean)
language plpgsql security definer set search_path = '' as $$
declare
  v_actor uuid := cosign_private.require_partner_manager();
  v_prior cosign_private.partner_assignment_requests%rowtype;
  v_assignment_id uuid;
begin
  if p_partner_user_id is null or p_workspace_id is null or p_request_id is null
      or p_active is null or p_relationship_kind is null
      or p_relationship_kind not in ('assigned', 'referred') then
    raise exception 'invalid_partner_assignment' using errcode = '22023';
  end if;
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(v_actor::text || p_request_id::text, 0));
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended('cosign:signup-role:' || p_partner_user_id::text, 0));
  select * into v_prior from cosign_private.partner_assignment_requests request
    where request.actor_user_id = v_actor and request.request_id = p_request_id;
  if found then
    if v_prior.partner_user_id <> p_partner_user_id
        or v_prior.brand_workspace_id <> p_workspace_id
        or v_prior.relationship_kind <> p_relationship_kind
        or v_prior.active <> p_active then
      raise exception 'partner_assignment_request_reused' using errcode = '22023';
    end if;
    return query select v_prior.assignment_id, p_active;
    return;
  end if;
  if not exists (select 1 from cosign_private.partner_accounts partner
      where partner.user_id = p_partner_user_id and partner.revoked_at is null)
      or not exists (select 1 from public.brand_workspaces workspace
      where workspace.id = p_workspace_id) then
    raise exception 'partner_assignment_unavailable' using errcode = '42501';
  end if;

  if p_active then
    insert into cosign_private.partner_brand_assignments as existing_assignment(
      partner_user_id, brand_workspace_id, relationship_kind, assigned_by_user_id,
      assigned_at, revoked_at, revoked_by_user_id
    ) values (
      p_partner_user_id, p_workspace_id, p_relationship_kind, v_actor,
      pg_catalog.clock_timestamp(), null, null
    ) on conflict (partner_user_id, brand_workspace_id) where revoked_at is null
      do update set relationship_kind = excluded.relationship_kind
      returning id into v_assignment_id;
  else
    update cosign_private.partner_brand_assignments assignment set
      revoked_at = pg_catalog.clock_timestamp(), revoked_by_user_id = v_actor
    where assignment.partner_user_id = p_partner_user_id
      and assignment.brand_workspace_id = p_workspace_id
      and assignment.revoked_at is null
    returning assignment.id into v_assignment_id;
  end if;
  insert into cosign_private.partner_assignment_requests(
    actor_user_id, request_id, partner_user_id, brand_workspace_id,
    relationship_kind, active, assignment_id
  ) values (
    v_actor, p_request_id, p_partner_user_id, p_workspace_id,
    p_relationship_kind, p_active, v_assignment_id
  );
  if v_assignment_id is not null then
    insert into public.audit_events(actor_user_id, action, subject_type, subject_id, request_id, details)
    values (v_actor,
      case when p_active then 'cosign_partner_brand_assigned' else 'cosign_partner_brand_assignment_revoked' end,
      'cosign_partner_brand_assignment', v_assignment_id, p_request_id,
      pg_catalog.jsonb_build_object(
        'partner_user_id', p_partner_user_id,
        'brand_workspace_id', p_workspace_id,
        'relationship_kind', p_relationship_kind
      ));
  end if;
  return query select v_assignment_id, p_active;
end;
$$;
revoke all on function public.set_cosign_partner_brand_assignment(uuid, uuid, text, boolean, uuid)
  from public, anon, authenticated;
grant execute on function public.set_cosign_partner_brand_assignment(uuid, uuid, text, boolean, uuid)
  to authenticated;

create function public.get_my_partner_summary()
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_actor uuid := auth.uid();
  v_brands jsonb;
  v_campaigns jsonb;
begin
  if v_actor is null or not public.has_current_partner_account() then
    raise exception 'partner_account_unavailable' using errcode = '42501';
  end if;
  select coalesce(pg_catalog.jsonb_agg(
    pg_catalog.jsonb_build_object(
      'workspace_id', workspace.id,
      'brand_name', profile.display_name,
      'relationship_kind', assignment.relationship_kind
    ) order by profile.display_name, workspace.id
  ), '[]'::jsonb) into v_brands
  from cosign_private.partner_brand_assignments assignment
  join public.brand_workspaces workspace on workspace.id = assignment.brand_workspace_id
  join public.profiles profile on profile.id = workspace.profile_id
    and profile.kind = 'brand'::public.cosign_profile_kind
  where assignment.partner_user_id = v_actor
    and assignment.revoked_at is null;

  select coalesce(pg_catalog.jsonb_agg(
    pg_catalog.jsonb_build_object(
      'campaign_id', campaign.id,
      'workspace_id', workspace.id,
      'brand_name', profile.display_name,
      'campaign_title', coalesce(nullif(pg_catalog.btrim(version.title), ''), 'Untitled campaign'),
      'campaign_kind', campaign.kind,
      'campaign_state', campaign.state,
      'visibility', campaign.visibility,
      'created_at', campaign.created_at,
      'published_at', campaign.published_at
    ) order by campaign.updated_at desc, campaign.id
  ), '[]'::jsonb) into v_campaigns
  from cosign_private.partner_brand_assignments assignment
  join public.brand_workspaces workspace on workspace.id = assignment.brand_workspace_id
  join public.profiles profile on profile.id = workspace.profile_id
    and profile.kind = 'brand'::public.cosign_profile_kind
  join public.campaigns campaign on campaign.brand_workspace_id = workspace.id
  left join public.campaign_versions version
    on version.campaign_id = campaign.id and version.version = campaign.latest_version
  where assignment.partner_user_id = v_actor and assignment.revoked_at is null;

  insert into public.audit_events(actor_user_id, action, subject_type, subject_id, details)
  values (v_actor, 'cosign_partner_summary_read', 'cosign_partner_account', v_actor,
    pg_catalog.jsonb_build_object(
      'brand_count', pg_catalog.jsonb_array_length(v_brands),
      'campaign_count', pg_catalog.jsonb_array_length(v_campaigns)
    ));
  return pg_catalog.jsonb_build_object('brands', v_brands, 'campaigns', v_campaigns);
end;
$$;
revoke all on function public.get_my_partner_summary()
  from public, anon, service_role;
grant execute on function public.get_my_partner_summary() to authenticated;

comment on function public.get_my_partner_summary() is
  'Returns only the active Partner account’s assigned Brand names and campaign title/type/state/date summaries. It never returns briefs, applicants, private records, messages, contracts, compensation, or payments.';

commit;
