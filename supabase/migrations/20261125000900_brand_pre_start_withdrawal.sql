-- Brand withdrawal before campaign start. Retain prior agreement evidence and
-- the private conversation. The Creator receives a durable in-app alert.
begin;

create table cosign_private.brand_pre_start_withdrawals (
  deal_id uuid primary key references public.deals (id) on delete cascade,
  actor_user_id uuid references auth.users (id) on delete set null,
  request_id uuid not null,
  contract_version integer not null check (contract_version > 0),
  contract_state public.cosign_contract_state not null,
  expected_state text not null,
  created_at timestamptz not null,
  unique (actor_user_id, request_id)
);
alter table cosign_private.brand_pre_start_withdrawals enable row level security;
revoke all on cosign_private.brand_pre_start_withdrawals from public, anon, authenticated;

create function cosign_private.brand_pre_start_withdrawal_snapshot(p_deal_id uuid)
returns table (contract_version integer, contract_state public.cosign_contract_state, state_token text)
language sql stable security definer set search_path = '' as $$
  select contract.version, contract.state, pg_catalog.concat_ws(':', deal.stage::text,
    contract.state::text, offer.state::text, offer.creator_response)
  from public.deals deal
  join public.contract_versions contract on contract.deal_id = deal.id
    and contract.version = deal.current_contract_version
  left join public.campaign_outreach_offers offer on offer.id = deal.outreach_offer_id
    and offer.brand_workspace_id = deal.brand_workspace_id
    and offer.creator_user_id = deal.creator_user_id and offer.creator_profile_id = deal.creator_profile_id
    and offer.campaign_id = deal.campaign_id and offer.campaign_version = deal.campaign_version
  where deal.id = p_deal_id
    and (
      deal.outreach_offer_id is null
      or (offer.state in ('sent', 'opened', 'negotiating', 'contract_ready', 'accepted_signed')
        and offer.creator_response in ('pending', 'accepted')
        and (offer.creator_response = 'accepted' or deal.stage = 'signed_pre_start'
          or offer.expires_at is null or offer.expires_at > pg_catalog.statement_timestamp()))
    )
    and (
      (deal.stage in ('accepted_or_outreach', 'contract_pending')
        and contract.state in ('draft_generated', 'brand_review', 'sent', 'creator_review', 'negotiating')
        and contract.signed_at is null)
      or (deal.stage = 'signed_pre_start' and contract.state = 'signed' and contract.signed_at is not null
        and exists (
          select 1 from cosign_private.deal_contract_signature_evidence evidence
          where evidence.deal_id = deal.id and evidence.contract_version = contract.version
            and evidence.signer_user_id = deal.creator_user_id
            and evidence.terms_sha256 = contract.commercial_terms_sha256
        ))
    )
    and not exists (
      select 1 from public.deal_payment_obligations obligation where obligation.deal_id = deal.id
    );
$$;
revoke all on function cosign_private.brand_pre_start_withdrawal_snapshot(uuid)
  from public, anon, authenticated;

create function public.get_brand_pre_start_withdrawal(p_workspace_id uuid, p_deal_id uuid)
returns table (
  deal_id uuid,
  contract_version integer,
  contract_state public.cosign_contract_state,
  state_token text,
  withdrawn boolean
)
language sql stable security definer set search_path = '' as $$
  select deal.id, deal.current_contract_version, coalesce(snapshot.contract_state, receipt.contract_state),
    snapshot.state_token, receipt.deal_id is not null
  from public.deals deal
  join public.brand_memberships owner on owner.workspace_id = deal.brand_workspace_id
    and owner.user_id = auth.uid() and owner.role = 'owner' and owner.revoked_at is null
  left join lateral cosign_private.brand_pre_start_withdrawal_snapshot(deal.id) snapshot on true
  left join cosign_private.brand_pre_start_withdrawals receipt on receipt.deal_id = deal.id
  where deal.id = p_deal_id and deal.brand_workspace_id = p_workspace_id
    and (snapshot.state_token is not null or receipt.deal_id is not null);
$$;
revoke all on function public.get_brand_pre_start_withdrawal(uuid, uuid)
  from public, anon, authenticated;
grant execute on function public.get_brand_pre_start_withdrawal(uuid, uuid) to authenticated;

create function public.withdraw_brand_pre_start_agreement(
  p_workspace_id uuid,
  p_deal_id uuid,
  p_expected_contract_version integer,
  p_expected_state text,
  p_request_id uuid
)
returns public.cosign_contract_state
language plpgsql security definer set search_path = '' as $$
declare
  v_actor uuid := auth.uid();
  v_deal public.deals%rowtype;
  v_snapshot record;
  v_prior cosign_private.brand_pre_start_withdrawals%rowtype;
  v_now timestamptz;
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_workspace_id is null or p_deal_id is null or p_request_id is null
      or p_expected_contract_version is null or p_expected_contract_version < 1
      or p_expected_state is null or char_length(p_expected_state) not between 3 and 128 then
    raise exception 'brand_pre_start_withdrawal_invalid' using errcode = '22023';
  end if;

  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(
    'cosign:agreement:withdraw:' || v_actor::text || ':' || p_request_id::text, 0
  ));
  -- Use the same lock order as Creator response, signing, and work start.
  select deal.* into v_deal from public.deals deal
  where deal.id = p_deal_id and deal.brand_workspace_id = p_workspace_id
    and exists (
      select 1 from public.brand_memberships owner where owner.workspace_id = p_workspace_id
        and owner.user_id = v_actor and owner.role = 'owner' and owner.revoked_at is null
    )
  for update of deal;
  if v_deal.id is null then
    raise exception 'brand_pre_start_withdrawal_unavailable' using errcode = '42501';
  end if;
  perform 1 from public.brand_memberships owner where owner.workspace_id = p_workspace_id
    and owner.user_id = v_actor and owner.role = 'owner' and owner.revoked_at is null for share;
  if not found then
    raise exception 'brand_pre_start_withdrawal_unavailable' using errcode = '42501';
  end if;

  select * into v_prior from cosign_private.brand_pre_start_withdrawals receipt
    where receipt.actor_user_id = v_actor and receipt.request_id = p_request_id;
  if v_prior.request_id is not null then
    if v_prior.deal_id <> p_deal_id or v_prior.expected_state <> p_expected_state
        or v_prior.contract_version <> p_expected_contract_version then
      raise exception 'brand_pre_start_withdrawal_request_conflict' using errcode = '23505';
    end if;
    return 'withdrawn_pre_start';
  end if;

  perform 1 from public.campaign_outreach_offers offer
    where offer.id = v_deal.outreach_offer_id for update;
  perform 1 from public.contract_versions contract
    where contract.deal_id = v_deal.id and contract.version = v_deal.current_contract_version for update;
  select * into v_snapshot from cosign_private.brand_pre_start_withdrawal_snapshot(v_deal.id);
  if not found or v_snapshot.state_token is distinct from p_expected_state
      or v_snapshot.contract_version is distinct from p_expected_contract_version then
    raise exception 'brand_pre_start_withdrawal_state_conflict' using errcode = '40001';
  end if;

  v_now := pg_catalog.clock_timestamp();
  insert into cosign_private.brand_pre_start_withdrawals (
    deal_id, actor_user_id, request_id, contract_version, contract_state, expected_state, created_at
  ) values (
    v_deal.id, v_actor, p_request_id, p_expected_contract_version, v_snapshot.contract_state, p_expected_state, v_now
  );
  update public.campaign_outreach_offers set state = 'withdrawn_pre_start', updated_at = v_now
    where id = v_deal.outreach_offer_id;
  update public.deals set stage = 'read_only_archive' where id = v_deal.id;
  update public.contract_versions set state = 'withdrawn_pre_start'
    where deal_id = v_deal.id and version = p_expected_contract_version;

  insert into public.audit_events (actor_user_id, action, subject_type, subject_id, request_id, details)
  values (v_actor, 'contract_withdrawn_prestart', 'deal', v_deal.id, p_request_id,
    pg_catalog.jsonb_build_object('contract_version', p_expected_contract_version,
      'previous_contract_state', v_snapshot.contract_state, 'previous_stage', v_deal.stage));
  insert into public.in_app_notifications (
    recipient_user_id, recipient_role, event_type, source_kind, source_message_id,
    campaign_id, deal_id, brand_workspace_id, target_path, created_at
  ) values (
    v_deal.creator_user_id, 'creator', 'contract_withdrawn_prestart', 'pre_start_withdrawal',
    v_deal.id, v_deal.campaign_id, v_deal.id, v_deal.brand_workspace_id,
    '/deals/' || v_deal.id::text || '/messages', v_now
  );
  return 'withdrawn_pre_start';
end;
$$;
revoke all on function public.withdraw_brand_pre_start_agreement(uuid, uuid, integer, text, uuid)
  from public, anon, authenticated;
grant execute on function public.withdraw_brand_pre_start_agreement(uuid, uuid, integer, text, uuid)
  to authenticated;

alter table public.in_app_notifications
  drop constraint in_app_notifications_event_type_check;
alter table public.in_app_notifications
  add constraint in_app_notifications_event_type_check check (event_type in (
    'private_message', 'campaign_announcement', 'campaign_room_message',
    'application_accepted', 'new_application', 'deliverable_submitted',
    'revision_requested', 'deliverable_approved', 'creator_friend_message',
    'circle_invite', 'campaign_outreach_response', 'brand_outreach',
    'application_under_review', 'completion_submitted', 'support_ticket_reply',
    'application_withdrawn', 'application_passed', 'completion_approved',
    'friend_request', 'friend_accepted', 'circle_mention',
    'circle_join_request', 'circle_join_approved', 'circle_join_declined',
    'contract_for_review', 'campaign_post_linked', 'creator_payout_paid',
    'creator_payout_failed', 'payment_available', 'creator_contract_signed',
    'campaign_due_soon', 'campaign_deadline', 'completion_disputed',
    'dispute_response_received', 'dispute_resolved', 'contract_withdrawn_prestart'
  ));

alter table public.in_app_notifications
  drop constraint in_app_notifications_source_kind_check;
alter table public.in_app_notifications
  add constraint in_app_notifications_source_kind_check check (source_kind in (
    'private', 'room', 'accept', 'application', 'deliverable', 'friend',
    'circle', 'outreach_response', 'application_review', 'completion',
    'support', 'application_withdrawal', 'application_passed',
    'friend_request', 'friend_accepted', 'circle_mention',
    'circle_join_request', 'circle_join_decision', 'contract',
    'campaign_post_link', 'wallet_paid', 'wallet_failed',
    'wallet_payment_available', 'deadline', 'dispute', 'brand_outreach', 'pre_start_withdrawal'
  ));

alter table public.in_app_notifications
  add constraint in_app_notifications_pre_start_withdrawal_shape check (
    (event_type = 'contract_withdrawn_prestart') = (source_kind = 'pre_start_withdrawal')
    and (source_kind <> 'pre_start_withdrawal' or (
      recipient_role = 'creator' and campaign_id is not null and deal_id is not null
      and brand_workspace_id is not null and source_message_id = deal_id
      and target_path = '/deals/' || deal_id::text || '/messages'
    ))
  );

alter function cosign_private.can_read_in_app_notification(uuid, uuid)
  rename to can_read_in_app_notification_pre_agreement_withdrawal;
revoke all on function cosign_private.can_read_in_app_notification_pre_agreement_withdrawal(uuid, uuid)
  from public, anon, authenticated;

create function cosign_private.can_read_in_app_notification(p_notification_id uuid, p_actor uuid)
returns boolean
language sql stable security definer set search_path = '' as $$
  select case when exists (
    select 1 from public.in_app_notifications notification
    where notification.id = p_notification_id and notification.source_kind = 'pre_start_withdrawal'
  ) then exists (
    select 1 from public.in_app_notifications notification
    join cosign_private.brand_pre_start_withdrawals receipt on receipt.deal_id = notification.deal_id
    join public.deals deal on deal.id = receipt.deal_id
    where notification.id = p_notification_id and notification.recipient_user_id = p_actor
      and deal.creator_user_id = p_actor and deal.campaign_id = notification.campaign_id
      and deal.brand_workspace_id = notification.brand_workspace_id
  ) else cosign_private.can_read_in_app_notification_pre_agreement_withdrawal(p_notification_id, p_actor) end;
$$;
revoke all on function cosign_private.can_read_in_app_notification(uuid, uuid)
  from public, anon, authenticated;

-- The existing reader still verifies both signatures, hashes, and party access.
do $$
declare
  v_definition text := pg_catalog.pg_get_functiondef('public.get_signed_deal_contract_record(uuid)'::regprocedure);
  v_needle text := '''completed_archive''::public.cosign_contract_state';
begin
  if pg_catalog.strpos(v_definition, v_needle) = 0
      or pg_catalog.strpos(pg_catalog.substr(v_definition, pg_catalog.strpos(v_definition, v_needle)
        + pg_catalog.length(v_needle)), v_needle) <> 0 then
    raise exception 'signed_contract_reader_definition_mismatch';
  end if;
  execute pg_catalog.replace(v_definition, v_needle,
    v_needle || ', ''withdrawn_pre_start''::public.cosign_contract_state');
end;
$$;

-- Preserve participant access to the frozen terms of a withdrawn signed
-- agreement. Creator access to any unsent draft remains unchanged.
do $$
declare
  v_definition text := pg_catalog.pg_get_functiondef('public.get_deal_contract_lifecycle_status(uuid)'::regprocedure);
  v_needle text := '''completed_archive''::public.cosign_contract_state';
begin
  if (pg_catalog.length(v_definition) - pg_catalog.length(pg_catalog.replace(v_definition, v_needle, '')))
      <> 4 * pg_catalog.length(v_needle) then
    raise exception 'contract_lifecycle_reader_definition_mismatch';
  end if;
  execute pg_catalog.replace(v_definition, v_needle, v_needle ||
    ', case when v_contract.signed_at is not null then ''withdrawn_pre_start''::public.cosign_contract_state end');
end;
$$;

create or replace function cosign_private.guard_contract_lifecycle_version_update()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if old.state in (
      'sent'::public.cosign_contract_state,
      'creator_review'::public.cosign_contract_state,
      'signed'::public.cosign_contract_state,
      'completed_archive'::public.cosign_contract_state,
      'withdrawn_pre_start'::public.cosign_contract_state
    ) and (
      new.commercial_terms is distinct from old.commercial_terms
      or new.legal_template_version is distinct from old.legal_template_version
      or new.legal_template_sha256 is distinct from old.legal_template_sha256
      or new.signing_policy_version is distinct from old.signing_policy_version
      or new.commercial_terms_sha256 is distinct from old.commercial_terms_sha256
      or new.sent_at is distinct from old.sent_at
      or (
        new.signed_at is distinct from old.signed_at
        and not (
          old.state = 'creator_review'::public.cosign_contract_state
          and new.state = 'signed'::public.cosign_contract_state
          and old.signed_at is null and new.signed_at is not null
        )
      )
    ) then
    raise exception 'sent_contract_terms_are_immutable' using errcode = '55000';
  end if;

  if new.state is distinct from old.state then
    if old.state = 'draft_generated'::public.cosign_contract_state
        and new.state = 'sent'::public.cosign_contract_state then
      if new.sent_at is null or new.signed_at is not null
          or new.legal_template_version is null
          or new.legal_template_sha256 is null
          or new.signing_policy_version is null
          or new.commercial_terms_sha256 is null
          or not exists (
            select 1 from cosign_private.deal_contract_lifecycle_artifacts artifact
            where artifact.deal_id = new.deal_id
              and artifact.contract_version = new.version
              and artifact.policy_version = new.signing_policy_version
              and artifact.legal_template_version = new.legal_template_version
              and artifact.legal_template_sha256 = new.legal_template_sha256
          ) then
        raise exception 'contract_send_requires_approved_legal_artifact'
          using errcode = '55000';
      end if;
    elsif old.state = 'sent'::public.cosign_contract_state
        and new.state = 'creator_review'::public.cosign_contract_state then
      if new.sent_at is distinct from old.sent_at or new.signed_at is not null then
        raise exception 'invalid_contract_review_transition' using errcode = '55000';
      end if;
    elsif old.state = 'creator_review'::public.cosign_contract_state
        and new.state = 'signed'::public.cosign_contract_state then
      if new.sent_at is distinct from old.sent_at or new.signed_at is null
          or not exists (
            select 1 from cosign_private.deal_contract_signature_evidence evidence
            where evidence.deal_id = new.deal_id
              and evidence.contract_version = new.version
              and evidence.policy_version = new.signing_policy_version
              and evidence.terms_sha256 = new.commercial_terms_sha256
          ) then
        raise exception 'contract_sign_requires_creator_evidence'
          using errcode = '55000';
      end if;
    elsif old.state = 'signed'::public.cosign_contract_state
        and new.state = 'completed_archive'::public.cosign_contract_state then
      if new.signed_at is distinct from old.signed_at then
        raise exception 'invalid_contract_archive_transition' using errcode = '55000';
      end if;
    elsif new.state = 'withdrawn_pre_start'::public.cosign_contract_state then
      -- Only the recorded withdrawal may change the current version's state.
      -- Keep the exact terms, template, timestamps, and signature evidence.
      if (pg_catalog.to_jsonb(new) - 'state') is distinct from (pg_catalog.to_jsonb(old) - 'state')
          or not exists (
            select 1 from cosign_private.brand_pre_start_withdrawals receipt
            join public.deals deal on deal.id = receipt.deal_id
            where receipt.deal_id = old.deal_id and receipt.contract_version = old.version
              and receipt.contract_state = old.state and receipt.actor_user_id = auth.uid()
              and deal.current_contract_version = old.version and deal.stage = 'read_only_archive'
          ) then
        raise exception 'invalid_contract_lifecycle_transition' using errcode = '55000';
      end if;
    elsif new.state = 'voided'::public.cosign_contract_state and old.state in (
        'draft_generated', 'brand_review', 'sent', 'creator_review', 'negotiating'
      ) then
      -- The response RPC locks the deal and offer, then records the outcome
      -- and archives the deal before voiding its current unsigned version.
      if old.signed_at is not null
          or (pg_catalog.to_jsonb(new) - 'state') is distinct from (pg_catalog.to_jsonb(old) - 'state')
          or not exists (
            select 1
            from public.deals deal
            join public.campaign_outreach_offers offer on offer.id = deal.outreach_offer_id
              and offer.creator_user_id = deal.creator_user_id
              and offer.creator_profile_id = deal.creator_profile_id
              and offer.brand_workspace_id = deal.brand_workspace_id
              and offer.campaign_id = deal.campaign_id
              and offer.campaign_version = deal.campaign_version
            where deal.id = old.deal_id
              and deal.current_contract_version = old.version
              and deal.stage = 'read_only_archive'
              and offer.state = 'withdrawn_pre_start'
              and deal.creator_user_id = auth.uid()
              and (
                (offer.creator_response = 'declined' and offer.creator_response_by_user_id = deal.creator_user_id)
                or (offer.creator_response = 'expired' and offer.expires_at <= pg_catalog.clock_timestamp())
              )
          )
          or exists (
            select 1 from public.contract_versions version
            where version.deal_id = old.deal_id and version.state in ('signed', 'completed_archive')
          ) then
        raise exception 'invalid_contract_lifecycle_transition' using errcode = '55000';
      end if;
    else
      raise exception 'invalid_contract_lifecycle_transition'
        using errcode = '55000';
    end if;
  end if;
  return new;
end;
$$;
revoke all on function cosign_private.guard_contract_lifecycle_version_update()
  from public, anon, authenticated;

-- The lifecycle guard above proves an exact state-only withdrawal receipt.
-- The independent payment guard continues to protect all signed terms.
create or replace function cosign_private.guard_signed_payment_contract_terms()
returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if old.state in ('signed', 'completed_archive', 'withdrawn_pre_start')
      and (new.commercial_terms is distinct from old.commercial_terms
        or new.signed_at is distinct from old.signed_at
        or new.sent_at is distinct from old.sent_at
        or new.legal_template_version is distinct from old.legal_template_version
        or (old.state = 'signed' and new.state not in ('signed', 'completed_archive', 'withdrawn_pre_start'))
        or (old.state in ('completed_archive', 'withdrawn_pre_start') and new.state <> old.state)) then
    raise exception 'signed_contract_terms_are_immutable' using errcode = '55000';
  end if;
  return new;
end;
$$;

create or replace function public.list_creator_deal_cards(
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
        when offer.creator_response = 'pending' and offer.state <> 'withdrawn_pre_start'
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

commit;
