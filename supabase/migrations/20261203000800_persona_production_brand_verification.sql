-- Production verification evidence is isolated from Sandbox and can only
-- unlock Live checkout through the exact signed event for the active attempt.
begin;

create table cosign_private.brand_business_verification_live_policy (
  singleton boolean primary key default true check (singleton),
  intake_enabled boolean not null default false
);

create table cosign_private.brand_business_verification_live_attempts (
  id uuid primary key default pg_catalog.gen_random_uuid(),
  workspace_id uuid not null references public.brand_workspaces(id) on delete cascade,
  request_id uuid not null,
  template_id text not null check (template_id ~ '^itmpl_[A-Za-z0-9]{1,120}$'),
  provider_reference text unique check (provider_reference ~ '^inq_[A-Za-z0-9]{1,120}$'),
  status text not null default 'creating' check (status in (
    'creating', 'pending', 'action_required', 'under_review', 'verified', 'rejected', 'superseded'
  )),
  provider_occurred_at timestamptz,
  last_event_id text,
  created_at timestamptz not null default pg_catalog.clock_timestamp(),
  updated_at timestamptz not null default pg_catalog.clock_timestamp(),
  unique (workspace_id, request_id),
  check ((status = 'creating') = (provider_reference is null)),
  check ((status = 'creating') = (provider_occurred_at is null)),
  check ((status in ('creating', 'pending')) = (last_event_id is null))
);
create unique index brand_business_verification_live_one_current
  on cosign_private.brand_business_verification_live_attempts (workspace_id)
  where status <> 'superseded';

create table cosign_private.brand_business_verification_live_events (
  provider_event_id text primary key check (provider_event_id ~ '^evt_[A-Za-z0-9]{1,120}$'),
  attempt_id uuid not null references cosign_private.brand_business_verification_live_attempts(id) on delete cascade,
  provider_reference text not null,
  template_id text not null,
  status text not null check (status in ('action_required', 'under_review', 'verified', 'rejected')),
  provider_occurred_at timestamptz not null,
  payload_sha256 text not null check (payload_sha256 ~ '^[0-9a-f]{64}$')
);
create index brand_business_verification_live_events_attempt
  on cosign_private.brand_business_verification_live_events (attempt_id);

alter table cosign_private.brand_business_verification_live_policy enable row level security;
alter table cosign_private.brand_business_verification_live_attempts enable row level security;
alter table cosign_private.brand_business_verification_live_events enable row level security;
revoke all on cosign_private.brand_business_verification_live_policy,
  cosign_private.brand_business_verification_live_attempts, cosign_private.brand_business_verification_live_events
  from public, anon, authenticated, service_role;

create function cosign_private.require_brand_business_verification_service()
returns void language plpgsql set search_path = '' as $$
begin
  if auth.role() is distinct from 'service_role' then
    raise exception 'service_role_required' using errcode = '42501';
  end if;
end;
$$;

create function cosign_private.require_live_brand_verification_owner(p_workspace_id uuid, p_actor_user_id uuid)
returns void language plpgsql set search_path = '' as $$
begin
  perform 1 from public.brand_memberships membership
    where membership.workspace_id = p_workspace_id and membership.user_id = p_actor_user_id
      and membership.role = 'owner' and membership.revoked_at is null for share;
  if not found then raise exception 'brand_workspace_owner_required' using errcode = '42501'; end if;
end;
$$;
revoke all on function cosign_private.require_brand_business_verification_service(),
  cosign_private.require_live_brand_verification_owner(uuid, uuid) from public, anon, authenticated, service_role;

create function public.reserve_brand_business_verification_live_attempt(
  p_workspace_id uuid, p_actor_user_id uuid, p_request_id uuid, p_template_id text
)
returns table(attempt_id uuid, request_id uuid, provider_reference text, attempt_status text)
language plpgsql security definer set search_path = '' as $$
declare
  v_attempt cosign_private.brand_business_verification_live_attempts%rowtype;
begin
  perform cosign_private.require_brand_business_verification_service();
  if p_workspace_id is null or p_actor_user_id is null or p_request_id is null
      or p_template_id is null or p_template_id !~ '^itmpl_[A-Za-z0-9]{1,120}$' then
    raise exception 'invalid_brand_business_verification_attempt' using errcode = '22023';
  end if;
  if not exists (select 1 from cosign_private.brand_business_verification_live_policy policy
    where policy.singleton and policy.intake_enabled for share) then
    raise exception 'brand_business_verification_live_unavailable' using errcode = '55000';
  end if;

  perform cosign_private.require_live_brand_verification_owner(p_workspace_id, p_actor_user_id);
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('brand-verification-live:' || p_workspace_id::text, 0));
  select attempt.* into v_attempt from cosign_private.brand_business_verification_live_attempts attempt
    where attempt.workspace_id = p_workspace_id and attempt.request_id = p_request_id for update;
  if not found then
    select attempt.* into v_attempt from cosign_private.brand_business_verification_live_attempts attempt
      where attempt.workspace_id = p_workspace_id and attempt.status <> 'superseded' for update;

    if v_attempt.id is null or v_attempt.status in ('action_required', 'rejected') then
      if v_attempt.id is not null then
        update cosign_private.brand_business_verification_live_attempts attempt
          set status = 'superseded', updated_at = pg_catalog.clock_timestamp() where attempt.id = v_attempt.id;
      end if;
      insert into cosign_private.brand_business_verification_live_attempts(workspace_id, request_id, template_id)
        values (p_workspace_id, p_request_id, p_template_id) returning * into v_attempt;
    end if;
  end if;

  if v_attempt.status in ('creating', 'pending', 'under_review') and v_attempt.template_id <> p_template_id then
    raise exception 'brand_business_verification_template_mismatch' using errcode = '55000';
  end if;
  return query select v_attempt.id, v_attempt.request_id, v_attempt.provider_reference, v_attempt.status;
end;
$$;

create function public.get_persona_production_brand_verification_creation_anchor(
  p_workspace_id uuid, p_actor_user_id uuid, p_attempt_id uuid
)
returns timestamptz language plpgsql security definer set search_path = '' as $$
begin
  perform cosign_private.require_brand_business_verification_service();
  perform cosign_private.require_live_brand_verification_owner(p_workspace_id, p_actor_user_id);
  return (
    select attempt.created_at from cosign_private.brand_business_verification_live_attempts attempt
    where attempt.id = p_attempt_id and attempt.workspace_id = p_workspace_id and attempt.status = 'creating'
      and exists (select 1 from cosign_private.brand_business_verification_live_policy policy
        where policy.singleton and policy.intake_enabled)
  );
end;
$$;

create function public.bind_brand_business_verification_live_attempt(
  p_attempt_id uuid, p_actor_user_id uuid, p_provider_reference text, p_provider_created_at timestamptz
)
returns boolean language plpgsql security definer set search_path = '' as $$
declare
  v_attempt cosign_private.brand_business_verification_live_attempts%rowtype;
begin
  perform cosign_private.require_brand_business_verification_service();
  if p_attempt_id is null or p_actor_user_id is null or p_provider_reference is null
      or p_provider_reference !~ '^inq_[A-Za-z0-9]{1,120}$' or p_provider_created_at is null
      or not pg_catalog.isfinite(p_provider_created_at)
      or p_provider_created_at > pg_catalog.clock_timestamp() + interval '60 seconds' then
    raise exception 'invalid_brand_business_verification_attempt' using errcode = '22023';
  end if;
  select attempt.* into v_attempt from cosign_private.brand_business_verification_live_attempts attempt
    where attempt.id = p_attempt_id;
  if not found then return false; end if;

  perform cosign_private.require_live_brand_verification_owner(v_attempt.workspace_id, p_actor_user_id);
  select attempt.* into v_attempt from cosign_private.brand_business_verification_live_attempts attempt
    where attempt.id = p_attempt_id and attempt.workspace_id = v_attempt.workspace_id for update;
  if not found or v_attempt.status = 'superseded'
      or p_provider_created_at < pg_catalog.date_trunc('second', v_attempt.created_at) - interval '5 seconds'
      then return false; end if;
  if v_attempt.status <> 'creating' then
    return v_attempt.provider_reference is not distinct from p_provider_reference;
  end if;
  update cosign_private.brand_business_verification_live_attempts attempt set
    provider_reference = p_provider_reference, provider_occurred_at = p_provider_created_at,
    status = 'pending', updated_at = pg_catalog.clock_timestamp()
    where attempt.id = p_attempt_id;
  return found;
end;
$$;

create function public.record_persona_production_brand_business_verification_event(
  p_provider_event_id text, p_attempt_id uuid, p_provider_reference text, p_status text,
  p_provider_occurred_at timestamptz, p_payload_sha256 text, p_template_id text
)
returns void language plpgsql security definer set search_path = '' as $$
declare
  v_attempt cosign_private.brand_business_verification_live_attempts%rowtype;
  v_prior cosign_private.brand_business_verification_live_events%rowtype;
  v_precedence constant text[] := array['pending', 'verified', 'under_review', 'action_required', 'rejected'];
begin
  perform cosign_private.require_brand_business_verification_service();
  if p_provider_event_id is null or p_provider_event_id !~ '^evt_[A-Za-z0-9]{1,120}$'
      or p_attempt_id is null or p_provider_reference is null or p_provider_reference !~ '^inq_[A-Za-z0-9]{1,120}$'
      or p_template_id is null or p_template_id !~ '^itmpl_[A-Za-z0-9]{1,120}$'
      or p_status is null or p_status not in ('action_required', 'under_review', 'verified', 'rejected')
      or p_provider_occurred_at is null or not pg_catalog.isfinite(p_provider_occurred_at)
      or p_provider_occurred_at > pg_catalog.clock_timestamp() + interval '5 minutes'
      or p_payload_sha256 is null or p_payload_sha256 !~ '^[0-9a-f]{64}$' then
    raise exception 'invalid_persona_brand_verification_event' using errcode = '22023';
  end if;

  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('persona-production-event:' || p_provider_event_id, 0));
  select event.* into v_prior from cosign_private.brand_business_verification_live_events event
    where event.provider_event_id = p_provider_event_id;
  if found then
    if (v_prior.attempt_id, v_prior.provider_reference, v_prior.template_id, v_prior.status, v_prior.provider_occurred_at,
        v_prior.payload_sha256) is distinct from
       (p_attempt_id, p_provider_reference, p_template_id, p_status, p_provider_occurred_at, p_payload_sha256) then
      raise exception 'brand_business_verification_event_conflict' using errcode = '55000';
    end if;
    return;
  end if;
  select attempt.* into v_attempt from cosign_private.brand_business_verification_live_attempts attempt
    where attempt.id = p_attempt_id for update;
  if not found then
    raise exception 'brand_business_verification_attempt_not_found' using errcode = 'P0002';
  end if;
  if v_attempt.status in ('creating', 'superseded')
      or v_attempt.template_id <> p_template_id or v_attempt.provider_reference is distinct from p_provider_reference
      or p_provider_occurred_at < pg_catalog.date_trunc('second', v_attempt.created_at) - interval '5 seconds' then
    raise exception 'brand_business_verification_attempt_not_active' using errcode = '55000';
  end if;

  insert into cosign_private.brand_business_verification_live_events (
    provider_event_id, attempt_id, provider_reference, template_id, status, provider_occurred_at, payload_sha256
  ) values (
    p_provider_event_id, p_attempt_id, p_provider_reference, p_template_id, p_status, p_provider_occurred_at, p_payload_sha256
  );

  -- Persona can deliver events out of order. For equal timestamps, keep the
  -- state requiring more review so a simultaneous approval cannot undo it.
  if p_provider_occurred_at > v_attempt.provider_occurred_at
      or (p_provider_occurred_at = v_attempt.provider_occurred_at
        and pg_catalog.array_position(v_precedence, p_status) > pg_catalog.array_position(v_precedence, v_attempt.status)) then
    update cosign_private.brand_business_verification_live_attempts attempt set
      status = p_status, provider_occurred_at = p_provider_occurred_at, last_event_id = p_provider_event_id,
      updated_at = pg_catalog.clock_timestamp()
      where attempt.id = p_attempt_id;
  end if;
end;
$$;

create function public.get_my_brand_business_verification_live_status(p_workspace_id uuid)
returns table(status text, provider_code text, updated_at timestamptz, can_start boolean)
language plpgsql stable security definer set search_path = '' as $$
declare
  v_actor uuid := auth.uid();
  v_role text;
begin
  if v_actor is null then raise exception 'authentication_required' using errcode = '28000'; end if;
  select membership.role into v_role from public.brand_memberships membership
    where membership.workspace_id = p_workspace_id and membership.user_id = v_actor and membership.revoked_at is null;
  if not found then raise exception 'brand_business_verification_unavailable' using errcode = '42501'; end if;

  return query
    select case attempt.status when 'creating' then 'pending' else coalesce(attempt.status, 'not_started') end,
      case when attempt.id is not null then 'persona_production' end,
      attempt.updated_at,
      v_role = 'owner' and exists (select 1 from cosign_private.brand_business_verification_live_policy policy
        where policy.singleton and policy.intake_enabled)
    from (select p_workspace_id as workspace_id) requested
    left join cosign_private.brand_business_verification_live_attempts attempt
      on attempt.workspace_id = requested.workspace_id and attempt.status <> 'superseded';
end;
$$;

create function cosign_private.require_verified_live_brand(p_workspace_id uuid)
returns void language plpgsql set search_path = '' as $$
begin
  perform 1 from cosign_private.brand_business_verification_live_attempts attempt
    join cosign_private.brand_business_verification_live_events event
      on event.provider_event_id = attempt.last_event_id and event.attempt_id = attempt.id
        and event.provider_reference = attempt.provider_reference and event.template_id = attempt.template_id
        and event.status = 'verified' and event.provider_occurred_at = attempt.provider_occurred_at
    where attempt.workspace_id = p_workspace_id and attempt.status = 'verified' for share of attempt;
  if not found then
    raise exception 'brand_business_verification_required' using errcode = '55000';
  end if;
end;
$$;
revoke all on function cosign_private.require_verified_live_brand(uuid) from public, anon, authenticated, service_role;

revoke all on function public.reserve_brand_business_verification_live_attempt(uuid, uuid, uuid, text),
  public.get_persona_production_brand_verification_creation_anchor(uuid, uuid, uuid),
  public.bind_brand_business_verification_live_attempt(uuid, uuid, text, timestamptz),
  public.record_persona_production_brand_business_verification_event(text, uuid, text, text, timestamptz, text, text)
  from public, anon, authenticated;
grant execute on function public.reserve_brand_business_verification_live_attempt(uuid, uuid, uuid, text),
  public.get_persona_production_brand_verification_creation_anchor(uuid, uuid, uuid),
  public.bind_brand_business_verification_live_attempt(uuid, uuid, text, timestamptz),
  public.record_persona_production_brand_business_verification_event(text, uuid, text, text, timestamptz, text, text)
  to service_role;
revoke all on function public.get_my_brand_business_verification_live_status(uuid) from public, anon, service_role;
grant execute on function public.get_my_brand_business_verification_live_status(uuid) to authenticated;

-- Both preparation and collection already perform this quote/review. Update
-- the evidence check while preserving all signed obligation and fee logic.
do $$
declare
  v_selector constant text := $verification$if not exists (
    select 1 from cosign_private.brand_business_verifications verification
    where verification.workspace_id = v_deal.brand_workspace_id
      and verification.provider_code = 'persona_production' and verification.status = 'verified'
  ) then
    raise exception 'brand_business_verification_required' using errcode = '55000';
  end if;$verification$;
  v_body text := pg_catalog.pg_get_functiondef(
    'public.quote_my_stripe_live_payment_intent(uuid, uuid, text)'::regprocedure
  );
begin
  if char_length(v_body) - char_length(replace(v_body, v_selector, '')) <> char_length(v_selector) then
    raise exception 'unexpected_live_checkout_verification_gate' using errcode = '55000';
  end if;
  execute replace(v_body, v_selector, 'perform cosign_private.require_verified_live_brand(v_deal.brand_workspace_id);');
end;
$$;

commit;
