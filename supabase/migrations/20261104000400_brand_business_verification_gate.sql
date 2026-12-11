-- Brand payments require an explicit provider-confirmed business verification
-- state. Cosign stores only provider status and opaque references; tax and
-- identity values remain with the verification provider.

begin;

create table cosign_private.brand_business_verifications (
  workspace_id uuid primary key
    references public.brand_workspaces(id) on delete cascade,
  status text not null check (
    status in ('pending', 'action_required', 'under_review', 'verified', 'rejected')
  ),
  provider_code text not null check (
    provider_code = pg_catalog.lower(pg_catalog.btrim(provider_code))
    and provider_code ~ '^[a-z][a-z0-9_-]{1,39}$'
  ),
  provider_reference text not null check (
    provider_reference = pg_catalog.btrim(provider_reference)
    and pg_catalog.char_length(provider_reference) between 3 and 255
    and provider_reference !~ '[[:cntrl:]]'
  ),
  provider_occurred_at timestamptz not null,
  verified_at timestamptz,
  updated_at timestamptz not null default pg_catalog.clock_timestamp(),
  check ((status = 'verified') = (verified_at is not null))
);
alter table cosign_private.brand_business_verifications enable row level security;
revoke all on cosign_private.brand_business_verifications
  from public, anon, authenticated, service_role;
create unique index brand_business_verification_provider_reference_idx
  on cosign_private.brand_business_verifications (provider_code, provider_reference);

create table cosign_private.brand_business_verification_events (
  provider_code text not null check (
    provider_code = pg_catalog.lower(pg_catalog.btrim(provider_code))
    and provider_code ~ '^[a-z][a-z0-9_-]{1,39}$'
  ),
  provider_event_id text not null check (
    provider_event_id = pg_catalog.btrim(provider_event_id)
    and pg_catalog.char_length(provider_event_id) between 3 and 255
    and provider_event_id !~ '[[:cntrl:]]'
  ),
  workspace_id uuid not null
    references public.brand_workspaces(id) on delete cascade,
  provider_reference text not null check (
    provider_reference = pg_catalog.btrim(provider_reference)
    and pg_catalog.char_length(provider_reference) between 3 and 255
    and provider_reference !~ '[[:cntrl:]]'
  ),
  status text not null check (
    status in ('pending', 'action_required', 'under_review', 'verified', 'rejected')
  ),
  provider_occurred_at timestamptz not null,
  payload_sha256 text not null check (payload_sha256 ~ '^[0-9a-f]{64}$'),
  received_at timestamptz not null default pg_catalog.clock_timestamp(),
  primary key (provider_code, provider_event_id)
);
alter table cosign_private.brand_business_verification_events enable row level security;
revoke all on cosign_private.brand_business_verification_events
  from public, anon, authenticated, service_role;

-- The event log is append-only through grants: only the narrowly scoped
-- SECURITY DEFINER result RPC can write it. Avoid a DELETE trigger here so
-- the workspace's documented ON DELETE CASCADE can still remove its private
-- verification data during account lifecycle cleanup.

-- Called only after the provider webhook signature is validated. Events are
-- idempotent and out-of-order provider events cannot roll back newer status.
create function public.record_brand_business_verification_provider_result(
  p_provider_code text,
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
  v_existing cosign_private.brand_business_verification_events%rowtype;
begin
  if auth.role() <> 'service_role' then
    raise exception 'service_role_required' using errcode = '42501';
  end if;
  if p_provider_code is null
      or p_provider_code <> pg_catalog.lower(pg_catalog.btrim(p_provider_code))
      or p_provider_code !~ '^[a-z][a-z0-9_-]{1,39}$'
      or p_provider_event_id is null
      or p_provider_event_id <> pg_catalog.btrim(p_provider_event_id)
      or pg_catalog.char_length(p_provider_event_id) not between 3 and 255
      or p_provider_event_id ~ '[[:cntrl:]]'
      or p_workspace_id is null
      or p_provider_reference is null
      or p_provider_reference <> pg_catalog.btrim(p_provider_reference)
      or pg_catalog.char_length(p_provider_reference) not between 3 and 255
      or p_provider_reference ~ '[[:cntrl:]]'
      or p_status is null
      or p_status not in ('pending', 'action_required', 'under_review', 'verified', 'rejected')
      or p_provider_occurred_at is null
      or p_payload_sha256 is null
      or p_payload_sha256 !~ '^[0-9a-f]{64}$' then
    raise exception 'invalid_brand_business_verification_result'
      using errcode = '22023';
  end if;

  insert into cosign_private.brand_business_verification_events (
    provider_code, provider_event_id, workspace_id, provider_reference,
    status, provider_occurred_at, payload_sha256
  ) values (
    p_provider_code, p_provider_event_id, p_workspace_id, p_provider_reference,
    p_status, p_provider_occurred_at, p_payload_sha256
  ) on conflict (provider_code, provider_event_id) do nothing;

  if not found then
    select * into v_existing
      from cosign_private.brand_business_verification_events event
      where event.provider_code = p_provider_code
        and event.provider_event_id = p_provider_event_id;
    if v_existing.workspace_id <> p_workspace_id
        or v_existing.provider_reference <> p_provider_reference
        or v_existing.status <> p_status
        or v_existing.provider_occurred_at <> p_provider_occurred_at
        or v_existing.payload_sha256 <> p_payload_sha256 then
      raise exception 'brand_business_verification_event_conflict'
        using errcode = '55000';
    end if;
    return;
  end if;

  insert into cosign_private.brand_business_verifications (
    workspace_id, status, provider_code, provider_reference,
    provider_occurred_at, verified_at, updated_at
  ) values (
    p_workspace_id, p_status, p_provider_code, p_provider_reference,
    p_provider_occurred_at,
    case when p_status = 'verified' then p_provider_occurred_at else null end,
    pg_catalog.clock_timestamp()
  ) on conflict (workspace_id) do update set
    status = excluded.status,
    provider_code = excluded.provider_code,
    provider_reference = excluded.provider_reference,
    provider_occurred_at = excluded.provider_occurred_at,
    verified_at = excluded.verified_at,
    updated_at = excluded.updated_at
  where excluded.provider_occurred_at >=
    cosign_private.brand_business_verifications.provider_occurred_at;
end;
$$;
revoke all on function public.record_brand_business_verification_provider_result(
  text, text, uuid, text, text, timestamptz, text
) from public, anon, authenticated;
grant execute on function public.record_brand_business_verification_provider_result(
  text, text, uuid, text, text, timestamptz, text
) to service_role;

create function public.get_my_brand_business_verification_status(p_workspace_id uuid)
returns table(status text, provider_code text, updated_at timestamptz)
language plpgsql stable security definer set search_path = '' as $$
declare
  v_actor uuid := auth.uid();
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_workspace_id is null or not exists (
    select 1 from public.brand_memberships membership
    where membership.workspace_id = p_workspace_id
      and membership.user_id = v_actor
      and membership.revoked_at is null
  ) then
    raise exception 'brand_business_verification_unavailable'
      using errcode = '42501';
  end if;

  return query
  select coalesce(verification.status, 'not_started'),
    verification.provider_code, verification.updated_at
  from (select p_workspace_id as workspace_id) requested
  left join cosign_private.brand_business_verifications verification
    on verification.workspace_id = requested.workspace_id;
end;
$$;
revoke all on function public.get_my_brand_business_verification_status(uuid)
  from public, anon, service_role;
grant execute on function public.get_my_brand_business_verification_status(uuid)
  to authenticated;

-- Preserve the existing quote implementation behind workspace, campaign
-- spend-permission, and business-verification gates. Both PaymentIntent
-- preparation and collection pass through this wrapper, including retries for
-- an existing unconfirmed Test intent.
alter function public.quote_my_stripe_test_payment_intent(uuid)
  rename to quote_my_stripe_test_payment_intent_unverified;
revoke all on function public.quote_my_stripe_test_payment_intent_unverified(uuid)
  from public, anon, authenticated, service_role;
alter function public.quote_my_stripe_test_payment_intent_unverified(uuid)
  set schema cosign_private;

create function public.quote_my_stripe_test_payment_intent(p_obligation_id uuid)
returns table (
  obligation_id uuid,
  contract_version integer,
  amount_minor bigint,
  currency_code text,
  idempotency_key text,
  payment_intent_id text,
  payment_intent_status text,
  created_at timestamptz,
  quote_id uuid,
  cosign_fee_minor bigint,
  stripe_processing_fee_minor bigint,
  brand_total_minor bigint,
  fee_schedule_reference text
)
language plpgsql security definer set search_path = '' as $$
declare
  v_actor uuid := auth.uid();
  v_workspace_id uuid;
  v_campaign_id uuid;
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_obligation_id is null then
    raise exception 'payment_intent_unavailable' using errcode = '55000';
  end if;

  select deal.brand_workspace_id, deal.campaign_id
    into v_workspace_id, v_campaign_id
  from public.deal_payment_obligations obligation
  join public.deals deal on deal.id = obligation.deal_id
  where obligation.id = p_obligation_id
    and exists (
      select 1 from public.brand_memberships membership
      where membership.workspace_id = deal.brand_workspace_id
        and membership.user_id = v_actor and membership.revoked_at is null
    );
  if v_workspace_id is null then
    raise exception 'payment_intent_unavailable' using errcode = '42501';
  end if;
  if not cosign_private.brand_workspace_member_has_permission(
      v_workspace_id, v_actor, 'manage_spend', v_campaign_id
  ) then
    raise exception 'brand_payment_permission_required' using errcode = '42501';
  end if;
  if not exists (
    select 1 from cosign_private.brand_business_verifications verification
    where verification.workspace_id = v_workspace_id
      and verification.status = 'verified'
  ) then
    raise exception 'brand_business_verification_required'
      using errcode = '55000';
  end if;

  return query
    select * from cosign_private.quote_my_stripe_test_payment_intent_unverified(
      p_obligation_id
    );
end;
$$;
revoke all on function public.quote_my_stripe_test_payment_intent(uuid)
  from public, anon, service_role;
grant execute on function public.quote_my_stripe_test_payment_intent(uuid)
  to authenticated;

comment on table cosign_private.brand_business_verifications is
  'Provider-confirmed Brand business verification state and opaque provider reference only; raw identity and tax values are never stored.';
comment on function public.get_my_brand_business_verification_status(uuid) is
  'Returns an active Brand workspace member’s coarse business-verification state without provider or tax values.';
comment on function public.record_brand_business_verification_provider_result(
  text, text, uuid, text, text, timestamptz, text
) is
  'Applies an idempotent, signature-validated provider result; executable only by service_role.';
comment on function public.quote_my_stripe_test_payment_intent(uuid) is
  'Requires campaign spend permission and provider-confirmed Brand business verification before preparing or collecting a Staging Test PaymentIntent.';

commit;
