-- Pause/resume new campaign applications without changing active campaign work.
-- Forward intent: owner-only, version-checked, retry-safe intake transitions.
-- Backfill: none; existing campaigns retain their current intake state.
-- RLS: no new client table grants; one constrained authenticated RPC.
-- Indexes: actor/request primary key covers idempotent retry lookup.
-- Repair: forward migration; preserve the intake audit and request history.
-- Test: campaign_application_intake.sql covers roles, retries, conflicts,
-- public listing visibility, and independence from campaign/deal state.

create table cosign_private.campaign_intake_requests (
  actor_user_id uuid not null references auth.users (id) on delete restrict,
  request_id uuid not null,
  campaign_id uuid not null references public.campaigns (id) on delete restrict,
  input jsonb not null check (jsonb_typeof(input) = 'object'),
  resulting_intake public.cosign_application_intake not null,
  created_at timestamptz not null default now(),
  primary key (actor_user_id, request_id)
);
alter table cosign_private.campaign_intake_requests enable row level security;
revoke all on cosign_private.campaign_intake_requests
  from public, anon, authenticated;

create function public.set_campaign_application_intake(
  p_campaign_id uuid,
  p_expected_published_version integer,
  p_expected_intake public.cosign_application_intake,
  p_next_intake public.cosign_application_intake,
  p_request_id uuid
)
returns public.cosign_application_intake
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_campaign public.campaigns%rowtype;
  v_prior cosign_private.campaign_intake_requests%rowtype;
  v_input jsonb := pg_catalog.jsonb_build_object(
    'campaign_id', p_campaign_id,
    'expected_published_version', p_expected_published_version,
    'expected_intake', p_expected_intake,
    'next_intake', p_next_intake
  );
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_campaign_id is null or p_expected_published_version is null
      or p_expected_published_version <= 0 or p_expected_intake is null
      or p_next_intake is null or p_request_id is null
      or p_expected_intake not in ('open', 'paused')
      or p_next_intake not in ('open', 'paused')
      or p_expected_intake = p_next_intake then
    raise exception 'invalid_campaign_intake_request' using errcode = '22023';
  end if;

  -- Lock the request key across campaigns as well as the selected campaign.
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(
    'cosign:campaign:intake:' || v_actor::text || ':' || p_request_id::text, 0
  ));
  select * into v_campaign from public.campaigns campaign
    where campaign.id = p_campaign_id for update;
  if v_campaign.id is null then
    raise exception 'campaign_unavailable' using errcode = '42501';
  end if;
  if not exists (
    select 1 from public.brand_memberships membership
    where membership.workspace_id = v_campaign.brand_workspace_id
      and membership.user_id = v_actor
      and membership.role = 'owner'
      and membership.revoked_at is null
  ) then
    raise exception 'campaign_workspace_forbidden' using errcode = '42501';
  end if;

  select * into v_prior from cosign_private.campaign_intake_requests prior
    where prior.actor_user_id = v_actor and prior.request_id = p_request_id;
  if v_prior.request_id is not null then
    if v_prior.campaign_id <> p_campaign_id or v_prior.input <> v_input then
      raise exception 'campaign_request_conflict' using errcode = '23505';
    end if;
    return v_prior.resulting_intake;
  end if;

  if v_campaign.state <> 'published'
      or v_campaign.published_version is null then
    raise exception 'campaign_not_accepting_applications' using errcode = '55000';
  end if;
  if v_campaign.published_version <> p_expected_published_version
      or v_campaign.application_intake <> p_expected_intake then
    raise exception 'campaign_intake_conflict' using errcode = 'P0001';
  end if;

  update public.campaigns set application_intake = p_next_intake
    where id = p_campaign_id;
  insert into cosign_private.campaign_intake_requests (
    actor_user_id, request_id, campaign_id, input, resulting_intake
  ) values (v_actor, p_request_id, p_campaign_id, v_input, p_next_intake);
  insert into public.audit_events (
    actor_user_id, action, subject_type, subject_id, request_id, details
  ) values (
    v_actor,
    case when p_next_intake = 'paused'
      then 'campaign_applications_paused'
      else 'campaign_applications_resumed' end,
    'campaign', p_campaign_id, p_request_id,
    pg_catalog.jsonb_build_object(
      'published_version', v_campaign.published_version,
      'previous_intake', p_expected_intake,
      'next_intake', p_next_intake
    )
  );
  return p_next_intake;
end;
$$;
revoke execute on function public.set_campaign_application_intake(
  uuid, integer, public.cosign_application_intake,
  public.cosign_application_intake, uuid
) from public, anon;
grant execute on function public.set_campaign_application_intake(
  uuid, integer, public.cosign_application_intake,
  public.cosign_application_intake, uuid
) to authenticated;
