-- A campaign-scoped Brand offer creates the canonical private deal thread, but
-- does not reserve configured capacity until its contract is signed.
-- Scope: published public campaigns. Private invite-only eligibility waits for
-- the founder's open rank names and thresholds.
-- Backfill: existing deals remain application-originated.
-- RLS: offers and retry records have no client table access; RPC checks current
-- Brand membership and published Creator identity.
-- Repair: forward migrations preserve offer/deal/message history.
-- Test: campaign_outreach_offers.sql covers scope, retry, privacy, and capacity.

create type public.cosign_outreach_offer_state as enum (
  'created', 'sent', 'opened', 'negotiating', 'contract_ready',
  'withdrawn_pre_start', 'accepted_signed'
);
grant usage on type public.cosign_outreach_offer_state to authenticated;

create table public.campaign_outreach_offers (
  id uuid primary key default gen_random_uuid(),
  campaign_id uuid not null references public.campaigns (id) on delete restrict,
  campaign_version integer not null,
  brand_workspace_id uuid not null
    references public.brand_workspaces (id) on delete restrict,
  creator_user_id uuid not null
    references public.creator_accounts (user_id) on delete restrict,
  creator_profile_id uuid not null
    references public.profiles (id) on delete restrict,
  state public.cosign_outreach_offer_state not null default 'sent',
  created_by_user_id uuid not null
    references auth.users (id) on delete restrict,
  initial_message_id uuid not null unique,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint campaign_outreach_offer_version_fk
    foreign key (campaign_id, campaign_version)
    references public.campaign_versions (campaign_id, version)
    on delete restrict,
  constraint campaign_outreach_offer_initial_message_fk
    foreign key (initial_message_id)
    references public.deal_private_messages (id) on delete restrict
    deferrable initially deferred
);
create index campaign_outreach_offers_creator_page_idx
  on public.campaign_outreach_offers (creator_user_id, created_at desc, id desc);
create unique index campaign_outreach_one_active_creator_idx
  on public.campaign_outreach_offers (campaign_id, creator_profile_id)
  where state not in ('withdrawn_pre_start');
alter table public.campaign_outreach_offers enable row level security;
revoke all on public.campaign_outreach_offers from public, anon, authenticated;

create table cosign_private.campaign_outreach_requests (
  actor_user_id uuid not null references auth.users (id) on delete restrict,
  request_id uuid not null,
  campaign_id uuid not null references public.campaigns (id) on delete restrict,
  campaign_version integer not null,
  creator_profile_id uuid not null references public.profiles (id) on delete restrict,
  message_id uuid not null unique
    references public.deal_private_messages (id) on delete restrict,
  offer_id uuid not null unique
    references public.campaign_outreach_offers (id) on delete restrict,
  deal_id uuid not null unique references public.deals (id) on delete restrict,
  created_at timestamptz not null default now(),
  primary key (actor_user_id, request_id)
);
alter table cosign_private.campaign_outreach_requests enable row level security;
revoke all on cosign_private.campaign_outreach_requests
  from public, anon, authenticated;

alter table public.deals alter column application_id drop not null;
alter table public.deals add column outreach_offer_id uuid unique
  references public.campaign_outreach_offers (id) on delete restrict;
alter table public.deals add constraint deals_exactly_one_origin check (
  (application_id is not null) <> (outreach_offer_id is not null)
);

create function cosign_private.reject_application_after_outreach()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if exists (select 1 from public.campaign_outreach_offers offer
      where offer.campaign_id = new.campaign_id
        and offer.creator_profile_id = new.creator_profile_id
        and offer.state <> 'withdrawn_pre_start') then
    raise exception 'campaign_creator_has_outreach_offer'
      using errcode = '55000';
  end if;
  return new;
end;
$$;
revoke all on function cosign_private.reject_application_after_outreach()
  from public, anon, authenticated;
create trigger campaign_applications_reject_after_outreach
  before insert on public.campaign_applications
  for each row execute function cosign_private.reject_application_after_outreach();


-- Applications still reserve configured capacity on acceptance; direct
-- outreach reserves it only when its contract version reaches signed.
create or replace function public.accept_campaign_application(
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
  if exists (select 1 from public.campaign_outreach_offers offer
      where offer.campaign_id = v_campaign.id
        and offer.creator_profile_id = v_application.creator_profile_id
        and offer.state <> 'withdrawn_pre_start') then
    raise exception 'campaign_creator_has_outreach_offer'
      using errcode = '55000';
  end if;
  if v_campaign.capacity is not null and (
      select count(*) from public.deals deal
      where deal.campaign_id = v_campaign.id
        and (deal.application_id is not null or exists (
          select 1 from public.contract_versions contract
          where contract.deal_id = deal.id and contract.state = 'signed'
        ))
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

create function public.send_campaign_outreach_offer(
  p_workspace_id uuid,
  p_campaign_id uuid,
  p_expected_version integer,
  p_creator_profile_id uuid,
  p_request_id uuid,
  p_message_id uuid,
  p_message text
)
returns uuid
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_campaign public.campaigns%rowtype;
  v_creator_user_id uuid;
  v_version public.campaign_versions%rowtype;
  v_category jsonb;
  v_examples jsonb;
  v_shop_images jsonb;
  v_offer_id uuid;
  v_deal_id uuid;
  v_thread_id uuid;
  v_body text := pg_catalog.regexp_replace(
    p_message, '^[[:space:]]+|[[:space:]]+$', '', 'g');
  v_prior cosign_private.campaign_outreach_requests%rowtype;
  v_prior_message public.deal_private_messages%rowtype;
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_workspace_id is null or p_campaign_id is null
      or p_expected_version is null or p_expected_version < 1
      or p_creator_profile_id is null or p_request_id is null
      or p_message_id is null or p_message is null
      or pg_catalog.char_length(p_message) > 4000
      or pg_catalog.char_length(v_body) < 1 then
    raise exception 'invalid_campaign_outreach' using errcode = '22023';
  end if;

  -- Serialize outreach, application acceptance, and campaign state edits.
  select * into v_campaign from public.campaigns campaign
    where campaign.id = p_campaign_id for update;
  if v_campaign.id is null or v_campaign.brand_workspace_id <> p_workspace_id
      or not exists (
        select 1 from public.brand_memberships membership
        where membership.workspace_id = p_workspace_id
          and membership.user_id = v_actor
          and membership.revoked_at is null
      ) or not exists (
        select 1 from public.brand_workspaces workspace
        join public.profiles brand on brand.id = workspace.profile_id
        where workspace.id = p_workspace_id
          and brand.kind = 'brand' and brand.published_at is not null
      ) then
    raise exception 'campaign_outreach_unavailable' using errcode = '42501';
  end if;

  select * into v_prior from cosign_private.campaign_outreach_requests request
    where request.actor_user_id = v_actor
      and request.request_id = p_request_id;
  if v_prior.request_id is not null then
    select * into v_prior_message from public.deal_private_messages message
      where message.id = v_prior.message_id;
    if v_prior.campaign_id <> p_campaign_id
        or v_prior.campaign_version <> p_expected_version
        or v_prior.creator_profile_id <> p_creator_profile_id
        or v_prior.message_id <> p_message_id
        or v_prior_message.deal_id <> v_prior.deal_id
        or v_prior_message.sender_user_id <> v_actor
        or v_prior_message.body <> v_body
        or not exists (select 1 from public.deals deal
          where deal.id = v_prior.deal_id
            and deal.outreach_offer_id = v_prior.offer_id) then
      raise exception 'campaign_outreach_request_conflict'
        using errcode = '23505';
    end if;
    return v_prior.deal_id;
  end if;

  if v_campaign.visibility <> 'public'
      or v_campaign.state <> 'published'
      or v_campaign.published_version <> p_expected_version
      or v_campaign.published_at is null then
    raise exception 'campaign_outreach_not_available' using errcode = '55000';
  end if;
  if exists (select 1 from public.deal_private_messages message
      where message.id = p_message_id) then
    raise exception 'campaign_outreach_request_conflict'
      using errcode = '23505';
  end if;

  select account.user_id into v_creator_user_id
    from public.creator_accounts account
    join public.profiles creator on creator.id = account.profile_id
    join public.creator_profile_details details
      on details.profile_id = creator.id
    where creator.id = p_creator_profile_id
      and creator.owner_user_id = account.user_id
      and creator.kind = 'creator' and creator.published_at is not null
      and account.onboarding_state = 'complete';
  if v_creator_user_id is null then
    raise exception 'creator_outreach_unavailable' using errcode = '42501';
  end if;
  if exists (select 1 from public.campaign_outreach_offers offer
      where offer.campaign_id = p_campaign_id
        and offer.creator_profile_id = p_creator_profile_id
        and offer.state <> 'withdrawn_pre_start')
      or exists (select 1 from public.deals deal
        where deal.campaign_id = p_campaign_id
          and deal.creator_user_id = v_creator_user_id
          and deal.stage not in ('completed', 'read_only_archive'))
      or exists (select 1 from public.campaign_applications application
        where application.campaign_id = p_campaign_id
          and application.creator_profile_id = p_creator_profile_id
          and application.state in ('submitted', 'under_review', 'accepted')) then
    raise exception 'creator_campaign_already_in_progress'
      using errcode = '55000';
  end if;

  select * into v_version from public.campaign_versions version
    where version.campaign_id = p_campaign_id
      and version.version = p_expected_version;
  if v_version.campaign_id is null then
    raise exception 'campaign_brief_unavailable' using errcode = '55000';
  end if;
  case v_version.kind
    when 'tiktok_shop' then
      select pg_catalog.to_jsonb(detail) - 'campaign_id' - 'version' - 'kind'
        into v_category from public.campaign_shop_details detail
        where detail.campaign_id = p_campaign_id
          and detail.version = p_expected_version;
    when 'ugc' then
      select pg_catalog.to_jsonb(detail) - 'campaign_id' - 'version' - 'kind'
        into v_category from public.campaign_ugc_details detail
        where detail.campaign_id = p_campaign_id
          and detail.version = p_expected_version;
    when 'meta_ads' then
      select pg_catalog.to_jsonb(detail) - 'campaign_id' - 'version' - 'kind'
        into v_category from public.campaign_meta_ads_details detail
        where detail.campaign_id = p_campaign_id
          and detail.version = p_expected_version;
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
    where example.campaign_id = p_campaign_id
      and example.version = p_expected_version;
  select coalesce(pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
      'position', image.position, 'storage_path', image.storage_path
    ) order by image.position), '[]'::jsonb)
    into v_shop_images from public.campaign_shop_images image
    where image.campaign_id = p_campaign_id
      and image.version = p_expected_version;

  insert into public.campaign_outreach_offers (
    campaign_id, campaign_version, brand_workspace_id,
    creator_user_id, creator_profile_id, state, created_by_user_id,
    initial_message_id
  ) values (
    p_campaign_id, p_expected_version, p_workspace_id,
    v_creator_user_id, p_creator_profile_id, 'sent', v_actor,
    p_message_id
  ) returning id into v_offer_id;
  insert into public.deals (
    application_id, outreach_offer_id, campaign_id, campaign_version,
    brand_workspace_id, creator_user_id, creator_profile_id, stage,
    current_contract_version, accepted_by_user_id
  ) values (
    null, v_offer_id, p_campaign_id, p_expected_version,
    p_workspace_id, v_creator_user_id, p_creator_profile_id,
    'accepted_or_outreach', 1, v_actor
  ) returning id into v_deal_id;
  insert into public.contract_versions (
    deal_id, version, state, commercial_terms, created_by_user_id
  ) values (
    v_deal_id, 1, 'draft_generated',
    pg_catalog.jsonb_build_object(
      'campaign_id', p_campaign_id,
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
      'selected_accounts', '[]'::jsonb
    ), v_actor
  );
  select thread.id into v_thread_id from public.deal_private_threads thread
    where thread.deal_id = v_deal_id;
  if v_thread_id is null then
    raise exception 'campaign_outreach_thread_unavailable' using errcode = '55000';
  end if;
  insert into public.deal_private_messages (
    id, deal_id, thread_id, sender_user_id, body
  ) values (p_message_id, v_deal_id, v_thread_id, v_actor, v_body);
  insert into cosign_private.deal_message_notification_outbox (
    message_id, recipient_user_id
  ) values (p_message_id, v_creator_user_id);
  insert into cosign_private.campaign_outreach_requests (
    actor_user_id, request_id, campaign_id, campaign_version,
    creator_profile_id, message_id, offer_id, deal_id
  ) values (
    v_actor, p_request_id, p_campaign_id, p_expected_version,
    p_creator_profile_id, p_message_id, v_offer_id, v_deal_id
  );
  insert into public.audit_events (
    actor_user_id, action, subject_type, subject_id, request_id, details
  ) values (
    v_actor, 'campaign_outreach_offer_sent', 'outreach_offer', v_offer_id,
    p_request_id, pg_catalog.jsonb_build_object(
      'campaign_id', p_campaign_id,
      'campaign_version', p_expected_version,
      'creator_profile_id', p_creator_profile_id,
      'deal_id', v_deal_id,
      'message_id', p_message_id
    )
  );
  return v_deal_id;
end;
$$;
revoke all on function public.send_campaign_outreach_offer(
  uuid, uuid, integer, uuid, uuid, uuid, text
) from public, anon, authenticated;
grant execute on function public.send_campaign_outreach_offer(
  uuid, uuid, integer, uuid, uuid, uuid, text
) to authenticated;

-- Preserve the same private Creator reader while distinguishing how the deal
-- began, so a direct Brand offer is never presented as an accepted application.
drop function public.list_creator_deal_cards(timestamptz, uuid, integer);
create function public.list_creator_deal_cards(
  p_before_at timestamptz default null,
  p_before_id uuid default null,
  p_limit integer default 20
)
returns table (
  deal_id uuid,
  campaign_id uuid,
  campaign_version integer,
  accepted_at timestamptz,
  deal_stage public.cosign_deal_stage,
  campaign_type public.cosign_campaign_type,
  title text,
  brand_profile_id uuid,
  brand_handle text,
  brand_display_name text,
  brand_avatar_path text,
  deal_origin text
)
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_limit is null or p_limit < 1 or p_limit > 50
      or (p_before_at is null) <> (p_before_id is null) then
    raise exception 'invalid_creator_deal_query' using errcode = '22023';
  end if;

  return query
    select deal.id, deal.campaign_id, deal.campaign_version,
      deal.accepted_at, deal.stage, version.kind, version.title,
      brand.id, brand.handle, brand.display_name, brand.avatar_path,
      case when deal.outreach_offer_id is null
        then 'campaign_application' else 'brand_outreach' end
    from public.deals deal
    join public.campaign_versions version
      on version.campaign_id = deal.campaign_id
        and version.version = deal.campaign_version
    join public.brand_workspaces workspace
      on workspace.id = deal.brand_workspace_id
    join public.profiles brand on brand.id = workspace.profile_id
    where deal.creator_user_id = v_actor
      and (p_before_at is null
        or (deal.accepted_at, deal.id) < (p_before_at, p_before_id))
    order by deal.accepted_at desc, deal.id desc
    limit p_limit;
end;
$$;
revoke all on function public.list_creator_deal_cards(
  timestamptz, uuid, integer
) from public, anon, authenticated;
grant execute on function public.list_creator_deal_cards(
  timestamptz, uuid, integer
) to authenticated;
