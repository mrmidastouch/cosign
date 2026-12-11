-- New agreements are signed by the Brand when sent and countersigned by the
-- Creator before the deal can start. Historical agreements keep their prior
-- signature policy and are not retroactively represented as countersigned.

alter table public.contract_versions
  add column requires_brand_signature boolean not null default true;
update public.contract_versions
  set requires_brand_signature = false
  where state in (
    'sent'::public.cosign_contract_state,
    'creator_review'::public.cosign_contract_state,
    'signed'::public.cosign_contract_state,
    'completed_archive'::public.cosign_contract_state
  );

create table cosign_private.deal_contract_brand_signature_evidence (
  deal_id uuid not null,
  contract_version integer not null,
  signer_user_id uuid references auth.users (id) on delete restrict,
  signature_kind text not null check (signature_kind in ('typed_name', 'initials')),
  signature_value text not null check (
    signature_value = pg_catalog.btrim(signature_value)
    and char_length(signature_value) between 1 and 120
  ),
  consent_accepted boolean not null check (consent_accepted),
  policy_version text not null,
  terms_sha256 text not null check (terms_sha256 ~ '^[0-9a-f]{64}$'),
  legal_template_sha256 text not null check (legal_template_sha256 ~ '^[0-9a-f]{64}$'),
  consent_statement_sha256 text not null check (consent_statement_sha256 ~ '^[0-9a-f]{64}$'),
  signature_sha256 text not null check (signature_sha256 ~ '^[0-9a-f]{64}$'),
  request_id uuid not null,
  signed_at timestamptz not null,
  primary key (deal_id, contract_version),
  unique (signer_user_id, request_id),
  foreign key (deal_id, contract_version)
    references public.contract_versions (deal_id, version) on delete restrict
);
alter table cosign_private.deal_contract_brand_signature_evidence enable row level security;
revoke all on cosign_private.deal_contract_brand_signature_evidence
  from public, anon, authenticated;

create function cosign_private.guard_brand_contract_signature_evidence_write()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if tg_op = 'UPDATE'
      and cosign_private.account_deletion_redaction_context()
      and old.signer_user_id is not null
      and new.signer_user_id is null
      and (pg_catalog.to_jsonb(new) - array['signer_user_id', 'signature_value'])
          = (pg_catalog.to_jsonb(old) - array['signer_user_id', 'signature_value']) then
    new.signature_value := '[redacted after account deletion]';
    return new;
  end if;
  raise exception 'brand_contract_signature_evidence_is_immutable'
    using errcode = '55000';
end;
$$;
revoke all on function cosign_private.guard_brand_contract_signature_evidence_write()
  from public, anon, authenticated;
create trigger deal_contract_brand_signature_evidence_immutable
  before update or delete on cosign_private.deal_contract_brand_signature_evidence
  for each row execute function cosign_private.guard_brand_contract_signature_evidence_write();

alter table cosign_private.deal_contract_lifecycle_events
  drop constraint deal_contract_lifecycle_events_event_type_check,
  drop constraint deal_contract_lifecycle_event_signature_check;
alter table cosign_private.deal_contract_lifecycle_events
  add constraint deal_contract_lifecycle_events_event_type_check check (event_type in (
    'contract_sent', 'brand_signed', 'creator_reviewed', 'creator_signed', 'deal_started'
  )),
  add constraint deal_contract_lifecycle_event_signature_check check (
    (event_type in ('brand_signed', 'creator_signed') and signature_sha256 is not null)
    or (event_type not in ('brand_signed', 'creator_signed') and signature_sha256 is null)
  );
drop index if exists cosign_private.deal_contract_lifecycle_event_request_idx;
create unique index deal_contract_lifecycle_event_request_idx
  on cosign_private.deal_contract_lifecycle_events (actor_user_id, request_id, event_type);

create function cosign_private.guard_brand_signature_before_contract_send()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if old.state = 'draft_generated'::public.cosign_contract_state
      and new.state = 'sent'::public.cosign_contract_state
      and new.requires_brand_signature
      and not exists (
        select 1 from cosign_private.deal_contract_brand_signature_evidence evidence
        join cosign_private.deal_contract_lifecycle_artifacts artifact
          on artifact.deal_id = evidence.deal_id
            and artifact.contract_version = evidence.contract_version
        where evidence.deal_id = new.deal_id
          and evidence.contract_version = new.version
          and evidence.signer_user_id is not null
          and evidence.policy_version = new.signing_policy_version
          and evidence.terms_sha256 = new.commercial_terms_sha256
          and evidence.legal_template_sha256 = new.legal_template_sha256
          and evidence.consent_statement_sha256 = artifact.consent_statement_sha256
      ) then
    raise exception 'contract_send_requires_brand_signature'
      using errcode = '55000';
  end if;

  if old.state = 'creator_review'::public.cosign_contract_state
      and new.state = 'signed'::public.cosign_contract_state
      and new.requires_brand_signature
      and not exists (
        select 1 from cosign_private.deal_contract_brand_signature_evidence evidence
        where evidence.deal_id = new.deal_id
          and evidence.contract_version = new.version
          and evidence.signer_user_id is not null
          and evidence.policy_version = new.signing_policy_version
          and evidence.terms_sha256 = new.commercial_terms_sha256
          and evidence.legal_template_sha256 = new.legal_template_sha256
      ) then
    raise exception 'contract_sign_requires_brand_signature'
      using errcode = '55000';
  end if;
  return new;
end;
$$;
revoke all on function cosign_private.guard_brand_signature_before_contract_send()
  from public, anon, authenticated;
create trigger contract_versions_brand_signature_guard
  before update of state on public.contract_versions
  for each row execute function cosign_private.guard_brand_signature_before_contract_send();

-- Replace the old unsigned send path with an atomic Brand-sign-and-send action.
create function public.send_and_sign_deal_contract_for_creator_review(
  p_deal_id uuid,
  p_expected_contract_version integer,
  p_expected_policy_version text,
  p_expected_terms_sha256 text,
  p_signature_kind text,
  p_signature_value text,
  p_consent_accepted boolean,
  p_request_id uuid
)
returns table (
  deal_id uuid,
  contract_version integer,
  contract_state public.cosign_contract_state,
  deal_stage public.cosign_deal_stage,
  policy_version text
)
language plpgsql security definer set search_path = '' as $$
declare
  v_actor uuid := auth.uid();
  v_deal public.deals%rowtype;
  v_contract public.contract_versions%rowtype;
  v_policy record;
  v_prior cosign_private.deal_contract_lifecycle_requests%rowtype;
  v_payload_hash text;
  v_terms_hash text;
  v_signature_hash text;
  v_signature_value text := pg_catalog.btrim(p_signature_value);
  v_now timestamptz := pg_catalog.clock_timestamp();
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_deal_id is null or p_request_id is null
      or p_expected_contract_version is null or p_expected_contract_version < 1
      or p_expected_policy_version is null or p_expected_policy_version = ''
      or p_expected_terms_sha256 is null or p_expected_terms_sha256 !~ '^[0-9a-f]{64}$'
      or p_signature_kind is null or p_signature_kind not in ('typed_name', 'initials')
      or v_signature_value is null or pg_catalog.char_length(v_signature_value) not between 1 and 120
      or p_consent_accepted is distinct from true then
    raise exception 'invalid_deal_contract_signature' using errcode = '22023';
  end if;

  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(
    v_actor::text || ':' || p_request_id::text, 0
  ));
  select deal.* into v_deal from public.deals deal
    where deal.id = p_deal_id and exists (
      select 1 from public.brand_memberships membership
      where membership.workspace_id = deal.brand_workspace_id
        and membership.user_id = v_actor and membership.revoked_at is null
    ) for update of deal;
  if v_deal.id is null then
    raise exception 'deal_contract_unavailable' using errcode = '42501';
  end if;

  v_payload_hash := pg_catalog.encode(pg_catalog.sha256(pg_catalog.convert_to(
    pg_catalog.jsonb_build_object(
      'operation', 'send', 'deal_id', p_deal_id,
      'contract_version', p_expected_contract_version,
      'policy_version', p_expected_policy_version,
      'terms_sha256', p_expected_terms_sha256,
      'signature_kind', p_signature_kind,
      'signature_value', v_signature_value,
      'consent_accepted', p_consent_accepted
    )::text, 'UTF8'
  )), 'hex');
  select * into v_prior from cosign_private.deal_contract_lifecycle_requests request
    where request.actor_user_id = v_actor and request.request_id = p_request_id;
  if v_prior.request_id is not null then
    if v_prior.operation <> 'send' or v_prior.deal_id <> p_deal_id
        or v_prior.expected_contract_version <> p_expected_contract_version
        or v_prior.payload_sha256 <> v_payload_hash then
      raise exception 'deal_contract_lifecycle_request_conflict' using errcode = '23505';
    end if;
    return query select p_deal_id, v_prior.resulting_contract_version,
      v_prior.resulting_contract_state, v_prior.resulting_stage, v_prior.policy_version;
    return;
  end if;

  select * into v_policy from cosign_private.contract_policy_ready();
  if not coalesce(v_policy.ready, false)
      or v_policy.policy_version <> p_expected_policy_version
      or v_policy.signature_kind <> p_signature_kind then
    raise exception 'contract_lifecycle_legal_approval_required'
      using errcode = '55000';
  end if;
  if v_deal.stage not in (
      'accepted_or_outreach'::public.cosign_deal_stage,
      'contract_pending'::public.cosign_deal_stage
    ) then
    raise exception 'contract_lifecycle_transition_unavailable' using errcode = '55000';
  end if;
  select contract.* into v_contract from public.contract_versions contract
    where contract.deal_id = v_deal.id
      and contract.version = v_deal.current_contract_version for update;
  if v_contract.version <> p_expected_contract_version
      or v_contract.state <> 'draft_generated'::public.cosign_contract_state
      or v_contract.sent_at is not null or v_contract.signed_at is not null
      or v_contract.legal_template_version is not null then
    raise exception 'deal_contract_version_changed' using errcode = '40001';
  end if;
  if not coalesce(v_contract.commercial_terms #>> '{draft_terms,payment_schedule}' in (
        'weekly', 'biweekly', 'monthly', 'on_completion'
      ), false) then
    raise exception 'contract_lifecycle_transition_unavailable' using errcode = '55000';
  end if;
  v_terms_hash := pg_catalog.encode(pg_catalog.sha256(pg_catalog.convert_to(
    v_contract.commercial_terms::text, 'UTF8'
  )), 'hex');
  if v_terms_hash <> p_expected_terms_sha256 then
    raise exception 'deal_contract_version_changed' using errcode = '40001';
  end if;

  insert into cosign_private.deal_contract_lifecycle_artifacts (
    deal_id, contract_version, policy_version, legal_template_version,
    legal_template, legal_template_sha256, consent_statement,
    consent_statement_sha256, signature_kind, retention_policy_version,
    legal_review_reference, approved_by_user_id, approved_at
  ) values (
    v_deal.id, v_contract.version, v_policy.policy_version,
    v_policy.legal_template_version, v_policy.legal_template,
    v_policy.legal_template_sha256, v_policy.consent_statement,
    v_policy.consent_statement_sha256, v_policy.signature_kind,
    v_policy.retention_policy_version, v_policy.legal_review_reference,
    v_policy.approved_by_user_id, v_policy.approved_at
  );

  v_signature_hash := pg_catalog.encode(pg_catalog.sha256(pg_catalog.convert_to(
    v_actor::text || '|' || p_deal_id::text || '|' || v_contract.version::text || '|'
      || v_policy.policy_version || '|' || v_terms_hash || '|'
      || v_policy.legal_template_sha256 || '|' || v_policy.consent_statement_sha256 || '|'
      || p_signature_kind || '|' || v_signature_value || '|'
      || p_consent_accepted::text || '|' || p_request_id::text, 'UTF8'
  )), 'hex');
  insert into cosign_private.deal_contract_brand_signature_evidence (
    deal_id, contract_version, signer_user_id, signature_kind, signature_value,
    consent_accepted, policy_version, terms_sha256, legal_template_sha256,
    consent_statement_sha256, signature_sha256, request_id, signed_at
  ) values (
    v_deal.id, v_contract.version, v_actor, p_signature_kind, v_signature_value,
    true, v_policy.policy_version, v_terms_hash, v_policy.legal_template_sha256,
    v_policy.consent_statement_sha256, v_signature_hash, p_request_id, v_now
  );

  update public.contract_versions as contract set state = 'sent', sent_at = v_now,
      legal_template_version = v_policy.legal_template_version,
      legal_template_sha256 = v_policy.legal_template_sha256,
      signing_policy_version = v_policy.policy_version,
      commercial_terms_sha256 = v_terms_hash,
      requires_brand_signature = true
    where contract.deal_id = v_deal.id and contract.version = v_contract.version;
  insert into cosign_private.deal_contract_lifecycle_events (
    deal_id, contract_version, event_type, actor_user_id, request_id,
    policy_version, terms_sha256, occurred_at
  ) values (
    v_deal.id, v_contract.version, 'contract_sent', v_actor, p_request_id,
    v_policy.policy_version, v_terms_hash, v_now
  );
  insert into cosign_private.deal_contract_lifecycle_events (
    deal_id, contract_version, event_type, actor_user_id, request_id,
    policy_version, terms_sha256, signature_sha256, occurred_at
  ) values (
    v_deal.id, v_contract.version, 'brand_signed', v_actor, p_request_id,
    v_policy.policy_version, v_terms_hash, v_signature_hash, v_now
  );
  insert into cosign_private.deal_contract_lifecycle_requests (
    actor_user_id, request_id, operation, deal_id, expected_contract_version,
    expected_stage, payload_sha256, resulting_contract_version,
    resulting_contract_state, resulting_stage, policy_version
  ) values (
    v_actor, p_request_id, 'send', v_deal.id, v_contract.version,
    v_deal.stage, v_payload_hash, v_contract.version, 'sent', v_deal.stage,
    v_policy.policy_version
  );
  insert into public.audit_events (
    actor_user_id, action, subject_type, subject_id, request_id, details
  ) values (
    v_actor, 'brand_signed_and_sent_deal_contract', 'deal', v_deal.id,
    p_request_id, pg_catalog.jsonb_build_object(
      'contract_version', v_contract.version,
      'policy_version', v_policy.policy_version,
      'terms_sha256', v_terms_hash,
      'signature_sha256', v_signature_hash
    )
  );
  insert into public.in_app_notifications (
    recipient_user_id, recipient_role, event_type, source_kind,
    source_message_id, campaign_id, deal_id, brand_workspace_id,
    target_path, created_at
  ) values (
    v_deal.creator_user_id, 'creator', 'contract_for_review', 'contract',
    p_request_id, v_deal.campaign_id, v_deal.id, v_deal.brand_workspace_id,
    '/deals/' || v_deal.id::text || '#deal-agreement', v_now
  ) on conflict (source_kind, source_message_id, recipient_user_id) do nothing;
  return query select v_deal.id, v_contract.version,
    'sent'::public.cosign_contract_state, v_deal.stage, v_policy.policy_version;
end;
$$;
revoke all on function public.send_deal_contract_for_creator_review(uuid, integer, text, text, uuid)
  from public, anon, authenticated;
revoke all on function public.send_and_sign_deal_contract_for_creator_review(
  uuid, integer, text, text, text, text, boolean, uuid
) from public, anon;
grant execute on function public.send_and_sign_deal_contract_for_creator_review(
  uuid, integer, text, text, text, text, boolean, uuid
) to authenticated;

comment on column public.contract_versions.requires_brand_signature is
  'New contracts require immutable Brand signature evidence at send and Creator signature evidence before signed state; older signed/sent records retain their prior policy.';

-- Agreement delivery is an in-app-only Creator notice. The notification
-- delivery category function has no category for this event, so it never
-- creates an email or push delivery job.
alter table public.in_app_notifications
  drop constraint in_app_notifications_event_type_check;
alter table public.in_app_notifications
  add constraint in_app_notifications_event_type_check check (event_type in (
    'private_message', 'campaign_announcement', 'campaign_room_message',
    'application_accepted', 'new_application', 'deliverable_submitted',
    'revision_requested', 'deliverable_approved', 'creator_friend_message',
    'circle_invite', 'campaign_outreach_response', 'application_under_review',
    'completion_submitted', 'support_ticket_reply', 'application_withdrawn',
    'application_passed', 'completion_approved', 'friend_request',
    'friend_accepted', 'circle_mention', 'circle_join_request',
    'circle_join_approved', 'circle_join_declined', 'contract_for_review'
  ));
alter table public.in_app_notifications
  drop constraint in_app_notifications_source_kind_check;
alter table public.in_app_notifications
  add constraint in_app_notifications_source_kind_check check (source_kind in (
    'private', 'room', 'accept', 'application', 'deliverable', 'friend',
    'circle', 'outreach_response', 'application_review', 'completion',
    'support', 'application_withdrawal', 'application_passed',
    'friend_request', 'friend_accepted', 'circle_mention', 'circle_join_request',
    'circle_join_decision', 'contract'
  ));
alter table public.in_app_notifications
  add constraint in_app_notifications_contract_review_shape check (
    event_type <> 'contract_for_review' or (
      recipient_role = 'creator' and source_kind = 'contract'
      and campaign_id is not null and deal_id is not null
      and brand_workspace_id is not null
    )
  );
