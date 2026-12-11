-- Server-owned, default-off Persona inquiry intake for Brand business checks.
-- Only opaque workspace/inquiry references are stored in Cosign; inquiry
-- documents and business identity fields stay with the provider.

begin;

create table cosign_private.brand_business_verification_attempts (
  id uuid primary key default pg_catalog.gen_random_uuid(),
  workspace_id uuid not null
    references public.brand_workspaces(id) on delete cascade,
  request_id uuid not null,
  provider_code text not null default 'persona' check (provider_code = 'persona'),
  provider_reference text,
  status text not null default 'creating' check (
    status in ('creating', 'pending', 'action_required', 'under_review',
      'verified', 'rejected', 'superseded')
  ),
  provider_occurred_at timestamptz,
  created_at timestamptz not null default pg_catalog.clock_timestamp(),
  updated_at timestamptz not null default pg_catalog.clock_timestamp(),
  unique (workspace_id, request_id),
  unique (provider_code, provider_reference),
  check (provider_reference is null or (
    provider_reference = pg_catalog.btrim(provider_reference)
    and provider_reference ~ '^inq_[A-Za-z0-9]+$'
  )),
  check ((status = 'creating') = (provider_reference is null)),
  check ((status = 'creating') = (provider_occurred_at is null))
);
alter table cosign_private.brand_business_verification_attempts enable row level security;
revoke all on cosign_private.brand_business_verification_attempts
  from public, anon, authenticated, service_role;
create unique index brand_business_verification_one_active_attempt_idx
  on cosign_private.brand_business_verification_attempts (workspace_id)
  where status in ('creating', 'pending', 'under_review');
create index brand_business_verification_attempt_reference_idx
  on cosign_private.brand_business_verification_attempts (provider_code, provider_reference)
  where provider_reference is not null;

create function public.reserve_brand_business_verification_attempt(
  p_workspace_id uuid,
  p_actor_user_id uuid,
  p_request_id uuid
)
returns table (
  attempt_id uuid,
  request_id uuid,
  provider_reference text,
  attempt_status text
)
language plpgsql security definer set search_path = '' as $$
declare
  v_attempt cosign_private.brand_business_verification_attempts%rowtype;
begin
  if auth.role() <> 'service_role' then
    raise exception 'service_role_required' using errcode = '42501';
  end if;
  if p_workspace_id is null or p_actor_user_id is null or p_request_id is null then
    raise exception 'invalid_brand_business_verification_attempt'
      using errcode = '22023';
  end if;
  if not exists (
    select 1 from public.brand_memberships membership
    where membership.workspace_id = p_workspace_id
      and membership.user_id = p_actor_user_id
      and membership.role = 'owner'
      and membership.revoked_at is null
  ) then
    raise exception 'brand_workspace_owner_required' using errcode = '42501';
  end if;

  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(p_workspace_id::text, 0)
  );

  select attempt.* into v_attempt
  from cosign_private.brand_business_verification_attempts attempt
  where attempt.workspace_id = p_workspace_id
    and attempt.request_id = p_request_id
  for update;
  if found then
    return query select v_attempt.id, v_attempt.request_id,
      v_attempt.provider_reference, v_attempt.status;
    return;
  end if;

  if exists (
    select 1 from cosign_private.brand_business_verifications verification
    where verification.workspace_id = p_workspace_id
      and verification.status = 'verified'
  ) then
    return query select null::uuid, p_request_id, null::text, 'verified'::text;
    return;
  end if;

  select attempt.* into v_attempt
  from cosign_private.brand_business_verification_attempts attempt
  where attempt.workspace_id = p_workspace_id
    and attempt.status in ('creating', 'pending', 'under_review')
  order by attempt.created_at desc
  limit 1
  for update;

  if found then
    return query select v_attempt.id, v_attempt.request_id,
      v_attempt.provider_reference, v_attempt.status;
    return;
  end if;

  update cosign_private.brand_business_verification_attempts attempt
    set status = 'superseded', updated_at = pg_catalog.clock_timestamp()
  where attempt.workspace_id = p_workspace_id
    and attempt.status in ('action_required', 'rejected');

  insert into cosign_private.brand_business_verification_attempts (
    workspace_id, request_id
  ) values (p_workspace_id, p_request_id)
  returning * into v_attempt;

  return query select v_attempt.id, v_attempt.request_id,
    v_attempt.provider_reference, v_attempt.status;
end;
$$;
revoke all on function public.reserve_brand_business_verification_attempt(uuid, uuid, uuid)
  from public, anon, authenticated;
grant execute on function public.reserve_brand_business_verification_attempt(uuid, uuid, uuid)
  to service_role;

create function public.bind_brand_business_verification_attempt(
  p_attempt_id uuid,
  p_actor_user_id uuid,
  p_provider_reference text,
  p_provider_created_at timestamptz
)
returns boolean
language plpgsql security definer set search_path = '' as $$
declare
  v_workspace_id uuid;
begin
  if auth.role() <> 'service_role' then
    raise exception 'service_role_required' using errcode = '42501';
  end if;
  if p_attempt_id is null or p_actor_user_id is null
      or p_provider_reference is null
      or p_provider_reference !~ '^inq_[A-Za-z0-9]+$'
      or p_provider_created_at is null then
    raise exception 'invalid_brand_business_verification_attempt'
      using errcode = '22023';
  end if;

  select attempt.workspace_id into v_workspace_id
  from cosign_private.brand_business_verification_attempts attempt
  where attempt.id = p_attempt_id and attempt.status = 'creating'
  for update;
  if not found then
    return exists (
      select 1 from cosign_private.brand_business_verification_attempts attempt
      where attempt.id = p_attempt_id
        and attempt.provider_reference = p_provider_reference
    );
  end if;
  if not exists (
    select 1 from public.brand_memberships membership
    where membership.workspace_id = v_workspace_id
      and membership.user_id = p_actor_user_id
      and membership.role = 'owner'
      and membership.revoked_at is null
  ) then
    raise exception 'brand_workspace_owner_required' using errcode = '42501';
  end if;

  update cosign_private.brand_business_verification_attempts attempt
    set provider_reference = p_provider_reference,
        provider_occurred_at = p_provider_created_at,
        status = 'pending',
        updated_at = pg_catalog.clock_timestamp()
  where attempt.id = p_attempt_id and attempt.status = 'creating';
  return found;
end;
$$;
revoke all on function public.bind_brand_business_verification_attempt(uuid, uuid, text, timestamptz)
  from public, anon, authenticated;
grant execute on function public.bind_brand_business_verification_attempt(uuid, uuid, text, timestamptz)
  to service_role;

create function public.record_persona_brand_business_verification_event(
  p_provider_event_id text,
  p_workspace_id uuid,
  p_provider_reference text,
  p_status text,
  p_provider_occurred_at timestamptz,
  p_payload_sha256 text
)
returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_attempt cosign_private.brand_business_verification_attempts%rowtype;
  v_event_exists boolean;
begin
  if auth.role() <> 'service_role' then
    raise exception 'service_role_required' using errcode = '42501';
  end if;
  if p_provider_event_id is null or p_workspace_id is null
      or p_provider_reference is null or p_status is null or p_status not in (
        'action_required', 'under_review', 'verified', 'rejected'
      ) or p_provider_occurred_at is null
      or p_payload_sha256 is null
      or p_payload_sha256 !~ '^[0-9a-f]{64}$' then
    raise exception 'invalid_persona_brand_verification_event'
      using errcode = '22023';
  end if;

  select attempt.* into v_attempt
  from cosign_private.brand_business_verification_attempts attempt
  where attempt.workspace_id = p_workspace_id
    and attempt.provider_code = 'persona'
    and attempt.provider_reference = p_provider_reference
  for update;
  if not found then
    raise exception 'brand_business_verification_attempt_not_found'
      using errcode = 'P0002';
  end if;

  select exists (
    select 1 from cosign_private.brand_business_verification_events event
    where event.provider_code = 'persona'
      and event.provider_event_id = p_provider_event_id
      and event.workspace_id = p_workspace_id
      and event.provider_reference = p_provider_reference
  ) into v_event_exists;
  if v_attempt.status = 'superseded'
      or (v_attempt.status not in ('creating', 'pending', 'under_review')
        and not v_event_exists) then
    raise exception 'brand_business_verification_attempt_not_active'
      using errcode = '55000';
  end if;

  perform public.record_brand_business_verification_provider_result(
    'persona', p_provider_event_id, p_workspace_id, p_provider_reference,
    p_status, p_provider_occurred_at, p_payload_sha256
  );

  update cosign_private.brand_business_verification_attempts attempt
    set status = p_status,
        provider_occurred_at = p_provider_occurred_at,
        updated_at = pg_catalog.clock_timestamp()
  where attempt.id = v_attempt.id
    and p_provider_occurred_at >= attempt.provider_occurred_at;
end;
$$;
revoke all on function public.record_persona_brand_business_verification_event(
  text, uuid, text, text, timestamptz, text
) from public, anon, authenticated;
grant execute on function public.record_persona_brand_business_verification_event(
  text, uuid, text, text, timestamptz, text
) to service_role;

drop function public.get_my_brand_business_verification_status(uuid);
create function public.get_my_brand_business_verification_status(p_workspace_id uuid)
returns table(status text, provider_code text, updated_at timestamptz, can_start boolean)
language plpgsql stable security definer set search_path = '' as $$
declare
  v_actor uuid := auth.uid();
  v_role text;
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  select membership.role into v_role
  from public.brand_memberships membership
  where membership.workspace_id = p_workspace_id
    and membership.user_id = v_actor
    and membership.revoked_at is null;
  if p_workspace_id is null or not found then
    raise exception 'brand_business_verification_unavailable'
      using errcode = '42501';
  end if;

  return query
  select case
      when attempt.updated_at is not null
          and (verification.updated_at is null
            or attempt.updated_at >= verification.updated_at)
        then case when attempt.status = 'creating' then 'pending' else attempt.status end
      else coalesce(verification.status, 'not_started')
    end,
    case
      when attempt.updated_at is not null
          and (verification.updated_at is null
            or attempt.updated_at >= verification.updated_at)
        then attempt.provider_code
      else verification.provider_code
    end,
    case
      when verification.updated_at is null then attempt.updated_at
      when attempt.updated_at is null then verification.updated_at
      when attempt.updated_at >= verification.updated_at then attempt.updated_at
      else verification.updated_at
    end,
    v_role = 'owner' and (
      case
        when attempt.updated_at is not null
            and (verification.updated_at is null
              or attempt.updated_at >= verification.updated_at)
          then case when attempt.status = 'creating' then 'pending' else attempt.status end
        else coalesce(verification.status, 'not_started')
      end
    ) in ('not_started', 'pending', 'action_required', 'rejected')
  from (select p_workspace_id as workspace_id) requested
  left join cosign_private.brand_business_verifications verification
    on verification.workspace_id = requested.workspace_id
  left join lateral (
    select current_attempt.provider_code, current_attempt.status,
      current_attempt.updated_at
    from cosign_private.brand_business_verification_attempts current_attempt
    where current_attempt.workspace_id = requested.workspace_id
      and current_attempt.status in (
        'creating', 'pending', 'action_required', 'under_review', 'rejected'
      )
    order by current_attempt.updated_at desc, current_attempt.created_at desc
    limit 1
  ) attempt on true;
end;
$$;
revoke all on function public.get_my_brand_business_verification_status(uuid)
  from public, anon, service_role;
grant execute on function public.get_my_brand_business_verification_status(uuid)
  to authenticated;

comment on table cosign_private.brand_business_verification_attempts is
  'Provider inquiry state only. Never store business identity fields, tax values, document references, or raw inquiry payloads.';
comment on function public.reserve_brand_business_verification_attempt(uuid, uuid, uuid) is
  'Service-only owner-checked reservation for an idempotent sandbox provider inquiry.';
comment on function public.record_persona_brand_business_verification_event(
  text, uuid, text, text, timestamptz, text
) is 'Accepts only signed-adapter events bound to a current workspace inquiry.';

commit;
