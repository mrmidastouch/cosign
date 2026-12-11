-- Let a Brand owner close a published listing without rewriting its brief,
-- applications, contracts, or deals. Pending applications must be reviewed
-- first so closing never strands an application that can no longer be accepted.
-- Backfill: none. Existing campaign and deal history remains intact.
-- RLS: one owner-checked RPC; private idempotency ledger has no client access.
-- Repair: forward-only; reopening is a new campaign publication workflow.
-- Test: close_campaign_listing.sql covers owner/version/retry gates, pending
-- application protection, listing-slot release, audit, and deal preservation.

begin;

create table cosign_private.campaign_close_requests (
  actor_user_id uuid not null references auth.users (id) on delete restrict,
  request_id uuid not null,
  campaign_id uuid not null references public.campaigns (id) on delete restrict,
  input jsonb not null check (jsonb_typeof(input) = 'object'),
  resulting_state public.cosign_campaign_state not null
    check (resulting_state = 'filled_or_closed'),
  created_at timestamptz not null default now(),
  primary key (actor_user_id, request_id)
);
alter table cosign_private.campaign_close_requests enable row level security;
revoke all on cosign_private.campaign_close_requests
  from public, anon, authenticated;

create function public.close_campaign_listing(
  p_campaign_id uuid,
  p_expected_published_version integer,
  p_expected_state public.cosign_campaign_state,
  p_request_id uuid
)
returns public.cosign_campaign_state
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_campaign public.campaigns%rowtype;
  v_prior cosign_private.campaign_close_requests%rowtype;
  v_input jsonb := pg_catalog.jsonb_build_object(
    'campaign_id', p_campaign_id,
    'expected_published_version', p_expected_published_version,
    'expected_state', p_expected_state
  );
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_campaign_id is null or p_expected_published_version is null
      or p_expected_published_version <= 0 or p_expected_state is null
      or p_expected_state not in ('published', 'paused')
      or p_request_id is null then
    raise exception 'invalid_campaign_close_request' using errcode = '22023';
  end if;

  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(
    'cosign:campaign:close:' || v_actor::text || ':' || p_request_id::text, 0
  ));
  select * into v_campaign from public.campaigns campaign
    where campaign.id = p_campaign_id for update;
  if v_campaign.id is null or not exists (
    select 1 from public.brand_memberships membership
      where membership.workspace_id = v_campaign.brand_workspace_id
        and membership.user_id = v_actor
        and membership.role = 'owner'
        and membership.revoked_at is null
  ) then
    raise exception 'campaign_workspace_forbidden' using errcode = '42501';
  end if;

  select * into v_prior from cosign_private.campaign_close_requests prior
    where prior.actor_user_id = v_actor and prior.request_id = p_request_id;
  if v_prior.request_id is not null then
    if v_prior.campaign_id <> p_campaign_id or v_prior.input <> v_input then
      raise exception 'campaign_close_request_conflict' using errcode = '23505';
    end if;
    return v_prior.resulting_state;
  end if;

  if v_campaign.visibility not in ('public', 'invite_only')
      or v_campaign.state <> p_expected_state
      or v_campaign.published_version <> p_expected_published_version then
    raise exception 'campaign_close_state_conflict' using errcode = 'P0001';
  end if;
  if exists (
    select 1 from public.campaign_applications application
      where application.campaign_id = p_campaign_id
        and application.state in ('submitted', 'under_review')
  ) then
    raise exception 'campaign_pending_applications' using errcode = '55000';
  end if;

  update public.campaigns
    set state = 'filled_or_closed', application_intake = 'closed'
    where id = p_campaign_id;
  insert into cosign_private.campaign_close_requests (
    actor_user_id, request_id, campaign_id, input, resulting_state
  ) values (
    v_actor, p_request_id, p_campaign_id, v_input, 'filled_or_closed'
  );
  insert into public.audit_events (
    actor_user_id, action, subject_type, subject_id, request_id, details
  ) values (
    v_actor, 'campaign_listing_closed', 'campaign', p_campaign_id,
    p_request_id, pg_catalog.jsonb_build_object(
      'published_version', v_campaign.published_version,
      'previous_state', v_campaign.state,
      'resulting_state', 'filled_or_closed',
      'previous_intake', v_campaign.application_intake,
      'resulting_intake', 'closed'
    )
  );
  return 'filled_or_closed';
end;
$$;
revoke all on function public.close_campaign_listing(
  uuid, integer, public.cosign_campaign_state, uuid
) from public, anon, authenticated;
grant execute on function public.close_campaign_listing(
  uuid, integer, public.cosign_campaign_state, uuid
) to authenticated;

commit;
