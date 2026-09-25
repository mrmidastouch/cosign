-- Public campaign applications pinned to the exact published brief version.
-- Forward intent: one retry-safe application per creator/campaign/version with
-- explicit, provider-verified deal-account selections and brand-only queue.
-- Backfill: none; existing campaigns have no applications.
-- RLS: brand members read their applicant queue; creators receive only a
-- narrow own receipt RPC, not a persistent Pending/Passed Deals list.
-- Indexes: queue lookup, creator/version uniqueness, request-id ledger.
-- Repair: preserve applications and audit history; use forward migrations.
-- Test: campaign_applications.sql covers race/close gates, roles, account
-- ownership and platform, retries, version identity, and queue privacy.

create type public.cosign_application_state as enum (
  'submitted', 'under_review', 'accepted', 'passed',
  'withdrawn_by_creator', 'campaign_closed'
);
grant usage on type public.cosign_application_state to authenticated;

create table public.campaign_applications (
  id uuid primary key default gen_random_uuid(),
  campaign_id uuid not null,
  campaign_version integer not null,
  creator_user_id uuid not null
    references public.creator_accounts (user_id) on delete restrict,
  creator_profile_id uuid not null references public.profiles (id)
    on delete restrict,
  state public.cosign_application_state not null default 'submitted',
  pitch text check (pitch is null or char_length(pitch) <= 1500),
  submitted_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint campaign_applications_version_fk
    foreign key (campaign_id, campaign_version)
    references public.campaign_versions (campaign_id, version)
    on delete restrict,
  constraint campaign_applications_creator_version_key
    unique (creator_user_id, campaign_id, campaign_version),
  constraint campaign_applications_id_creator_key
    unique (id, creator_user_id)
);
create index campaign_applications_brand_queue_idx
  on public.campaign_applications (campaign_id, state, submitted_at desc);
create trigger campaign_applications_updated_at
  before update on public.campaign_applications
  for each row execute function cosign_private.set_updated_at();

create table public.application_account_selections (
  application_id uuid not null,
  creator_user_id uuid not null,
  connection_id uuid not null,
  position smallint not null check (position > 0),
  primary key (application_id, connection_id),
  constraint application_account_selections_position_key
    unique (application_id, position),
  constraint application_account_selections_application_fk
    foreign key (application_id, creator_user_id)
    references public.campaign_applications (id, creator_user_id)
    on delete restrict,
  constraint application_account_selections_connection_fk
    foreign key (connection_id, creator_user_id)
    references public.creator_social_connections (id, creator_user_id)
    on delete restrict
);
create index application_account_selections_connection_idx
  on public.application_account_selections (connection_id, application_id);

create table cosign_private.application_submit_requests (
  actor_user_id uuid not null references auth.users (id) on delete restrict,
  request_id uuid not null,
  application_id uuid not null
    references public.campaign_applications (id) on delete restrict,
  input jsonb not null check (jsonb_typeof(input) = 'object'),
  created_at timestamptz not null default now(),
  primary key (actor_user_id, request_id)
);
alter table cosign_private.application_submit_requests enable row level security;
revoke all on cosign_private.application_submit_requests
  from public, anon, authenticated;

-- A later worker can notify the brand after commit. No client may claim
-- notification delivery merely because the application transaction succeeded.
create table cosign_private.application_notification_outbox (
  application_id uuid primary key
    references public.campaign_applications (id) on delete restrict,
  brand_workspace_id uuid not null
    references public.brand_workspaces (id) on delete restrict,
  created_at timestamptz not null default now(),
  delivered_at timestamptz,
  attempt_count integer not null default 0 check (attempt_count >= 0)
);
create index application_notification_outbox_pending_idx
  on cosign_private.application_notification_outbox (created_at)
  where delivered_at is null;
alter table cosign_private.application_notification_outbox
  enable row level security;
revoke all on cosign_private.application_notification_outbox
  from public, anon, authenticated;

alter table public.campaign_applications enable row level security;
alter table public.application_account_selections enable row level security;
revoke all on public.campaign_applications,
  public.application_account_selections from public, anon, authenticated;
grant select on public.campaign_applications,
  public.application_account_selections to authenticated;

create policy campaign_applications_brand_queue_read
  on public.campaign_applications for select to authenticated
  using (exists (
    select 1 from public.campaigns campaign
    join public.brand_memberships membership
      on membership.workspace_id = campaign.brand_workspace_id
    where campaign.id = campaign_applications.campaign_id
      and membership.user_id = (select auth.uid())
      and membership.revoked_at is null
  ));
create policy application_account_selections_brand_read
  on public.application_account_selections for select to authenticated
  using (exists (
    select 1 from public.campaign_applications application
    where application.id = application_account_selections.application_id
  ));
create policy creator_social_connections_selected_brand_read
  on public.creator_social_connections for select to authenticated
  using (exists (
    select 1 from public.application_account_selections selection
    where selection.connection_id = creator_social_connections.id
  ));

create function public.get_application_receipt(
  p_campaign_id uuid, p_campaign_version integer
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_application_id uuid;
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_campaign_id is null or p_campaign_version is null
      or p_campaign_version <= 0 then
    raise exception 'invalid_application_receipt_request' using errcode = '22023';
  end if;
  select id into v_application_id from public.campaign_applications
    where creator_user_id = v_actor and campaign_id = p_campaign_id
      and campaign_version = p_campaign_version;
  return v_application_id;
end;
$$;
create function public.submit_campaign_application(
  p_campaign_id uuid,
  p_expected_published_version integer,
  p_selected_connection_ids uuid[],
  p_pitch text,
  p_request_id uuid
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_creator public.creator_accounts%rowtype;
  v_campaign public.campaigns%rowtype;
  v_prior cosign_private.application_submit_requests%rowtype;
  v_existing public.campaign_applications%rowtype;
  v_application_id uuid;
  v_connection_ids uuid[] := coalesce(p_selected_connection_ids, '{}'::uuid[]);
  v_pitch text := nullif(pg_catalog.btrim(p_pitch), '');
  v_required_platform text;
  v_input jsonb := pg_catalog.jsonb_build_object(
    'campaign_id', p_campaign_id,
    'expected_published_version', p_expected_published_version,
    'selected_connection_ids', coalesce(p_selected_connection_ids, '{}'::uuid[]),
    'pitch', nullif(pg_catalog.btrim(p_pitch), '')
  );
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_campaign_id is null or p_expected_published_version is null
      or p_expected_published_version <= 0 or p_request_id is null
      or pg_catalog.char_length(v_pitch) > 1500
      or pg_catalog.cardinality(v_connection_ids) > 10
      or exists (select 1 from pg_catalog.unnest(v_connection_ids) as item(id)
        where item.id is null)
      or (select count(*) from pg_catalog.unnest(v_connection_ids))
        <> (select count(distinct id)
          from pg_catalog.unnest(v_connection_ids) as item(id)) then
    raise exception 'invalid_application_request' using errcode = '22023';
  end if;
  select * into v_creator from public.creator_accounts account
    where account.user_id = v_actor and account.onboarding_state = 'complete';
  if v_creator.user_id is null or not exists (
    select 1 from public.profiles profile
      where profile.id = v_creator.profile_id
        and profile.published_at is not null
  ) then
    raise exception 'creator_not_ready' using errcode = '42501';
  end if;

  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(
    'cosign:application:submit:' || v_actor::text || ':' || p_request_id::text, 0
  ));
  select * into v_prior from cosign_private.application_submit_requests prior
    where prior.actor_user_id = v_actor and prior.request_id = p_request_id;
  if v_prior.request_id is not null then
    if v_prior.input <> v_input then
      raise exception 'application_request_conflict' using errcode = '23505';
    end if;
    return v_prior.application_id;
  end if;

  select * into v_campaign from public.campaigns campaign
    where campaign.id = p_campaign_id for update;
  if v_campaign.id is null or v_campaign.visibility <> 'public'
      or v_campaign.state <> 'published'
      or v_campaign.application_intake <> 'open'
      or v_campaign.published_version is null
      or (v_campaign.applications_close_at is not null
        and v_campaign.applications_close_at <= pg_catalog.statement_timestamp()) then
    raise exception 'campaign_applications_closed' using errcode = '55000';
  end if;
  if v_campaign.published_version <> p_expected_published_version then
    raise exception 'campaign_version_conflict' using errcode = 'P0001';
  end if;
  if (select count(*) from public.creator_social_connections connection
      where connection.id = any(v_connection_ids)
        and connection.creator_user_id = v_actor
        and connection.ownership_verified_at is not null
        and connection.state in ('connected', 'sync_pending', 'healthy'))
      <> pg_catalog.cardinality(v_connection_ids) then
    raise exception 'application_account_unavailable' using errcode = '42501';
  end if;
  if (v_campaign.kind = 'tiktok_shop' and (
      pg_catalog.cardinality(v_connection_ids) = 0 or exists (
        select 1 from public.creator_social_connections connection
        where connection.id = any(v_connection_ids)
          and connection.platform <> 'tiktok_shop'
      )))
    or (v_campaign.kind = 'meta_ads' and (
      pg_catalog.cardinality(v_connection_ids) = 0 or exists (
        select 1 from public.creator_social_connections connection
        where connection.id = any(v_connection_ids)
          and connection.platform not in ('instagram', 'facebook')
      ))) then
    raise exception 'application_account_type_invalid' using errcode = '22023';
  end if;
  if v_campaign.kind = 'ugc' then
    select nullif(pg_catalog.lower(pg_catalog.btrim(detail.required_platform)), '')
      into v_required_platform
      from public.campaign_ugc_details detail
      where detail.campaign_id = p_campaign_id
        and detail.version = p_expected_published_version;
    if v_required_platform = 'tiktok shop' then
      v_required_platform := 'tiktok_shop';
    end if;
    if v_required_platform is not null then
      if v_required_platform not in (
          'tiktok', 'tiktok_shop', 'instagram', 'facebook', 'youtube'
        ) then
        raise exception 'application_account_rule_unavailable'
          using errcode = '22023';
      end if;
      if pg_catalog.cardinality(v_connection_ids) = 0 then
        raise exception 'application_account_required' using errcode = '22023';
      end if;
      if exists (
        select 1 from public.creator_social_connections connection
        where connection.id = any(v_connection_ids)
          and connection.platform::text <> v_required_platform
      ) then
        raise exception 'application_account_type_invalid'
          using errcode = '22023';
      end if;
    end if;
  end if;

  select * into v_existing from public.campaign_applications application
    where application.creator_user_id = v_actor
      and application.campaign_id = p_campaign_id
      and application.campaign_version = p_expected_published_version;
  if v_existing.id is not null then
    if v_existing.pitch is distinct from v_pitch
      or (select pg_catalog.array_agg(connection_id order by position)
          from public.application_account_selections
          where application_id = v_existing.id)
        is distinct from nullif(v_connection_ids, '{}'::uuid[]) then
      raise exception 'already_applied' using errcode = '23505';
    end if;
    insert into cosign_private.application_submit_requests (
      actor_user_id, request_id, application_id, input
    ) values (v_actor, p_request_id, v_existing.id, v_input);
    return v_existing.id;
  end if;

  insert into public.campaign_applications (
    campaign_id, campaign_version, creator_user_id, creator_profile_id,
    pitch
  ) values (
    p_campaign_id, p_expected_published_version, v_actor,
    v_creator.profile_id, v_pitch
  ) returning id into v_application_id;
  insert into public.application_account_selections (
    application_id, creator_user_id, connection_id, position
  ) select v_application_id, v_actor, connection.id,
      connection.ordinality::smallint
    from pg_catalog.unnest(v_connection_ids)
      with ordinality as connection(id, ordinality);
  insert into cosign_private.application_submit_requests (
    actor_user_id, request_id, application_id, input
  ) values (v_actor, p_request_id, v_application_id, v_input);
  insert into public.audit_events (
    actor_user_id, action, subject_type, subject_id, request_id, details
  ) values (
    v_actor, 'campaign_application_submitted', 'application',
    v_application_id, p_request_id,
    pg_catalog.jsonb_build_object(
      'campaign_id', p_campaign_id,
      'campaign_version', p_expected_published_version
    )
  );
  insert into cosign_private.application_notification_outbox (
    application_id, brand_workspace_id
  ) values (v_application_id, v_campaign.brand_workspace_id);
  return v_application_id;
end;
$$;

revoke execute on function public.get_application_receipt(uuid, integer)
  from public, anon;
grant execute on function public.get_application_receipt(uuid, integer)
  to authenticated;
revoke execute on function public.submit_campaign_application(
  uuid, integer, uuid[], text, uuid
) from public, anon;
grant execute on function public.submit_campaign_application(
  uuid, integer, uuid[], text, uuid
) to authenticated;
