-- Let explicitly authorized staff find a profile using its public name or
-- handle. Never return auth email, contact details, owner IDs, or messages.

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
    'audit_trail:read',
    'account_lookup:read'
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
      or p_capabilities is null or pg_catalog.cardinality(p_capabilities) > 8
      or exists (select 1 from pg_catalog.unnest(p_capabilities) item
        where item is null or item not in (
          'creator_safety_reports:review', 'support_tickets:review',
          'product_analytics:read', 'account_deletion:review',
          'referral_program:review', 'staff_access:manage',
          'audit_trail:read', 'account_lookup:read'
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

create function public.search_staff_account_profiles(
  p_query text,
  p_kind text default null,
  p_after_name text default null,
  p_after_id uuid default null,
  p_limit integer default 21
)
returns table (
  profile_id uuid,
  kind text,
  handle text,
  display_name text,
  published boolean,
  created_at timestamptz
)
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := cosign_private.require_staff_capability('account_lookup:read');
  v_query text := pg_catalog.btrim(p_query);
  v_profile_ids uuid[];
  v_search_id uuid := pg_catalog.gen_random_uuid();
  v_request_id uuid := pg_catalog.gen_random_uuid();
begin
  if v_query is null or pg_catalog.char_length(v_query) < 3
      or pg_catalog.char_length(v_query) > 80
      or (p_kind is not null and p_kind not in ('creator', 'brand'))
      or (p_after_name is null) <> (p_after_id is null)
      or (p_after_name is not null and (
        pg_catalog.char_length(p_after_name) < 1
        or pg_catalog.char_length(p_after_name) > 120
      ))
      or p_limit is null or p_limit < 1 or p_limit > 21 then
    raise exception 'invalid_staff_account_search' using errcode = '22023';
  end if;

  select coalesce(pg_catalog.array_agg(matches.id), array[]::uuid[])
    into v_profile_ids
  from (
    select profile.id
    from public.profiles profile
    where (p_kind is null or profile.kind::text = p_kind)
      and (
        pg_catalog.strpos(pg_catalog.lower(profile.handle), pg_catalog.lower(v_query)) > 0
        or pg_catalog.strpos(pg_catalog.lower(profile.display_name), pg_catalog.lower(v_query)) > 0
      )
      and (p_after_name is null or
        (pg_catalog.lower(profile.display_name), profile.id) >
        (pg_catalog.lower(p_after_name), p_after_id))
    order by pg_catalog.lower(profile.display_name), profile.id
    limit p_limit
  ) matches;

  insert into public.audit_events (
    actor_user_id, action, subject_type, subject_id, request_id, details
  ) values (
    v_actor, 'staff_account_lookup', 'staff_account_lookup', v_search_id, v_request_id,
    pg_catalog.jsonb_build_object(
      'query_length', pg_catalog.char_length(v_query),
      'kind_filter', p_kind,
      'result_count', pg_catalog.cardinality(v_profile_ids),
      'result_profile_ids', pg_catalog.to_jsonb(v_profile_ids)
    )
  );

  return query
    select profile.id, profile.kind::text, profile.handle, profile.display_name,
      profile.published_at is not null, profile.created_at
    from public.profiles profile
    where profile.id = any(v_profile_ids)
    order by pg_catalog.lower(profile.display_name), profile.id;
end;
$$;
revoke all on function public.search_staff_account_profiles(text, text, text, uuid, integer)
  from public, anon, authenticated;
grant execute on function public.search_staff_account_profiles(text, text, text, uuid, integer)
  to authenticated;
comment on function public.search_staff_account_profiles(text, text, text, uuid, integer) is
  'AAL2 account_lookup:read only. Searches profile display names and handles with a three-character minimum, returns a bounded page with no contact or owner data, and records a redacted search audit event.';
