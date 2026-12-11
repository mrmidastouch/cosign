-- Creator responses close or acknowledge the existing canonical outreach deal.
-- They do not create a second deal, sign terms, reserve capacity, or write money.
-- New offers get a 30-day response window; existing offers keep a null deadline
-- so this migration does not retroactively expire history.
-- RLS: no direct access to response/idempotency rows; the RPC checks exact owner.
-- Retry: actor/request key binds offer, expected state, and response.

alter table public.campaign_outreach_offers
  add column creator_response text not null default 'pending'
    check (creator_response in ('pending', 'accepted', 'declined', 'expired')),
  add column creator_response_at timestamptz,
  add column creator_response_by_user_id uuid
    references auth.users (id) on delete restrict,
  add column expires_at timestamptz;
alter table public.campaign_outreach_offers
  add constraint campaign_outreach_response_metadata_check check (
    (creator_response = 'pending'
      and creator_response_at is null
      and creator_response_by_user_id is null)
    or (creator_response = 'expired'
      and creator_response_at is not null
      and creator_response_by_user_id is null)
    or (creator_response in ('accepted', 'declined')
      and creator_response_at is not null
      and creator_response_by_user_id is not null
      and creator_response_by_user_id = creator_user_id)
  ),
  add constraint campaign_outreach_offer_expiry_check check (
    expires_at is null or expires_at > created_at
  );
alter table public.campaign_outreach_offers
  alter column expires_at set default (now() + interval '30 days');
update public.campaign_outreach_offers
  set creator_response = 'accepted',
      creator_response_at = updated_at,
      creator_response_by_user_id = creator_user_id
  where state = 'accepted_signed';

alter table public.in_app_notifications
  drop constraint in_app_notifications_event_type_check;
alter table public.in_app_notifications
  add constraint in_app_notifications_event_type_check
  check (event_type in (
    'private_message', 'campaign_announcement', 'campaign_room_message',
    'application_accepted', 'new_application', 'deliverable_submitted',
    'revision_requested', 'deliverable_approved', 'creator_friend_message',
    'circle_invite', 'campaign_outreach_response'
  ));
alter table public.in_app_notifications
  drop constraint in_app_notifications_source_kind_check;
alter table public.in_app_notifications
  add constraint in_app_notifications_source_kind_check
  check (source_kind in (
    'private', 'room', 'accept', 'application', 'deliverable', 'friend',
    'circle', 'outreach_response'
  ));

create table cosign_private.campaign_outreach_response_requests (
  actor_user_id uuid not null references auth.users (id) on delete restrict,
  request_id uuid not null,
  offer_id uuid not null
    references public.campaign_outreach_offers (id) on delete restrict,
  expected_state public.cosign_outreach_offer_state not null,
  action text not null check (action in ('accept', 'decline')),
  resulting_response text not null
    check (resulting_response in ('accepted', 'declined', 'expired')),
  deal_id uuid not null references public.deals (id) on delete restrict,
  created_at timestamptz not null default now(),
  primary key (actor_user_id, request_id)
);
alter table cosign_private.campaign_outreach_response_requests
  enable row level security;
revoke all on cosign_private.campaign_outreach_response_requests
  from public, anon, authenticated;

-- Extend the existing Creator deal reader so the UI can render a response
-- without granting direct access to the private offer table.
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
  deal_origin text,
  outreach_offer_state public.cosign_outreach_offer_state,
  creator_response text,
  outreach_expires_at timestamptz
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
        then 'campaign_application' else 'brand_outreach' end,
      offer.state,
      case
        when offer.creator_response = 'pending'
          and offer.expires_at <= pg_catalog.statement_timestamp()
          then 'expired'
        else offer.creator_response
      end,
      offer.expires_at
    from public.deals deal
    join public.campaign_versions version
      on version.campaign_id = deal.campaign_id
        and version.version = deal.campaign_version
    join public.brand_workspaces workspace
      on workspace.id = deal.brand_workspace_id
    join public.profiles brand on brand.id = workspace.profile_id
    left join public.campaign_outreach_offers offer
      on offer.id = deal.outreach_offer_id
        and offer.creator_user_id = v_actor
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

create function public.respond_to_campaign_outreach_offer(
  p_deal_id uuid,
  p_expected_state public.cosign_outreach_offer_state,
  p_action text,
  p_request_id uuid
)
returns table (deal_id uuid, creator_response text)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_offer public.campaign_outreach_offers%rowtype;
  v_deal public.deals%rowtype;
  v_prior cosign_private.campaign_outreach_response_requests%rowtype;
  v_result text;
  v_now timestamptz;
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_deal_id is null or p_expected_state is null
      or p_request_id is null or p_action is null
      or p_action not in ('accept', 'decline')
      or p_expected_state not in (
        'sent', 'opened', 'negotiating', 'contract_ready'
      ) then
    raise exception 'invalid_campaign_outreach_response'
      using errcode = '22023';
  end if;

  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(
    v_actor::text || ':' || p_request_id::text, 0
  ));

  -- Scope the canonical deal before consulting idempotency data so another
  -- Creator cannot use a guessed UUID to distinguish a real offer from none.
  select deal.* into v_deal
    from public.deals deal
    where deal.id = p_deal_id and deal.creator_user_id = v_actor
      and deal.outreach_offer_id is not null
    for update;
  if v_deal.id is null then
    raise exception 'campaign_outreach_offer_unavailable'
      using errcode = '42501';
  end if;
  select offer.* into v_offer
    from public.campaign_outreach_offers offer
    where offer.id = v_deal.outreach_offer_id
      and offer.creator_user_id = v_actor
    for update;
  if v_offer.id is null then
    raise exception 'campaign_outreach_offer_unavailable'
      using errcode = '42501';
  end if;
  if v_offer.creator_user_id <> v_deal.creator_user_id
      or v_offer.creator_profile_id <> v_deal.creator_profile_id
      or v_offer.campaign_id <> v_deal.campaign_id
      or v_offer.campaign_version <> v_deal.campaign_version
      or v_offer.brand_workspace_id <> v_deal.brand_workspace_id then
    raise exception 'campaign_outreach_offer_unavailable'
      using errcode = '42501';
  end if;

  select * into v_prior
    from cosign_private.campaign_outreach_response_requests request
    where request.actor_user_id = v_actor
      and request.request_id = p_request_id;
  if v_prior.request_id is not null then
    if v_prior.deal_id <> p_deal_id
        or v_prior.expected_state <> p_expected_state
        or v_prior.action <> p_action then
      raise exception 'campaign_outreach_response_request_conflict'
        using errcode = '23505';
    end if;
    return query select v_prior.deal_id, v_prior.resulting_response;
    return;
  end if;

  if v_offer.state <> p_expected_state
      or v_offer.creator_response <> 'pending'
      or v_offer.state not in (
        'sent', 'opened', 'negotiating', 'contract_ready'
      ) then
    raise exception 'campaign_outreach_response_state_conflict'
      using errcode = 'P0001';
  end if;

  v_now := pg_catalog.clock_timestamp();
  if v_deal.stage not in (
        'accepted_or_outreach'::public.cosign_deal_stage,
        'contract_pending'::public.cosign_deal_stage
      ) or exists (
        select 1 from public.contract_versions contract
        where contract.deal_id = v_deal.id and contract.state = 'signed'
      ) then
    raise exception 'campaign_outreach_response_state_conflict'
      using errcode = 'P0001';
  end if;

  if v_offer.expires_at is not null and v_offer.expires_at <= v_now then
    v_result := 'expired';
  elsif p_action = 'accept' then
    v_result := 'accepted';
  else
    v_result := 'declined';
  end if;

  if v_result = 'accepted' then
    -- Acceptance acknowledges interest only. The pre-created deal remains in
    -- its existing stage; contract review/signature controls later transitions.
    update public.campaign_outreach_offers
      set creator_response = 'accepted',
          creator_response_at = v_now,
          creator_response_by_user_id = v_actor,
          updated_at = v_now
      where id = v_offer.id;
  else
    -- Declined/expired offers use the existing terminal pre-start state so
    -- campaign application and outreach uniqueness rules release naturally.
    update public.campaign_outreach_offers
      set state = 'withdrawn_pre_start',
          creator_response = v_result,
          creator_response_at = v_now,
          creator_response_by_user_id = case
            when v_result = 'declined' then v_actor else null end,
          updated_at = v_now
      where id = v_offer.id;
    update public.deals set stage = 'read_only_archive'
      where id = v_deal.id;
    update public.contract_versions as contract
      set state = 'voided'
      where contract.deal_id = v_deal.id
        and contract.version = v_deal.current_contract_version
        and contract.state in (
          'draft_generated', 'brand_review', 'sent', 'creator_review',
          'negotiating'
        );
  end if;

  insert into cosign_private.campaign_outreach_response_requests (
    actor_user_id, request_id, offer_id, expected_state, action,
    resulting_response, deal_id
  ) values (
    v_actor, p_request_id, v_offer.id, p_expected_state, p_action,
    v_result, v_deal.id
  );

  insert into public.audit_events (
    actor_user_id, action, subject_type, subject_id, request_id, details
  ) values (
    v_actor,
    case v_result
      when 'accepted' then 'campaign_outreach_offer_creator_accepted'
      when 'declined' then 'campaign_outreach_offer_creator_declined'
      else 'campaign_outreach_offer_expired'
    end,
    'outreach_offer', v_offer.id, p_request_id,
    pg_catalog.jsonb_build_object(
      'deal_id', v_deal.id,
      'previous_state', v_offer.state,
      'response', v_result,
      'expires_at', v_offer.expires_at
    )
  );

  -- In-app fanout is committed with the authoritative response. No push/email
  -- delivery or payment side effect is claimed by this mutation.
  insert into public.in_app_notifications (
    recipient_user_id, recipient_role, event_type, source_kind,
    source_message_id, campaign_id, deal_id, brand_workspace_id,
    target_path, created_at
  )
    select membership.user_id, 'brand', 'campaign_outreach_response',
      'outreach_response', p_request_id, v_deal.campaign_id, v_deal.id,
      v_deal.brand_workspace_id,
      '/brand/inbox/' || v_deal.id::text
        || '?workspace=' || v_deal.brand_workspace_id::text,
      v_now
    from public.brand_memberships membership
    where membership.workspace_id = v_deal.brand_workspace_id
      and membership.revoked_at is null
      and membership.user_id <> v_actor
    on conflict (source_kind, source_message_id, recipient_user_id)
      do nothing;

  return query select v_deal.id, v_result;
end;
$$;
revoke all on function public.respond_to_campaign_outreach_offer(
  uuid, public.cosign_outreach_offer_state, text, uuid
) from public, anon, authenticated;
grant execute on function public.respond_to_campaign_outreach_offer(
  uuid, public.cosign_outreach_offer_state, text, uuid
) to authenticated;
