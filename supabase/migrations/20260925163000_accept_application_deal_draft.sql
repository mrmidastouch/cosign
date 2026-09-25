-- Accepting an application creates one canonical Creator-visible deal and a
-- versioned commercial contract draft in the same transaction.
-- Forward intent: pinned campaign/application terms, cap-safe acceptance,
-- active Brand authorization, exact-key retry, audit, and a private outbox.
-- Legal boundary: no approved legal template, send, signature, or payment
-- schedule is created here. Draft terms are not a signed contract.
-- Backfill: none. Existing submitted applications remain unchanged.
-- RLS: Creator/Brand may read their deal; only active Brand members may read
-- the unsent contract draft. No client table writes are granted.
-- Indexes: Creator/Brand deal lists, unique application origin, and outbox.
-- Repair: forward migrations preserve deal/contract/audit history.
-- Test: accept_application_deal_draft.sql covers cap, roles, version pinning,
-- retry, Creator visibility, unsent-draft privacy, and direct-write denial.

create type public.cosign_deal_stage as enum (
  'accepted_or_outreach', 'contract_pending', 'signed_pre_start',
  'in_progress', 'creator_marked_complete', 'brand_dispute', 'approved',
  'payment_due', 'payment_in_progress', 'completed', 'read_only_archive'
);
create type public.cosign_contract_state as enum (
  'draft_generated', 'brand_review', 'sent', 'creator_review',
  'negotiating', 'superseded', 'signed', 'withdrawn_pre_start',
  'voided', 'completed_archive'
);
grant usage on type public.cosign_deal_stage,
  public.cosign_contract_state to authenticated;

create table public.deals (
  id uuid primary key default gen_random_uuid(),
  application_id uuid not null unique
    references public.campaign_applications (id) on delete restrict,
  campaign_id uuid not null,
  campaign_version integer not null,
  brand_workspace_id uuid not null
    references public.brand_workspaces (id) on delete restrict,
  creator_user_id uuid not null
    references public.creator_accounts (user_id) on delete restrict,
  creator_profile_id uuid not null
    references public.profiles (id) on delete restrict,
  stage public.cosign_deal_stage not null default 'contract_pending',
  current_contract_version integer not null default 1
    check (current_contract_version > 0),
  accepted_by_user_id uuid not null
    references auth.users (id) on delete restrict,
  accepted_at timestamptz not null default now(),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint deals_campaign_version_fk
    foreign key (campaign_id, campaign_version)
    references public.campaign_versions (campaign_id, version)
    on delete restrict
);
create index deals_creator_stage_idx
  on public.deals (creator_user_id, stage, accepted_at desc);
create index deals_workspace_campaign_idx
  on public.deals (brand_workspace_id, campaign_id, accepted_at desc);
create trigger deals_updated_at before update on public.deals
  for each row execute function cosign_private.set_updated_at();

create table public.contract_versions (
  deal_id uuid not null references public.deals (id) on delete restrict,
  version integer not null check (version > 0),
  state public.cosign_contract_state not null default 'draft_generated',
  commercial_terms jsonb not null
    check (jsonb_typeof(commercial_terms) = 'object'),
  legal_template_version text,
  created_by_user_id uuid not null
    references auth.users (id) on delete restrict,
  created_at timestamptz not null default now(),
  sent_at timestamptz,
  signed_at timestamptz,
  primary key (deal_id, version),
  constraint contract_draft_not_sent check (
    state <> 'draft_generated' or (
      legal_template_version is null and sent_at is null and signed_at is null
    )
  )
);
alter table public.deals add constraint deals_current_contract_version_fk
  foreign key (id, current_contract_version)
  references public.contract_versions (deal_id, version)
  deferrable initially deferred;

create table cosign_private.deal_accept_notification_outbox (
  deal_id uuid primary key references public.deals (id) on delete restrict,
  creator_user_id uuid not null
    references auth.users (id) on delete restrict,
  created_at timestamptz not null default now(),
  delivered_at timestamptz,
  attempt_count integer not null default 0 check (attempt_count >= 0)
);
create index deal_accept_outbox_pending_idx
  on cosign_private.deal_accept_notification_outbox (created_at)
  where delivered_at is null;
alter table cosign_private.deal_accept_notification_outbox
  enable row level security;
revoke all on cosign_private.deal_accept_notification_outbox
  from public, anon, authenticated;

alter table public.deals enable row level security;
alter table public.contract_versions enable row level security;
revoke all on public.deals, public.contract_versions
  from public, anon, authenticated;
grant select (
  id, application_id, campaign_id, campaign_version, brand_workspace_id,
  creator_user_id, creator_profile_id, stage, current_contract_version,
  accepted_at, created_at, updated_at
) on public.deals to authenticated;
grant select on public.contract_versions to authenticated;
create policy deals_creator_read on public.deals for select to authenticated
  using (creator_user_id = (select auth.uid()));
create policy deals_brand_member_read on public.deals for select to authenticated
  using (exists (
    select 1 from public.brand_memberships membership
      where membership.workspace_id = deals.brand_workspace_id
        and membership.user_id = (select auth.uid())
        and membership.revoked_at is null
  ));
create policy contract_draft_brand_read on public.contract_versions
  for select to authenticated using (exists (
    select 1 from public.deals deal
    join public.brand_memberships membership
      on membership.workspace_id = deal.brand_workspace_id
    where deal.id = contract_versions.deal_id
      and membership.user_id = (select auth.uid())
      and membership.revoked_at is null
  ));

alter table cosign_private.application_decision_requests
  add column deal_id uuid references public.deals (id) on delete restrict;
alter table cosign_private.application_decision_requests
  drop constraint application_decision_requests_operation_check;
alter table cosign_private.application_decision_requests
  drop constraint application_decision_requests_resulting_state_check;
alter table cosign_private.application_decision_requests
  add constraint application_decision_requests_outcome_check check (
    (operation = 'pass' and resulting_state = 'passed' and deal_id is null)
    or (operation = 'accept' and resulting_state = 'accepted'
      and deal_id is not null)
  );

create function public.accept_campaign_application(
  p_application_id uuid,
  p_expected_state public.cosign_application_state,
  p_request_id uuid
)
returns uuid
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_campaign_id uuid;
  v_campaign public.campaigns%rowtype;
  v_application public.campaign_applications%rowtype;
  v_version public.campaign_versions%rowtype;
  v_prior cosign_private.application_decision_requests%rowtype;
  v_deal_id uuid;
  v_category jsonb;
  v_examples jsonb;
  v_shop_images jsonb;
  v_selected_accounts jsonb;
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_application_id is null or p_request_id is null
      or p_expected_state is null
      or p_expected_state not in ('submitted', 'under_review') then
    raise exception 'invalid_application_decision' using errcode = '22023';
  end if;

  select application.campaign_id into v_campaign_id
    from public.campaign_applications application
    where application.id = p_application_id;
  if v_campaign_id is null then
    raise exception 'application_unavailable' using errcode = '42501';
  end if;
  -- Serialize all accepts for a campaign before counting a configured cap.
  select * into v_campaign from public.campaigns campaign
    where campaign.id = v_campaign_id for update;
  select * into v_application from public.campaign_applications application
    where application.id = p_application_id for update;
  if v_campaign.id is null or v_application.id is null
      or v_application.campaign_id <> v_campaign.id
      or not exists (
        select 1 from public.brand_memberships membership
          where membership.workspace_id = v_campaign.brand_workspace_id
            and membership.user_id = v_actor
            and membership.revoked_at is null
      ) then
    raise exception 'application_unavailable' using errcode = '42501';
  end if;

  select * into v_prior from cosign_private.application_decision_requests request
    where request.actor_user_id = v_actor and request.request_id = p_request_id;
  if v_prior.request_id is not null then
    if v_prior.application_id <> p_application_id
        or v_prior.operation <> 'accept'
        or v_prior.expected_state <> p_expected_state then
      raise exception 'application_decision_request_conflict'
        using errcode = '23505';
    end if;
    if v_application.state <> 'accepted'
        or v_prior.deal_id is null
        or not exists (select 1 from public.deals deal
          where deal.id = v_prior.deal_id
            and deal.application_id = p_application_id) then
      raise exception 'application_decision_state_conflict'
        using errcode = 'P0001';
    end if;
    return v_prior.deal_id;
  end if;
  if v_application.state <> p_expected_state then
    raise exception 'application_decision_state_conflict'
      using errcode = 'P0001';
  end if;
  if v_campaign.published_version is null
      or v_campaign.state not in ('published', 'paused') then
    raise exception 'campaign_not_available_for_acceptance'
      using errcode = '55000';
  end if;
  if v_campaign.capacity is not null and (
      select count(*) from public.deals deal
      where deal.campaign_id = v_campaign.id
    ) >= v_campaign.capacity then
    raise exception 'campaign_acceptance_capacity_reached'
      using errcode = '55000';
  end if;

  select * into v_version from public.campaign_versions version
    where version.campaign_id = v_application.campaign_id
      and version.version = v_application.campaign_version;
  if v_version.campaign_id is null then
    raise exception 'campaign_brief_unavailable' using errcode = '55000';
  end if;
  case v_version.kind
    when 'tiktok_shop' then
      select pg_catalog.to_jsonb(detail) - 'campaign_id' - 'version' - 'kind'
        into v_category from public.campaign_shop_details detail
        where detail.campaign_id = v_version.campaign_id
          and detail.version = v_version.version;
    when 'ugc' then
      select pg_catalog.to_jsonb(detail) - 'campaign_id' - 'version' - 'kind'
        into v_category from public.campaign_ugc_details detail
        where detail.campaign_id = v_version.campaign_id
          and detail.version = v_version.version;
    when 'meta_ads' then
      select pg_catalog.to_jsonb(detail) - 'campaign_id' - 'version' - 'kind'
        into v_category from public.campaign_meta_ads_details detail
        where detail.campaign_id = v_version.campaign_id
          and detail.version = v_version.version;
  end case;
  if v_category is null then
    raise exception 'campaign_brief_unavailable' using errcode = '55000';
  end if;
  select coalesce(pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
      'position', example.position,
      'reference_url', example.reference_url,
      'note', example.note
    ) order by example.position), '[]'::jsonb)
    into v_examples from public.campaign_examples example
    where example.campaign_id = v_version.campaign_id
      and example.version = v_version.version;
  select coalesce(pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
      'position', image.position, 'storage_path', image.storage_path
    ) order by image.position), '[]'::jsonb)
    into v_shop_images from public.campaign_shop_images image
    where image.campaign_id = v_version.campaign_id
      and image.version = v_version.version;
  select coalesce(pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
      'position', selection.position,
      'connection_id', selection.connection_id,
      'platform', connection.platform,
      'display_handle', connection.display_handle
    ) order by selection.position), '[]'::jsonb)
    into v_selected_accounts
    from public.application_account_selections selection
    join public.creator_social_connections connection
      on connection.id = selection.connection_id
    where selection.application_id = v_application.id;

  insert into public.deals (
    application_id, campaign_id, campaign_version, brand_workspace_id,
    creator_user_id, creator_profile_id, stage,
    current_contract_version, accepted_by_user_id
  ) values (
    v_application.id, v_campaign.id, v_application.campaign_version,
    v_campaign.brand_workspace_id, v_application.creator_user_id,
    v_application.creator_profile_id, 'contract_pending', 1, v_actor
  ) returning id into v_deal_id;
  insert into public.contract_versions (
    deal_id, version, state, commercial_terms, created_by_user_id
  ) values (
    v_deal_id, 1, 'draft_generated',
    pg_catalog.jsonb_build_object(
      'campaign_id', v_campaign.id,
      'campaign_version', v_version.version,
      'kind', v_version.kind,
      'title', v_version.title,
      'brief', v_version.brief,
      'requirements', v_version.requirements,
      'deliverables_summary', v_version.deliverables_summary,
      'rights_summary', v_version.rights_summary,
      'account_requirements', v_version.account_requirements,
      'flat_pay_minor', v_version.flat_pay_minor,
      'currency_code', v_version.currency_code,
      'commission_terms', v_version.commission_terms,
      'product_terms', v_version.product_terms,
      'reimbursement_terms', v_version.reimbursement_terms,
      'due_at', v_version.due_at,
      'category_details', v_category,
      'examples', v_examples,
      'shop_images', v_shop_images,
      'selected_accounts', v_selected_accounts
    ), v_actor
  );
  update public.campaign_applications
    set state = 'accepted'
    where id = v_application.id and state = p_expected_state;
  if not found then
    raise exception 'application_decision_state_conflict'
      using errcode = 'P0001';
  end if;
  insert into cosign_private.application_decision_requests (
    actor_user_id, request_id, application_id, operation,
    expected_state, resulting_state, deal_id
  ) values (
    v_actor, p_request_id, v_application.id, 'accept',
    p_expected_state, 'accepted', v_deal_id
  );
  insert into public.audit_events (
    actor_user_id, action, subject_type, subject_id, request_id, details
  ) values (
    v_actor, 'campaign_application_accepted', 'application',
    v_application.id, p_request_id,
    pg_catalog.jsonb_build_object('deal_id', v_deal_id,
      'campaign_id', v_campaign.id,
      'campaign_version', v_application.campaign_version,
      'prior_state', p_expected_state)
  );
  insert into cosign_private.deal_accept_notification_outbox (
    deal_id, creator_user_id
  ) values (v_deal_id, v_application.creator_user_id);
  return v_deal_id;
end;
$$;
revoke all on function public.accept_campaign_application(
  uuid, public.cosign_application_state, uuid
) from public, anon, authenticated;
grant execute on function public.accept_campaign_application(
  uuid, public.cosign_application_state, uuid
) to authenticated;
